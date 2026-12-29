import SwiftData
import SwiftUI

/// How often the med repeats and when: the cadence, its interval or days,
/// and the times or the window a due day is kept by, with the reminder
/// switches beside them.
struct MedFormScheduleSection: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        Section {
            Picker("Repeats", selection: scheduleBinding) {
                Text(DoseFrequency.daily.displayName).tag(MedScheduleChoice.frequency(.daily))
                Text("Every N hours").tag(MedScheduleChoice.everyNHours)
                ForEach(DoseFrequency.allCases.filter { $0 != .daily }) { freq in
                    Text(freq.displayName).tag(MedScheduleChoice.frequency(freq))
                }
                Text("As needed").tag(MedScheduleChoice.asNeeded)
            }

            if draft.isAsNeeded {
                Stepper(value: dailyLimit, in: 0 ... 12) {
                    if let limit = draft.maxPerDay {
                        Text("Up to \(limit)× daily")
                    } else {
                        Text("No daily limit entered")
                    }
                }
            } else if draft.isHourlyInterval {
                MedFormHourlyRows(draft: draft)
            } else {
                if draft.frequency == .specificDays {
                    WeekdayPicker(selection: $draft.selectedWeekdays)
                }

                if draft.frequency == .everyNDays {
                    Stepper(value: $draft.intervalDays, in: DoseFrequency.intervalRange) {
                        Text("Every \(draft.intervalDays) days")
                    }
                }

                if draft.frequency.countsFromStartDate {
                    DatePicker("Starting from", selection: $draft.startDate, displayedComponents: .date)
                        .accessibilityLabel("Starting from")
                        .accessibilityIdentifier("medForm.startDate")
                }

                if draft.supportsShiftingInterval {
                    ReliableToggle("Shift next dose from last taken", isOn: $draft.shiftsFromLastDose, accessibilityID: "medForm.shiftsFromLastDose")
                }

                Picker("Timing", selection: $draft.timingMode.animation()) {
                    Text("Fixed Times").tag(MedTimingMode.fixedTimes)
                    Text("Time Window").tag(MedTimingMode.timeWindow)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if draft.timingMode == .timeWindow {
                    MedFormWindowRows(draft: draft)
                } else {
                    MedFormTimeRows(draft: draft)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            MedFormScheduleFooter(draft: draft)
        }
    }

    /// The schedule picker, recording that the user chose one.
    private var scheduleBinding: Binding<MedScheduleChoice> {
        Binding(
            get: { draft.schedule },
            set: { draft.chooseSchedule($0) },
        )
    }

    /// Stepper binding where 0 renders as "No daily limit entered" (`maxPerDay == nil`).
    private var dailyLimit: Binding<Int> {
        Binding(
            get: { draft.maxPerDay ?? 0 },
            set: { draft.maxPerDay = $0 == 0 ? nil : $0 },
        )
    }
}

/// Hourly interval controls: interval hours stepper, shifting toggle,
/// optional starting time, and reminder switches.
struct MedFormHourlyRows: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        Stepper(value: $draft.intervalHours, in: DailyDoseItem.intervalHoursRange) {
            Text("Every \(draft.intervalHours) hours")
        }
        ReliableToggle("Shift next dose from last taken", isOn: $draft.shiftsFromLastDose, accessibilityID: "medForm.shiftsFromLastDose")
        ReliableToggle("Starting Time", isOn: $draft.hasHourlyStartTime.animation(), accessibilityID: "medForm.hasHourlyStartTime")
        if draft.hasHourlyStartTime {
            DatePicker("First dose", selection: hourlyStartBinding, displayedComponents: .hourAndMinute)
                .accessibilityLabel("First dose")
                .accessibilityIdentifier("medForm.hourlyStart")
        }
        ReliableToggle("Remind Me", isOn: $draft.remind, accessibilityID: "medForm.remind")
        #if os(iOS) && !SKIP
            if draft.remind, !draft.isQuiet, MedAlarmManager.isSupported {
                MedFormAlarmToggle(draft: draft)
            }
        #endif
    }

    private var hourlyStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.hourlyStartMinutes) },
            set: { draft.hourlyStartMinutes = ClockTime.minutes(of: $0) },
        )
    }
}

/// One row per time, the button that adds one, and the reminder switch.
struct MedFormTimeRows: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        ForEach($draft.times) { $time in
            VStack(alignment: .leading, spacing: 0) {
                DatePicker(
                    selection: clockBinding(for: $time),
                    displayedComponents: .hourAndMinute,
                ) {
                    Text(MedTimeGroup.group(forMinutes: time.minutes).label)
                }
                // What that time actually does — onset, easing off, and (for
                // the wake-promoting classes) how it sits against sleep.
                // Silent when the med has no acute profile to state.
                if let consequence = draft.timeConsequence {
                    MedTimeConsequenceLine(consequence: consequence, minutesOfDay: time.minutes)
                }
            }
            // Deletes by identity, never an offset; see MedDetailView's times.
            .swipeActions(edge: .trailing) {
                Button("Delete", role: .destructive) {
                    let id = time.id
                    withAnimation(.snappy) { draft.times.removeAll { $0.id == id } }
                }
            }
        }

        Button {
            withAnimation(.snappy) { draft.times.append(MedReminderTime(minutes: draft.nextSuggestedTime())) }
        } label: {
            Label(draft.times.isEmpty ? "Add a Time" : "Add Time", systemImage: "plus.circle.fill")
        }

        if !draft.times.isEmpty {
            ReliableToggle("Remind Me", isOn: $draft.remind, accessibilityID: "medForm.remind")
            #if os(iOS) && !SKIP
                if draft.remind, !draft.isQuiet, MedAlarmManager.isSupported {
                    MedFormAlarmToggle(draft: draft)
                }
            #endif
        }
    }

    private func clockBinding(for time: Binding<MedReminderTime>) -> Binding<Date> {
        Binding(
            get: { ClockTime.date(time.wrappedValue.minutes) },
            set: { time.wrappedValue.minutes = ClockTime.minutes(of: $0) },
        )
    }
}

/// Daily-window controls: optional start time, cutoff ("Take by"), and conditional
/// pre-cutoff reminder lead time.
struct MedFormWindowRows: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        ReliableToggle("Window Start", isOn: $draft.hasWindowStart.animation(), accessibilityID: "medForm.hasWindowStart")
        if draft.hasWindowStart {
            DatePicker(
                "Opens at",
                selection: windowStartBinding,
                displayedComponents: .hourAndMinute,
            )
            .accessibilityLabel("Opens at")
            .accessibilityIdentifier("medForm.windowStart")
        }
        DatePicker(
            "Take by",
            selection: cutoffBinding,
            displayedComponents: .hourAndMinute,
        )
        .accessibilityLabel("Take by")
        .accessibilityIdentifier("medForm.windowCutoff")
        ReliableToggle("Remind Me", isOn: $draft.remind, accessibilityID: "medForm.remind")
        if draft.remind {
            Picker("Before Cutoff", selection: $draft.preCutoffLead) {
                ForEach(PreCutoffLeadChoice.allCases) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            #if os(iOS) && !SKIP
                if !draft.isQuiet, MedAlarmManager.isSupported {
                    MedFormAlarmToggle(draft: draft)
                }
            #endif
        }
    }

    private var windowStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.windowStartMinutes) },
            set: { draft.windowStartMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var cutoffBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.cutoffMinutes) },
            set: { draft.cutoffMinutes = ClockTime.minutes(of: $0) },
        )
    }
}

/// What the schedule means, or what it still needs before ✓.
struct MedFormScheduleFooter: View {
    let draft: MedFormDraft

    @Query private var notificationPreferences: [NotificationPreferences]

    var body: some View {
        if draft.isAsNeeded {
            Text("Never marked missed. Setting a daily limit enables cumulative dose warnings.")
        } else if draft.isHourlyInterval {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if draft.shiftsFromLastDose {
                    Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
                } else {
                    Text("Repeats every \(draft.intervalHours) hours.")
                }
                if draft.remind {
                    #if os(iOS) && !SKIP
                        if !draft.isQuiet, MedAlarmManager.isSupported {
                            if draft.alarmAuthStatus == .unsupported {
                                Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                            } else if draft.useAlarm {
                                if draft.alarmAuthStatus == .denied {
                                    Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                                } else {
                                    Text("Rings an alarm at each time, even in Silent or Focus mode.")
                                }
                            }
                        } else if draft.isQuiet {
                            Text("Reminds quietly without an alarm.")
                        }
                    #else
                        if draft.isQuiet {
                            Text("Reminds quietly without an alarm.")
                        }
                    #endif
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if draft.frequency == .specificDays, draft.selectedWeekdays.isEmpty {
                    Text("Select at least one day.")
                }
                if draft.supportsShiftingInterval, draft.shiftsFromLastDose {
                    Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
                }
                if draft.timingMode == .timeWindow {
                    if !draft.isValidWindow {
                        Text("Window start must be before the cutoff time.")
                            .foregroundStyle(.red)
                    } else if draft.remind {
                        let fireMinutes = MedSchedule.preCutoffReminderMinutes(
                            cutoffMinutes: draft.cutoffMinutes,
                            leadMinutes: draft.preCutoffLead.rawValue,
                            windowStartMinutes: draft.hasWindowStart ? draft.windowStartMinutes : nil,
                        )
                        if draft.isQuiet {
                            Text("Reminds quietly at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                        } else {
                            #if os(iOS) && !SKIP
                                if MedAlarmManager.isSupported, draft.alarmAuthStatus == .unsupported {
                                    Text("Alarms aren't available on this device. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                                } else if draft.useAlarm, MedAlarmManager.isSupported {
                                    if draft.alarmAuthStatus == .denied {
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
                    } else {
                        Text("Marked missed after \(ClockTime.text(draft.cutoffMinutes)), still loggable if taken late.")
                    }
                } else if draft.times.isEmpty {
                    Text("No set time. This med still counts toward adherence once per due day.")
                } else if draft.remind {
                    if draft.isQuiet {
                        Text("Shares one grouped reminder per time of day with your other quiet meds.")
                    } else {
                        #if os(iOS) && !SKIP
                            if MedAlarmManager.isSupported, draft.alarmAuthStatus == .unsupported {
                                Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                            } else if draft.useAlarm, MedAlarmManager.isSupported {
                                if draft.alarmAuthStatus == .denied {
                                    Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                                } else {
                                    Text("Rings an alarm at each time, even in Silent or Focus mode.")
                                }
                            } else {
                                Text("A reminder at each time. If you don't log it, Piru asks again \(askAgainListText) later.")
                            }
                        #else
                            Text("A reminder at each time. If you don't log it, Piru asks again \(askAgainListText) later.")
                        #endif
                    }
                }
                if draft.timingMode == .fixedTimes, !draft.times.isEmpty, draft.timeConsequence != nil {
                    Text("Estimated onset and offset times come from this med's duration data, using the same model as the timeline.")
                }
            }
        }
    }

    private var askAgainCadence: [Int] {
        notificationPreferences.first?.askAgainDefaultMinutes ?? [10]
    }

    private var askAgainListText: String {
        askAgainCadence.map { String(localized: "\($0) min") }.joined(separator: ", ")
    }
}
