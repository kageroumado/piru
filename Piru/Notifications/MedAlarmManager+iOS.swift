#if os(iOS) && !targetEnvironment(macCatalyst)
    import ActivityKit
    import AlarmKit
    import AppIntents
    import Foundation
    import os
    import SwiftUI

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
            let previousSlots = trackedSlots(for: profileID)

            guard mapAuthorization(manager.authorizationState) == .authorized else {
                for id in previousIDs {
                    try? manager.cancel(id: id)
                }
                saveTracked([:], for: profileID)
                return
            }

            // A ringing or snoozed alarm whose dose is still owed stays as the
            // system holds it. Everything else is cancelled before re-registering,
            // so a time, title or privacy change never collides with an old entry.
            let active = Set(((try? manager.alarms) ?? []).filter { $0.state != .scheduled }.map(\.id))
            let held = heldAlarms(active: active.intersection(previousIDs), slots: previousSlots, plan: plan)
            for id in previousIDs.subtracting(held) {
                try? manager.cancel(id: id)
            }

            var scheduled = previousSlots.filter { held.contains($0.key) }
            let accent = Theme.accent
            let sound: AlertConfiguration.AlertSound = MedAlarmSound.current().fileName.map { .named($0) } ?? .default

            for planned in plan.alarms where !held.contains(planned.id) {
                guard JournalResetGeneration.current() == generation else {
                    for id in scheduled.keys {
                        try? manager.cancel(id: id)
                    }
                    saveTracked([:], for: profileID)
                    return
                }

                let title = LocalizedStringResource(stringLiteral: planned.title)
                let alert = AlarmPresentation.Alert(
                    title: title,
                    secondaryButton: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz"),
                    secondaryButtonBehavior: .countdown,
                )
                let attributes = AlarmAttributes(
                    presentation: AlarmPresentation(
                        alert: alert,
                        countdown: AlarmPresentation.Countdown(title: title, pauseButton: nil),
                    ),
                    metadata: MedAlarmMetadata(),
                    tintColor: accent,
                )
                // Snooze is the system's own: the alert's second button starts the
                // post-alert countdown, and the alarm rings again when it runs out.
                let configuration = AlarmManager.AlarmConfiguration(
                    countdownDuration: Alarm.CountdownDuration(preAlert: nil, postAlert: snoozeSeconds),
                    schedule: alarmSchedule(for: planned.trigger),
                    attributes: attributes,
                    stopIntent: StopMedAlarmIntent(alarmID: planned.id.uuidString),
                    sound: sound,
                )

                do {
                    _ = try await manager.schedule(id: planned.id, configuration: configuration)
                    scheduled[planned.id] = TrackedSlot(
                        medSyncID: planned.medSyncID,
                        occurrenceSlot: planned.occurrenceSlot,
                        titlePrivacy: plan.titlePrivacy,
                    )
                } catch AlarmManager.AlarmError.maximumLimitReached {
                    Logger.medAlarms.warning("AlarmKit maximum alarm limit reached after scheduling \(scheduled.count) alarms")
                    break
                } catch {
                    Logger.medAlarms.error("Failed to schedule med alarm: \(error.localizedDescription, privacy: .public)")
                }
            }

            if JournalResetGeneration.current() != generation {
                for id in scheduled.keys {
                    try? manager.cancel(id: id)
                }
                saveTracked([:], for: profileID)
                return
            }
            saveTracked(scheduled, for: profileID)
        }

        private static func saveTracked(_ slots: [UUID: TrackedSlot], for profileID: UUID) {
            saveTrackedIDs(Set(slots.keys), for: profileID)
            saveTrackedSlots(slots, for: profileID)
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
                    saveTracked([:], for: profileID)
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
