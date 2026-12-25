#if os(iOS) && !targetEnvironment(macCatalyst)
    import AlarmKit
    import AppIntents
    import Foundation
    import SwiftData

    /// Secondary button action ("Log") on an AlarmKit medication alarm: stops the
    /// ringing alarm and logs today's due dose for that medication slot when the
    /// journal is unlocked.
    struct LogMedAlarmIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Log Medication"
        static let description = IntentDescription("Logs the medication dose from an alarm.")
        static let isDiscoverable = false

        @Parameter(title: "Alarm ID")
        var alarmID: String

        @Parameter(title: "Medication ID")
        var medSyncID: String

        @Parameter(title: "Slot Minutes")
        var slotMinutes: Int

        @Parameter(title: "Profile ID")
        var profileID: String

        init() {
            alarmID = ""
            medSyncID = ""
            slotMinutes = 0
            profileID = ""
        }

        init(alarmID: String, medSyncID: String, slotMinutes: Int, profileID: String) {
            self.alarmID = alarmID
            self.medSyncID = medSyncID
            self.slotMinutes = slotMinutes
            self.profileID = profileID
        }

        @MainActor
        func perform() async throws -> some IntentResult {
            if let uuid = UUID(uuidString: alarmID) {
                try? AlarmManager.shared.stop(id: uuid)
            }
            guard DoseIntentLogger.journalIsOpen(),
                  let syncUUID = UUID(uuidString: medSyncID),
                  let profile = UUID(uuidString: profileID),
                  ProfileSwitcher.canOpen(profile)
            else { return .result() }

            await SubstanceStore.shared.ensureAllLoaded()
            guard let container = ProfileDirectory.shared.container(for: profile, writable: true) else {
                return .result()
            }
            ProfileScope.$pinned.withValue(profile) {
                _ = MedAlarmActionHandler.logMed(
                    syncID: syncUUID,
                    slotMinutes: slotMinutes,
                    in: container.mainContext,
                )
            }
            return .result()
        }
    }

    /// Marks today's medication slot skipped and stops the ringing alarm.
    struct SkipMedAlarmIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Skip Today"
        static let description = IntentDescription("Marks today's medication reminder skipped.")
        static let isDiscoverable = false

        @Parameter(title: "Alarm ID")
        var alarmID: String

        @Parameter(title: "Skip Target")
        var skipTarget: String

        @Parameter(title: "Profile ID")
        var profileID: String

        init() {
            alarmID = ""
            skipTarget = ""
            profileID = ""
        }

        init(alarmID: String, skipTarget: String, profileID: String) {
            self.alarmID = alarmID
            self.skipTarget = skipTarget
            self.profileID = profileID
        }

        @MainActor
        func perform() async throws -> some IntentResult {
            if let uuid = UUID(uuidString: alarmID) {
                try? AlarmManager.shared.stop(id: uuid)
            }
            guard DoseIntentLogger.journalIsOpen(),
                  !skipTarget.isEmpty,
                  let profile = UUID(uuidString: profileID),
                  ProfileSwitcher.canOpen(profile),
                  let container = ProfileDirectory.shared.container(for: profile, writable: true)
            else { return .result() }

            ProfileScope.$pinned.withValue(profile) {
                MedAlarmActionHandler.skipMedToday(target: skipTarget, container: container)
            }
            return .result()
        }
    }

    /// Primary Stop button action on iOS 26.1+ (where Apple deprecated custom
    /// `stopButton` labels): silences the alarm while leaving today's slot open
    /// so the user can still log or receive follow-up reminders.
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
