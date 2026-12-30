import SwiftData
import SwiftUI
import UserNotifications

/// The unified notification management screen: every notification type the app
/// can send, grouped into three navigable sections with per-type detail sheets.
struct NotificationSettingsView: View {
    @State private var prefs = NotificationPreferencesStore.shared
    @State private var authStatus: UNAuthorizationStatus?
    @State private var nextFireDates: [NotificationType: Date] = [:]
    @AppStorage(.liveActivityEnabled) private var autoLiveActivity
    @AppStorage(.checkInEverySession) private var checkInEverySession
    @AppStorage(.checkOnFriends) private var checkOnFriends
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

                #if os(iOS)
                    if MedAlarmManager.isSupported {
                        MedAlarmSoundSection()
                    }
                #endif

                quietHoursSection
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Notifications")
        .inlineNavigationTitle()
        // Reads again on appear, on every return to the foreground and on a
        // type switched on or off; a newer read cancels an older one.
        .task(id: RefreshTrigger(isActive: scenePhase == .active, typeEnabled: prefs.typeEnabled)) {
            guard scenePhase == .active else { return }
            await refresh()
        }
    }

    private struct RefreshTrigger: Equatable {
        let isActive: Bool
        let typeEnabled: [NotificationType: Bool]
    }

    // MARK: - Sections

    private var globalSection: some View {
        Section {
            Toggle(isOn: pauseAllBinding) {
                CaptionedRowLabel(
                    title: "Pause All Notifications",
                    systemImage: "bell.slash",
                    caption: Text("Mutes all notifications without changing your settings."),
                )
            }
            .tint(Theme.accent)
            .disabled(authStatus == .denied)

            Toggle(isOn: $autoLiveActivity) {
                CaptionedRowLabel(
                    title: "Automatic Live Activity",
                    systemImage: "bolt.heart",
                    caption: Text("Starts a Lock Screen Live Activity when a session begins. You can also start one from any session."),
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
            Text("Check-ins start when you log a dose with duration data, and shift if you log another dose. Edit or stop them from the session menu.")
                .wrappingFooter()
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
            Text("In a shared session, reminds you to check on each participant at key phases of their timeline. Check-ins and quiet hours apply.")
                .wrappingFooter()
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
                    caption: Text("Check-ins, session alerts, and follow-ups stay silent during quiet hours. Scheduled reminders and safety warnings still come through."),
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
        guard !Task.isCancelled else { return }
        authStatus = settings.authorizationStatus
        await refreshNextFireDates()
    }

    private func refreshNextFireDates() async {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        var next: [NotificationType: Date] = [:]
        for request in pending {
            guard let type = NotificationType.allCases.first(where: { candidate in
                request.identifier.hasPrefix(candidate.identifierPrefix)
            }) else { continue }
            let fireDate: Date? = switch request.trigger {
            case let calendar as UNCalendarNotificationTrigger: calendar.nextTriggerDate()
            case let interval as UNTimeIntervalNotificationTrigger: interval.nextTriggerDate()
            default: nil
            }
            guard let fireDate else { continue }
            next[type] = min(next[type] ?? .distantFuture, fireDate)
        }
        guard !Task.isCancelled else { return }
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
                .wrappingFooter()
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
                .wrappingFooter()
        }
        .disabled(disabled)
    }

    private var askAgainSection: some View {
        Section {
            let cadence = notificationPreferences.first?.askAgainDefaultMinutes ?? [10]
            ForEach(Array(cadence.enumerated()), id: \.offset) { index, _ in
                HStack {
                    Text("Follow-up \(index + 1)")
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
                Label("Add Follow-Up", systemImage: "plus.circle")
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
            Text("Follow-Up")
        } footer: {
            Text("If a dose isn't logged, send follow-up reminders after these intervals. Applies to all meds unless overridden in a med's settings.")
                .wrappingFooter()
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
            "Reminders arrive at each scheduled time. Quiet Meds share one reminder per time of day; logging a dose clears its follow-ups."
        case .session:
            "Timed from the typical onset and duration of each dose you log, for its substance and route. These are estimates from published data. Piru doesn't sense anything."
        case .safety:
            "Totals include scheduled meds, as-needed doses, and everything else."
        }
    }

    var sectionFooter: LocalizedStringKey {
        switch self {
        case .reminders:
            "Quiet Med reminders arrive silently with no vibration and without waking the Lock Screen. If Scheduled Summary is enabled, they are grouped there."
        case .session:
            "Session notifications use estimated timing from your entries."
        case .safety:
            "Cumulative dose warnings use your logged entries and reference ranges. Coverage is incomplete."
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
                    Label(requesting ? "Requesting…" : "Allow Notifications", systemImage: "bell.badge")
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
                    .wrappingFooter()
            case .notDetermined:
                Text("Required before Piru can send reminders or alerts.")
                    .wrappingFooter()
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
        case .routineFollowUp: "Follow-Up"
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
        case .routineFollowUp: "Follow-Up"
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
            "A reminder to rest late in long stimulant sessions."
        case .phase:
            "Notifications at estimated onset, come-up, and peak for your logged doses."
        case .cumulative:
            "Alerts you when your 12-hour total for a substance reaches the heavy range listed in its sources."
        case .routine:
            "A reminder at each scheduled time. Tapping it opens Quick Log with those meds ready to log."
        case .routineFollowUp:
            "Sends a follow-up reminder if a med isn't logged yet. Adjustable per med."
        case .inventory:
            "Alerts you when a tracked item runs low or runs out."
        case .checkIn:
            "\"How is it going?\" prompts at set points in a session, each opening a timestamped note. Off by default; turn on per session or for all sessions."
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
