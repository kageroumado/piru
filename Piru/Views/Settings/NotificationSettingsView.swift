import SwiftData
import SwiftUI
import UserNotifications

/// The unified notification management screen: every notification type the app
/// can send, grouped into three navigable sections with per-type detail sheets.
struct NotificationSettingsView: View {
    @State private var prefs = NotificationPreferencesStore.shared
    @State private var authStatus: UNAuthorizationStatus?
    @State private var nextFireDates: [NotificationType: Date] = [:]
    @AppStorage("liveActivityEnabled") private var autoLiveActivity = false
    @AppStorage(CheckInScheduler.everySessionKey, store: UserDefaults(suiteName: AppIdentity.appGroup))
    private var checkInEverySession = false
    @AppStorage(FriendCheckInScheduler.enabledKey, store: UserDefaults(suiteName: AppIdentity.appGroup))
    private var checkOnFriends = false
    @Environment(\.scenePhase) private var scenePhase

    private var rowsDisabled: Bool {
        authStatus == .denied || !prefs.masterEnabled
    }

    var body: some View {
        List {
            Group {
                NotificationPermissionSection(status: authStatus) {
                    await requestPermission()
                }

                globalSection

                checkInSection
                friendCheckInSection

                alertsSection

                quietHoursSection
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Notifications")
        .inlineNavigationTitle()
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .onChange(of: prefs.typeEnabled) {
            Task { await refreshNextFireDates() }
        }
    }

    // MARK: - Sections

    private var globalSection: some View {
        Section {
            Toggle(isOn: pauseAllBinding) {
                CaptionedRowLabel(
                    title: "Pause All Notifications",
                    systemImage: "bell.slash",
                    caption: Text("Silences everything without losing your choices below."),
                )
            }
            .tint(Theme.accent)
            .disabled(authStatus == .denied)

            Toggle(isOn: $autoLiveActivity) {
                CaptionedRowLabel(
                    title: "Automatic Live Activity",
                    systemImage: "bolt.heart",
                    caption: Text("Show a Live Activity on your Lock Screen when tracking starts. You can also start one from any session."),
                )
            }
            .tint(Theme.accent)
        }
    }

    private var checkInSection: some View {
        Section {
            Toggle(isOn: $checkInEverySession) {
                Label("Check In on Every Session", systemImage: "quote.bubble")
            }
            .tint(Theme.accent)
            .onChange(of: checkInEverySession) { _, isOn in
                if isOn { Task { await requestPermission() } }
            }
        } footer: {
            Text("A session starts its check-ins as soon as you log a dose with a course to report on. The times follow what you took and move when you take more. Change or stop them from the session's menu.")
        }
    }

    private var friendCheckInSection: some View {
        Section {
            Toggle(isOn: $checkOnFriends) {
                Label("Check on Friends", systemImage: "person.2.wave.2")
            }
            .tint(Theme.accent)
            .onChange(of: checkOnFriends) { _, isOn in
                Task {
                    if isOn { await requestPermission() }
                    await FriendCheckInScheduler.sync()
                }
            }
        } footer: {
            Text("In a shared session, a reminder to see how each person is doing, at the turning points of what they logged. Check-ins and quiet hours apply.")
        }
    }

    private var alertsSection: some View {
        Section {
            ForEach(NotificationCategory.allCases, id: \.self) { category in
                NavigationLink {
                    NotificationTypeDetailSheet(
                        category: category,
                        nextFireDates: nextFireDates,
                        disabled: rowsDisabled,
                    )
                } label: {
                    CaptionedRowLabel(
                        title: category.title,
                        systemImage: category.symbol,
                        caption: Text(category.rowCaption),
                        detail: Text(enabledSummary(for: category)),
                    )
                }
                .disabled(rowsDisabled)
                .opacity(rowsDisabled ? 0.55 : 1)
            }
        } header: {
            Text("Alerts")
        }
    }

    private func enabledSummary(for category: NotificationCategory) -> String {
        let types = category.types
        let enabled = types.filter { prefs.isTypeEnabled($0) }
        if enabled.count == types.count {
            return String(localized: "All on")
        } else if enabled.isEmpty {
            return String(localized: "All off")
        } else {
            let names = enabled.map { String(localized: $0.shortTitle) }
            return names.joined(separator: ", ")
        }
    }

    private var quietHoursSection: some View {
        Section {
            Toggle(isOn: quietHoursBinding) {
                CaptionedRowLabel(
                    title: "Quiet Hours",
                    systemImage: "moon",
                    caption: Text("Nudges and re-asks stay silent during quiet hours. Scheduled reminders and safety warnings still come through."),
                )
            }
            .tint(Theme.accent)
            .disabled(authStatus == .denied)
            if prefs.quietHoursEnabled {
                DatePicker(
                    "Start",
                    selection: quietTimeBinding(\.quietHoursStartMinutes, apply: { start in
                        prefs.setQuietHours(enabled: true, startMinutes: start)
                    }),
                    displayedComponents: .hourAndMinute,
                )
                .accessibilityLabel(Text("Start time"))
                DatePicker(
                    "End",
                    selection: quietTimeBinding(\.quietHoursEndMinutes, apply: { end in
                        prefs.setQuietHours(enabled: true, endMinutes: end)
                    }),
                    displayedComponents: .hourAndMinute,
                )
                .accessibilityLabel(Text("End time"))
            }
        } header: {
            Text("Quiet Hours")
        }
    }

    // MARK: - Bindings

    private var pauseAllBinding: Binding<Bool> {
        Binding(
            get: { !prefs.masterEnabled },
            set: { prefs.setMasterEnabled(!$0) },
        )
    }

    private var quietHoursBinding: Binding<Bool> {
        Binding(
            get: { prefs.quietHoursEnabled },
            set: { prefs.setQuietHours(enabled: $0) },
        )
    }

    private func quietTimeBinding(
        _ keyPath: KeyPath<NotificationPreferencesStore, Int>,
        apply: @escaping (Int) -> Void,
    ) -> Binding<Date> {
        Binding(
            get: {
                let minutes = prefs[keyPath: keyPath]
                return Calendar.current.date(
                    bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now,
                ) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                apply((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            },
        )
    }

    // MARK: - Refresh

    private func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authStatus = settings.authorizationStatus
        await refreshNextFireDates()
    }

    private func refreshNextFireDates() async {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        var next: [NotificationType: Date] = [:]
        for request in pending {
            guard let type = NotificationType.allCases.first(where: { candidate in
                candidate.identifierPrefixes.contains { request.identifier.hasPrefix($0) }
            }) else { continue }
            let fireDate: Date? = switch request.trigger {
            case let calendar as UNCalendarNotificationTrigger: calendar.nextTriggerDate()
            case let interval as UNTimeIntervalNotificationTrigger: interval.nextTriggerDate()
            default: nil
            }
            guard let fireDate else { continue }
            next[type] = min(next[type] ?? .distantFuture, fireDate)
        }
        nextFireDates = next
    }

    private func requestPermission() async {
        _ = await DoseNotificationManager.requestAuthorization()
        await refresh()
    }
}

// MARK: - Detail Sheet

/// Drill-in for a notification category: per-type toggles with explanations,
/// per-type Time Sensitive delivery, and (for reminders) the editable Ask Again
/// cadence — the sole editor of `NotificationPreferences.askAgainDefaultMinutes`.
struct NotificationTypeDetailSheet: View {
    let category: NotificationCategory
    let nextFireDates: [NotificationType: Date]
    let disabled: Bool

    @State private var prefs = NotificationPreferencesStore.shared
    @Query private var notificationPreferences: [NotificationPreferences]

    var body: some View {
        List {
            Group {
                typesSection

                if category.types.contains(where: \.supportsTimeSensitive) {
                    timeSensitiveSection
                }

                if category == .reminders {
                    askAgainSection
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle(category.title)
        .inlineNavigationTitle()
    }

    private var typesSection: some View {
        Section {
            ForEach(category.types) { type in
                NotificationTypeRow(
                    type: type,
                    nextFireDate: nextFireDates[type],
                    disabled: disabled,
                )
            }
        } footer: {
            Text(category.sectionFooter)
        }
    }

    private var timeSensitiveSection: some View {
        Section {
            // Ids apart from typesSection's: on Android every section of a List is one
            // Compose LazyColumn, which aborts on a key it has already placed.
            ForEach(category.types.filter(\.supportsTimeSensitive), id: \.timeSensitiveRowID) { type in
                Toggle(isOn: timeSensitiveBinding(type)) {
                    Label(type.rowTitle, systemImage: type.rowSymbol)
                }
                .tint(Theme.accent)
            }
        } header: {
            Text("Time Sensitive")
        } footer: {
            Text("Time Sensitive notifications can break through Focus modes and the notification summary. Turn off any you'd rather have wait.")
        }
        .disabled(disabled)
    }

    private var askAgainSection: some View {
        Section {
            let cadence = notificationPreferences.first?.askAgainDefaultMinutes ?? [10]
            ForEach(Array(cadence.enumerated()), id: \.offset) { index, _ in
                HStack {
                    Text("Re-ask \(index + 1)")
                    Spacer()
                    Picker("", selection: askAgainMinutesBinding(index: index)) {
                        Text("5 min").tag(5)
                        Text("10 min").tag(10)
                        Text("15 min").tag(15)
                        Text("20 min").tag(20)
                        Text("30 min").tag(30)
                        Text("45 min").tag(45)
                        Text("60 min").tag(60)
                    }
                    .labelsHidden()
                }
            }
            Button {
                addReask()
            } label: {
                Label("Add Re-ask", systemImage: "plus.circle")
            }
            .disabled(cadence.count >= 4)
            if cadence.count > 1 {
                Button(role: .destructive) {
                    removeLastReask()
                } label: {
                    Label("Remove Last", systemImage: "minus.circle")
                }
            }
        } header: {
            Text("Ask Again")
        } footer: {
            Text("If a dose isn't logged, ask again after these intervals. Applies to every med. A med can override or opt out in its own settings.")
        }
    }

    // MARK: - Bindings

    private func timeSensitiveBinding(_ type: NotificationType) -> Binding<Bool> {
        Binding(
            get: { prefs.isTimeSensitiveEnabled(type) },
            set: { prefs.setTimeSensitive(type, $0) },
        )
    }

    private func askAgainMinutesBinding(index: Int) -> Binding<Int> {
        Binding(
            get: {
                let cadence = notificationPreferences.first?.askAgainDefaultMinutes ?? [10]
                return index < cadence.count ? cadence[index] : 10
            },
            set: { newValue in
                guard let record = notificationPreferences.first else { return }
                var cadence = record.askAgainDefaultMinutes
                if index < cadence.count {
                    cadence[index] = newValue
                    record.askAgainDefaultMinutes = cadence
                }
            },
        )
    }

    private func addReask() {
        guard let record = notificationPreferences.first else { return }
        var cadence = record.askAgainDefaultMinutes
        let last = cadence.last ?? 10
        cadence.append(min(last + 10, 60))
        record.askAgainDefaultMinutes = cadence
    }

    private func removeLastReask() {
        guard let record = notificationPreferences.first else { return }
        var cadence = record.askAgainDefaultMinutes
        guard cadence.count > 1 else { return }
        cadence.removeLast()
        record.askAgainDefaultMinutes = cadence
    }
}

extension NotificationCategory {
    /// The caption under the category's row on the Notifications screen: what
    /// its alerts are timed from and what clears them.
    var rowCaption: LocalizedStringKey {
        switch self {
        case .reminders:
            "Reminders fire at each med's times. Quiet meds share one reminder per time of day. Logging a dose clears its follow-ups."
        case .session:
            "Timed from the typical onset and duration of each dose you log, for its substance and route. These are estimates from published data. Piru doesn't sense anything."
        case .safety:
            "Totals include scheduled meds, as-needed doses, and everything else."
        }
    }

    var sectionFooter: LocalizedStringKey {
        switch self {
        case .reminders:
            "Quiet meds' reminders arrive silently: no buzz, no lock-screen wake. If you use iOS Scheduled Summary, they batch there."
        case .session:
            "Session notifications use estimated timing from your entries."
        case .safety:
            "Cumulative amount warnings use your logged entries and reference ranges. Coverage is incomplete."
        }
    }
}

// MARK: - Permission header

private struct NotificationPermissionSection: View {
    let status: UNAuthorizationStatus?
    let requestPermission: () async -> Void

    @State private var requesting = false

    var body: some View {
        Section {
            switch status {
            case .authorized, .provisional, .ephemeral:
                Label {
                    Text("Notifications Enabled")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.successText)
                        .accessibilityHidden(true)
                }
            case .denied:
                Label {
                    Text("Notifications Are Off")
                } icon: {
                    Image(systemName: "bell.slash.fill")
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
                Button {
                    openNotificationSettings()
                } label: {
                    Label("Open Settings", systemImage: "gear")
                }
            case .notDetermined:
                Button {
                    guard !requesting else { return }
                    requesting = true
                    Task {
                        await requestPermission()
                        requesting = false
                    }
                } label: {
                    Label(requesting ? "Asking…" : "Allow Notifications", systemImage: "bell.badge")
                }
            default:
                Label {
                    Text("Checking Permission…")
                } icon: {
                    ProgressView()
                }
            }
        } footer: {
            switch status {
            case .denied:
                Text("Notifications are turned off in Settings. Alerts below can't be delivered until they're allowed again.")
            case .notDetermined:
                Text("Piru asks the system once. You choose exactly what it sends below.")
            default:
                EmptyView()
            }
        }
    }
}

// MARK: - Type row

private struct NotificationTypeRow: View {
    let type: NotificationType
    let nextFireDate: Date?
    let disabled: Bool

    @State private var prefs = NotificationPreferencesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: enabledBinding) {
                Label(type.rowTitle, systemImage: type.rowSymbol)
            }
            .tint(Theme.accent)
            .accessibilityHint(Text(type.rowWhy))
            Text(type.rowWhy)
                .captionSecondary()
                .accessibilityHidden(true)
            if let nextFireDate, prefs.isEffectivelyEnabled(type) {
                Text("Next: \(nextFireDate, format: .dateTime.weekday(.wide).hour().minute())")
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
            }
        }
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { prefs.isTypeEnabled(type) },
            set: { prefs.setEnabled(type, $0) },
        )
    }
}

// MARK: - Row catalog copy

extension NotificationType {
    var rowTitle: LocalizedStringKey {
        switch self {
        case .hydration: "Hydration Reminders"
        case .sleep: "Sleep Reminders"
        case .phase: "Phase Alerts"
        case .cumulative: "Cumulative Dose Warnings"
        case .routine: "Med Reminders"
        case .routineFollowUp: "Ask Again"
        case .inventory: "Low Stock Alerts"
        case .checkIn: "Check-ins"
        }
    }

    var shortTitle: LocalizedStringResource {
        switch self {
        case .hydration: "Hydration"
        case .sleep: "Sleep"
        case .phase: "Phase"
        case .cumulative: "Cumulative"
        case .routine: "Reminders"
        case .routineFollowUp: "Ask Again"
        case .inventory: "Low Stock"
        case .checkIn: "Check-ins"
        }
    }

    var rowSymbol: String {
        switch self {
        case .hydration: "drop"
        case .sleep: "moon.zzz"
        case .phase: "waveform.path.ecg"
        case .cumulative: "exclamationmark.triangle"
        case .routine: "repeat"
        case .routineFollowUp: "clock.arrow.circlepath"
        case .inventory: "archivebox"
        case .checkIn: "quote.bubble"
        }
    }

    var rowWhy: LocalizedStringKey {
        switch self {
        case .hydration:
            "Water reminders timed from your entry."
        case .sleep:
            "A wind-down reminder late into long stimulant sessions."
        case .phase:
            "Timing cues at onset, come-up, and peak so you can anchor what you feel to the timeline."
        case .cumulative:
            "A heads-up when your 12-hour total of one substance reaches the heavy range listed in its sources."
        case .routine:
            "A reminder at each time you set for a med. Tapping it opens Quick Log with that time's meds staged."
        case .routineFollowUp:
            "Asks again a little later if a med still isn't logged, like snooze for an alarm. Adjustable per med."
        case .inventory:
            "A heads-up when something you track runs low or out, before the empty bottle surprises you."
        case .checkIn:
            "\"How is it going?\" at set points in a session, each opening a timestamped note. Off unless you turn it on, for one session or for every session."
        }
    }
}

private extension NotificationType {
    /// The row's id in the Time Sensitive section, apart from the type's own `id`
    /// that its row in the section above uses.
    var timeSensitiveRowID: String {
        "timeSensitive.\(rawValue)"
    }
}
