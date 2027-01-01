#if os(iOS) && !targetEnvironment(macCatalyst)
    import ActivityKit
    import AlarmKit
    import AppIntents
    import Foundation
    import os
    import SwiftUI

    extension MedAlarmManager {
        static var isSupported: Bool {
            true
        }

        static var authorizationStatus: MedAlarmAuthorizationStatus {
            mapAuthorization(AlarmManager.shared.authorizationState)
        }

        static var canDeliverAlarms: Bool {
            authorizationStatus == .authorized
        }

        @discardableResult
        static func requestAuthorization() async -> MedAlarmAuthorizationStatus {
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
            guard JournalResetGeneration.current() == generation else { return }

            let manager = AlarmManager.shared
            let previousIDs = trackedIDs(for: profileID)
            let previousSlots = trackedSlots(for: profileID)

            guard mapAuthorization(manager.authorizationState) == .authorized else {
                for id in previousIDs {
                    try? manager.cancel(id: id)
                    scheduledAs[id] = nil
                }
                saveTracked([:], for: profileID)
                return
            }

            // A ringing or snoozed alarm whose dose is still owed stays as the
            // system holds it, and so does one still waiting exactly as this
            // plan would write it. Everything else is cancelled before
            // re-registering, so a time, title or privacy change never collides
            // with an old entry.
            let systemAlarms = (try? manager.alarms) ?? []
            let active = Set(systemAlarms.filter { $0.state != .scheduled }.map(\.id))
            let waiting = Set(systemAlarms.filter { $0.state == .scheduled }.map(\.id))
            let held = heldAlarms(active: active.intersection(previousIDs), slots: previousSlots, plan: plan)
            let accent = Theme.accent
            let soundName = MedAlarmSound.current().fileName
            let sound = alertSound(named: soundName)
            // The decoy journal may have come up since the plan was made: an
            // alarm of a journal now behind it is set under the hidden title.
            func titlePrivacy() -> TitlePrivacy {
                DecoyJournal.shared.hiddenProfileIDs.contains(profileID)
                    ? plan.titlePrivacy.union(.hidesDetails) : plan.titlePrivacy
            }
            func record(_ planned: PlannedAlarm, _ privacy: TitlePrivacy) -> ScheduledAlarm {
                ScheduledAlarm(planned: planned, titlePrivacy: privacy, soundName: soundName, accent: accent)
            }
            let privacyNow = titlePrivacy()
            let unchanged = Set(plan.alarms.filter { planned in
                !held.contains(planned.id) && previousIDs.contains(planned.id) && waiting.contains(planned.id)
                    && scheduledAs[planned.id] == record(planned, privacyNow)
            }.map(\.id))
            for id in previousIDs.subtracting(held).subtracting(unchanged) {
                try? manager.cancel(id: id)
                scheduledAs[id] = nil
            }

            var scheduled = previousSlots.filter { held.contains($0.key) }
            for planned in plan.alarms where unchanged.contains(planned.id) {
                scheduled[planned.id] = TrackedSlot(
                    medSyncID: planned.medSyncID,
                    occurrenceSlot: planned.occurrenceSlot,
                    titlePrivacy: privacyNow,
                )
            }

            func outcome() -> PlanOutcome {
                planOutcome(profileID: profileID, generation: generation, currentGeneration: JournalResetGeneration.current())
            }
            func abandon(_ outcome: PlanOutcome) {
                for id in scheduled.keys {
                    try? manager.cancel(id: id)
                    scheduledAs[id] = nil
                }
                if outcome == .cancel(forgetTracked: true) { saveTracked([:], for: profileID) }
            }

            for planned in plan.alarms where !held.contains(planned.id) && !unchanged.contains(planned.id) {
                let next = outcome()
                guard next == .record else {
                    abandon(next)
                    return
                }

                let privacy = titlePrivacy()
                let configuration = configuration(
                    id: planned.id,
                    title: privacy.contains(.hidesDetails) ? NotificationDisclosure.hiddenTitle : planned.title,
                    schedule: alarmSchedule(for: planned.trigger),
                    sound: sound,
                    accent: accent,
                )

                do {
                    _ = try await manager.schedule(id: planned.id, configuration: configuration)
                    scheduled[planned.id] = TrackedSlot(
                        medSyncID: planned.medSyncID,
                        occurrenceSlot: planned.occurrenceSlot,
                        titlePrivacy: privacy,
                    )
                    scheduledAs[planned.id] = record(planned, privacy)
                } catch AlarmManager.AlarmError.maximumLimitReached {
                    Logger.medAlarms.warning("AlarmKit maximum alarm limit reached after scheduling \(scheduled.count) alarms")
                    break
                } catch {
                    Logger.medAlarms.error("Failed to schedule med alarm: \(error.localizedDescription, privacy: .public)")
                }
            }

            let last = outcome()
            guard last == .record else {
                abandon(last)
                return
            }
            // One set by name while the decoy journal was coming up goes: its
            // reminder still comes, in the hidden form.
            if DecoyJournal.shared.hiddenProfileIDs.contains(profileID) {
                for (id, slot) in scheduled where !slot.titlePrivacy.contains(.hidesDetails) {
                    try? manager.cancel(id: id)
                    scheduled[id] = nil
                    scheduledAs[id] = nil
                }
            }
            saveTracked(scheduled, for: profileID)
        }

        /// What this process registered each alarm as, so a resync leaves one the
        /// plan would write again unchanged as it is. Empty at launch: the first
        /// resync of a process registers every alarm afresh.
        private static var scheduledAs: [UUID: ScheduledAlarm] = [:]

        /// Everything an alarm's registration is made from.
        private struct ScheduledAlarm: Equatable {
            let planned: PlannedAlarm
            let titlePrivacy: TitlePrivacy
            let soundName: String?
            let accent: Color
        }

        private static func saveTracked(_ slots: [UUID: TrackedSlot], for profileID: UUID) {
            saveTrackedIDs(Set(slots.keys), for: profileID)
            saveTrackedSlots(slots, for: profileID)
        }

        private static func alertSound(named fileName: String?) -> AlertConfiguration.AlertSound {
            fileName.map { .named($0) } ?? .default
        }

        /// One med alarm as AlarmKit takes it. Snooze is the system's own: the
        /// alert's second button starts the post-alert countdown, and the alarm
        /// rings again when it runs out.
        private static func configuration(
            id: UUID,
            title: String,
            schedule: Alarm.Schedule,
            sound: AlertConfiguration.AlertSound,
            accent: Color,
        ) -> sending AlarmManager.AlarmConfiguration<MedAlarmMetadata> {
            let title = LocalizedStringResource(stringLiteral: title)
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
            return AlarmManager.AlarmConfiguration(
                countdownDuration: Alarm.CountdownDuration(preAlert: nil, postAlert: snoozeSeconds),
                schedule: schedule,
                attributes: attributes,
                stopIntent: StopMedAlarmIntent(alarmID: id.uuidString),
                sound: sound,
            )
        }

        /// The decoy journal is showing: the alarms of the journals behind it
        /// are set again under the hidden title. AlarmKit rewrites nothing in
        /// place and those journals stay closed behind the lens, so each alarm
        /// is read back from the system and registered again on its own
        /// schedule. One that is ringing or snoozed, or that cannot be set
        /// again, is cancelled: its reminder, already in the hidden form, still
        /// comes.
        static func hideTitles(ofProfiles profiles: Set<UUID>) async {
            guard !profiles.isEmpty else { return }
            // A reminder sync still setting alarms would set named ones after
            // this pass; it finishes first. One this misses is caught when the
            // pass runs again (``PrivacyEffects/reconcileNotifications(afterChange:)``).
            await DoseNotificationManager.pendingReplacement?.value
            let manager = AlarmManager.shared
            let registered = Dictionary(
                ((try? manager.alarms) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first },
            )
            let scheduled = Set(registered.values.filter { $0.state == .scheduled }.map(\.id))
            let sound = alertSound(named: MedAlarmSound.current().fileName)
            let accent = Theme.accent
            for profile in profiles {
                var slots = trackedSlots(for: profile)
                var tracked = trackedIDs(for: profile)
                let pass = hiddenTitlePass(tracked: tracked, slots: slots, scheduled: scheduled)
                // What this process registered is forgotten, so the way back
                // registers each of them under its own title again.
                for id in pass.cancel.union(pass.reset) {
                    try? manager.cancel(id: id)
                    tracked.remove(id)
                    scheduledAs[id] = nil
                }
                for id in pass.reset {
                    guard let schedule = registered[id]?.schedule else { continue }
                    let configuration = configuration(
                        id: id, title: NotificationDisclosure.hiddenTitle, schedule: schedule, sound: sound, accent: accent,
                    )
                    do {
                        _ = try await manager.schedule(id: id, configuration: configuration)
                        tracked.insert(id)
                        if let slot = slots[id] {
                            slots[id] = TrackedSlot(
                                medSyncID: slot.medSyncID,
                                occurrenceSlot: slot.occurrenceSlot,
                                titlePrivacy: slot.titlePrivacy.union(.hidesDetails),
                            )
                        }
                    } catch {
                        Logger.medAlarms.error("Failed to hide a med alarm's title: \(error.localizedDescription, privacy: .public)")
                    }
                }
                saveTrackedIDs(tracked, for: profile)
                saveTrackedSlots(slots.filter { tracked.contains($0.key) }, for: profile)
            }
        }

        static func cancelAll(keeping keptProfiles: Set<UUID> = []) async {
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
                        scheduledAs[id] = nil
                    }
                    saveTracked([:], for: profileID)
                }
            }

            // Sweep any remaining untracked Piru alarms when no hidden profiles remain.
            if keptProfiles.isEmpty, let existing = try? manager.alarms {
                for alarm in existing where !keptAlarmIDs.contains(alarm.id) {
                    try? manager.cancel(id: alarm.id)
                    scheduledAs[alarm.id] = nil
                }
            }
        }

        private static func mapAuthorization(_ state: AlarmManager.AuthorizationState) -> MedAlarmAuthorizationStatus {
            switch state {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized: .authorized
            @unknown default: .denied
            }
        }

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

        static func hideTitles(ofProfiles _: Set<UUID>) async {}

        static func cancelAll(keeping _: Set<UUID> = []) async {}
    }
#endif
