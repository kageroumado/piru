#if os(iOS) && !targetEnvironment(macCatalyst)
    import ActivityKit
    import AlarmKit
    import AppIntents
    import Foundation
    import os
    import SwiftUI

    @available(iOS 26.0, *)
    struct MedAlarmMetadata: AlarmMetadata {
        var medSyncID: String
        var slotMinutes: Int
        var skipTarget: String
    }

    extension MedAlarmManager {
        static var isSupported: Bool {
            if #available(iOS 26.1, *) { return true }
            return false
        }

        static var authorizationStatus: MedAlarmAuthorizationStatus {
            guard #available(iOS 26.1, *) else { return .unsupported }
            return mapAuthorization(AlarmManager.shared.authorizationState)
        }

        static var canDeliverAlarms: Bool {
            authorizationStatus == .authorized
        }

        @discardableResult
        static func requestAuthorization() async -> MedAlarmAuthorizationStatus {
            guard #available(iOS 26.1, *) else { return .unsupported }
            do {
                let state = try await AlarmManager.shared.requestAuthorization()
                return mapAuthorization(state)
            } catch {
                Logger.medAlarms.error("AlarmKit authorization failed: \(error.localizedDescription, privacy: .public)")
                let current = authorizationStatus
                return current == .notDetermined ? .unsupported : current
            }
        }

        static func applyPlan(_ plan: AlarmPlan, profileID: UUID, generation: Int) async {
            guard #available(iOS 26.1, *) else { return }
            guard JournalResetGeneration.current() == generation else { return }

            let manager = AlarmManager.shared
            let previousIDs = trackedIDs(for: profileID)

            guard !plan.alarms.isEmpty, mapAuthorization(manager.authorizationState) == .authorized else {
                for id in previousIDs {
                    try? manager.cancel(id: id)
                }
                saveTrackedIDs([], for: profileID)
                return
            }

            // Cancel every previously scheduled alarm for this profile before re-registering
            // so time, title, or privacy changes never collide with an existing AlarmKit entry.
            for id in previousIDs {
                try? manager.cancel(id: id)
            }

            var scheduled: Set<UUID> = []
            let accent = Theme.accent

            for planned in plan.alarms {
                guard JournalResetGeneration.current() == generation else {
                    for id in scheduled {
                        try? manager.cancel(id: id)
                    }
                    saveTrackedIDs([], for: profileID)
                    return
                }

                let logButton = AlarmButton(
                    text: "Log",
                    textColor: .white,
                    systemImageName: "checkmark.circle.fill",
                )
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: planned.title),
                    secondaryButton: logButton,
                    secondaryButtonBehavior: .custom,
                )
                let presentation = AlarmPresentation(alert: alert)
                let metadata = MedAlarmMetadata(
                    medSyncID: planned.medSyncID.uuidString,
                    slotMinutes: planned.slotMinutes,
                    skipTarget: planned.skipTarget,
                )
                let attributes = AlarmAttributes(
                    presentation: presentation,
                    metadata: metadata,
                    tintColor: accent,
                )
                let configuration = AlarmManager.AlarmConfiguration.alarm(
                    schedule: alarmSchedule(for: planned.trigger),
                    attributes: attributes,
                    stopIntent: StopMedAlarmIntent(alarmID: planned.id.uuidString),
                    secondaryIntent: LogMedAlarmIntent(
                        alarmID: planned.id.uuidString,
                        medSyncID: planned.medSyncID.uuidString,
                        slotMinutes: planned.slotMinutes,
                        profileID: planned.profileID.uuidString,
                    ),
                )

                do {
                    _ = try await manager.schedule(id: planned.id, configuration: configuration)
                    scheduled.insert(planned.id)
                } catch AlarmManager.AlarmError.maximumLimitReached {
                    Logger.medAlarms.warning("AlarmKit maximum alarm limit reached after scheduling \(scheduled.count) alarms")
                    break
                } catch {
                    Logger.medAlarms.error("Failed to schedule med alarm: \(error.localizedDescription, privacy: .public)")
                }
            }

            if JournalResetGeneration.current() != generation {
                for id in scheduled {
                    try? manager.cancel(id: id)
                }
                saveTrackedIDs([], for: profileID)
                return
            }
            saveTrackedIDs(scheduled, for: profileID)
        }

        static func cancelAll(keeping keptProfiles: Set<UUID> = []) async {
            guard #available(iOS 26.1, *) else { return }
            let manager = AlarmManager.shared
            let profiles = ProfileDirectory.shared.profiles.map(\.id)
            var keptAlarmIDs: Set<UUID> = []

            for profileID in profiles {
                let ids = trackedIDs(for: profileID)
                if keptProfiles.contains(profileID) {
                    keptAlarmIDs.formUnion(ids)
                } else {
                    for id in ids {
                        try? manager.cancel(id: id)
                    }
                    saveTrackedIDs([], for: profileID)
                }
            }

            // Sweep any remaining untracked Piru alarms when no hidden profiles remain.
            if keptProfiles.isEmpty, let existing = try? manager.alarms {
                for alarm in existing where !keptAlarmIDs.contains(alarm.id) {
                    try? manager.cancel(id: alarm.id)
                }
            }
        }

        @available(iOS 26.1, *)
        private static func mapAuthorization(_ state: AlarmManager.AuthorizationState) -> MedAlarmAuthorizationStatus {
            switch state {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized: .authorized
            @unknown default: .denied
            }
        }

        @available(iOS 26.1, *)
        private static func alarmSchedule(for trigger: PlannedAlarm.Trigger) -> Alarm.Schedule {
            switch trigger {
            case let .fixed(date):
                return .fixed(date)
            case let .weekly(hour, minute, weekdays):
                let mapped = weekdays.compactMap(localeWeekday(for:))
                return .relative(Alarm.Schedule.Relative(
                    time: Alarm.Schedule.Relative.Time(hour: hour, minute: minute),
                    repeats: mapped.isEmpty ? .never : .weekly(mapped),
                ))
            }
        }

        private static func localeWeekday(for calendarWeekday: Int) -> Locale.Weekday? {
            switch calendarWeekday {
            case 1: .sunday
            case 2: .monday
            case 3: .tuesday
            case 4: .wednesday
            case 5: .thursday
            case 6: .friday
            case 7: .saturday
            default: nil
            }
        }
    }
#else
    extension MedAlarmManager {
        static var isSupported: Bool {
            false
        }

        static var authorizationStatus: MedAlarmAuthorizationStatus {
            .unsupported
        }

        static var canDeliverAlarms: Bool {
            false
        }

        @discardableResult
        static func requestAuthorization() async -> MedAlarmAuthorizationStatus {
            .unsupported
        }

        static func applyPlan(_: AlarmPlan, profileID _: UUID, generation _: Int) async {}

        static func cancelAll(keeping _: Set<UUID> = []) async {}
    }
#endif
