import SwiftData
import SwiftUI

/// Remind Me, the alarm, and what a missed reminder does next: a lead before
/// a window's cutoff, or a follow-up after a set time.
struct MedRemindersSection: View {
    @Bindable var item: DailyDoseItem
    /// AlarmKit's answer, refreshed by the editor on appearing and on return
    /// to the foreground, and by the Alarm switch's own request.
    @Binding var alarmAuthStatus: MedAlarmAuthorizationStatus

    /// The Ask Again override choices. `nil` = follow the global default;
    /// `[]` = opted out.
    private enum AskAgainChoice: String, CaseIterable, Identifiable {
        case globalDefault
        case off
        case ten
        case tenThirty

        var id: String {
            rawValue
        }

        var override: [Int]? {
            switch self {
            case .globalDefault: nil
            case .off: []
            case .ten: [10]
            case .tenThirty: [10, 30]
            }
        }

        var label: LocalizedStringResource {
            switch self {
            case .globalDefault: "Default"
            case .off: "Off"
            case .ten: "10 min later"
            case .tenThirty: "10 and 30 min later"
            }
        }

        static func from(_ override: [Int]?) -> AskAgainChoice {
            switch override {
            case nil: .globalDefault
            case []: .off
            case [10]: .ten
            case [10, 30]: .tenThirty
            default: .globalDefault
            }
        }
    }

    var body: some View {
        Section {
            // Never `.disabled` on an empty time list: `remind` defaults on, so
            // a med with no set time would sit lit and ignore every tap.
            ReliableToggle("Remind Me", isOn: remindBinding, accessibilityID: "medDetail.remind")
                .tint(Theme.accent)

            if item.hasDailyWindow {
                if item.remind, item.preCutoffReminderMinutes != nil {
                    Picker("Before Cutoff", selection: preCutoffLeadBinding) {
                        ForEach(PreCutoffLeadChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    #if os(iOS) && !SKIP
                        if !item.isQuiet, MedAlarmManager.isSupported {
                            ReliableToggle(isOn: alarmBinding, accessibilityID: "medDetail.alarm") {
                                Label("Alarm", systemImage: "alarm")
                            }
                            .tint(Theme.accent)
                        }
                    #endif
                }
            } else if MedDetailView.showsFollowUpPicker(for: item) {
                #if os(iOS) && !SKIP
                    if !item.isQuiet, MedAlarmManager.isSupported {
                        ReliableToggle(isOn: alarmBinding, accessibilityID: "medDetail.alarm") {
                            Label("Alarm", systemImage: "alarm")
                        }
                        .tint(Theme.accent)
                    }
                #endif
                Picker(selection: askAgainBinding) {
                    ForEach(AskAgainChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                } label: {
                    Text("Follow-Up")
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            MedRemindersFooter(item: item, alarmAuthStatus: alarmAuthStatus)
        }
        .listRowBackground(CardBackground())
    }

    /// Reads on only when a reminder can actually fire (a set time or pre-cutoff
    /// lead exists). Turning it on adds the suggested default time or lead.
    private var remindBinding: Binding<Bool> {
        Binding(
            get: { item.hasConfiguredReminder },
            set: { isOn in
                if item.hasDailyWindow {
                    if isOn, item.preCutoffReminderMinutes == nil {
                        item.preCutoffReminderMinutes = MedTimingMode.defaultPreCutoffLeadMinutes
                    }
                    item.remind = isOn
                    return
                }
                if item.isHourlyInterval {
                    item.remind = isOn
                    return
                }
                if isOn, item.reminderTimesMinutes.isEmpty {
                    withAnimation(.snappy) {
                        item.reminderTimesMinutes = [MedTimeRows.nextSuggestedTime(after: [])]
                    }
                }
                item.remind = isOn
            },
        )
    }

    private var askAgainBinding: Binding<AskAgainChoice> {
        Binding(
            get: { AskAgainChoice.from(item.askAgainOverrideMinutes) },
            set: { item.askAgainOverrideMinutes = $0.override },
        )
    }

    private var preCutoffLeadBinding: Binding<PreCutoffLeadChoice> {
        Binding(
            get: { PreCutoffLeadChoice.nearest(to: item.preCutoffReminderMinutes) },
            set: { item.preCutoffReminderMinutes = $0.rawValue },
        )
    }

    #if os(iOS) && !SKIP
        private var alarmBinding: Binding<Bool> {
            Binding(
                get: { item.useAlarm },
                set: { isOn in
                    let resolution = MedAlarmTogglePolicy.resolve(
                        requestedOn: isOn,
                        currentStatus: MedAlarmManager.authorizationStatus,
                    )
                    alarmAuthStatus = resolution.authStatus
                    item.useAlarm = resolution.useAlarm
                    guard resolution.needsAuthorizationRequest else { return }
                    Task(name: "Request med alarm authorization") {
                        let granted = await MedAlarmManager.requestAuthorization()
                        alarmAuthStatus = granted
                        guard !item.isDeleted, item.modelContext != nil else { return }
                        item.useAlarm = MedAlarmTogglePolicy.applyAuthorizationResult(
                            currentUseAlarm: item.useAlarm,
                            granted: granted,
                        )
                    }
                },
            )
        }
    #endif
}

/// What the reminder will do, in the words of the device it runs on.
struct MedRemindersFooter: View {
    let item: DailyDoseItem
    let alarmAuthStatus: MedAlarmAuthorizationStatus

    var body: some View {
        if let cutoff = item.cutoffMinutes, item.remind, let lead = item.preCutoffReminderMinutes {
            let fireMinutes = MedSchedule.preCutoffReminderMinutes(
                cutoffMinutes: cutoff,
                leadMinutes: lead,
                windowStartMinutes: item.windowStartMinutes,
            )
            if item.isQuiet {
                Text("Reminds quietly at \(ClockTime.text(fireMinutes)) only if not yet logged.")
            } else {
                #if os(iOS) && !SKIP
                    if MedAlarmManager.isSupported, alarmAuthStatus == .unsupported {
                        Text("Alarms aren't available on this device. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                    } else if item.useAlarm, MedAlarmManager.isSupported {
                        if alarmAuthStatus == .denied {
                            Text("Alarms are turned off in Settings. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                        } else {
                            Text("Rings an alarm at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                        }
                    } else {
                        Text("Reminds at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                    }
                #else
                    Text("Reminds at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                #endif
            }
        } else if item.remind, item.isQuiet, item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty {
            if item.isHourlyInterval {
                Text("Reminds quietly without an alarm.")
            } else {
                Text("Shares one grouped reminder per time of day with your other quiet meds.")
            }
        } else {
            #if os(iOS) && !SKIP
                if item.remind, item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty, !item.isQuiet, MedAlarmManager.isSupported {
                    if alarmAuthStatus == .unsupported {
                        Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                    } else if item.useAlarm {
                        if alarmAuthStatus == .denied {
                            Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                        } else {
                            Text("Rings an alarm at each time, even in Silent or Focus mode.")
                        }
                    } else {
                        Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
                    }
                } else {
                    Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
                }
            #else
                Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
            #endif
        }
    }
}
