#if os(iOS) && !targetEnvironment(macCatalyst)
    import AlarmKit
    import AppIntents

    /// What a med alarm carries beside its presentation, shared with the Live
    /// Activity extension that draws its snooze countdown. Empty: the title is
    /// all the system holds about the dose, and it follows the privacy settings.
    nonisolated struct MedAlarmMetadata: AlarmMetadata {}

    /// Stops a ringing or snoozed med alarm and leaves today's slot open, so the
    /// dose can still be logged and its follow-up reminders still come.
    struct StopMedAlarmIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Stop Alarm"
        static let description = IntentDescription("Stops the ringing medication alarm.")
        static let isDiscoverable = false

        @Parameter(title: "Alarm ID")
        var alarmID: String

        init() {
            alarmID = ""
        }

        init(alarmID: String) {
            self.alarmID = alarmID
        }

        @MainActor
        func perform() async throws -> some IntentResult {
            if let uuid = UUID(uuidString: alarmID) {
                try? AlarmManager.shared.stop(id: uuid)
            }
            return .result()
        }
    }
#endif
