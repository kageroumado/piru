import CryptoKit
import Foundation
import os
import SwiftData

/// Keeps `DailyDoseItem.useAlarm` device-local for multi-device sync while still
/// round-tripping in Piru native backups (`PiruDailyDoseData`). AlarmKit is iOS-only
/// and requires per-device alarm authorization.
extension DailyDoseItem {
    nonisolated static let syncLocalAttributeNames: Set<String> = ["useAlarm"]
}

/// Cross-platform mirror of `AlarmKit.AlarmManager.AuthorizationState`.
nonisolated enum MedAlarmAuthorizationStatus: Equatable, Sendable {
    case unsupported
    case notDetermined
    case denied
    case authorized
}

/// Platform-independent AlarmKit planning, deterministic alarm identity, and action
/// execution for opt-in medication alarms (`DailyDoseItem.useAlarm`).
///
/// The iOS 26.1+ `AlarmKit` driver lives in `MedAlarmManager+iOS.swift` (excluded on
/// macOS and Android); non-iOS platforms use the no-op stubs at the bottom of this file.
@MainActor
enum MedAlarmManager {
    /// Local-only UserDefaults key holding tracked alarm UUID strings per profile so
    /// removed, edited, or paused meds cancel cleanly.
    nonisolated static let scheduledIDsKey = "medAlarmScheduledIDs"

    /// Conservative ceiling under iOS's per-app AlarmKit limit.
    nonisolated static let maxScheduledAlarms = 24

    private nonisolated static let idDomain = "glass.kagerou.piru.medAlarm.v1\n"

    /// One AlarmKit alarm derived from a scheduled medication slot.
    nonisolated struct PlannedAlarm: Equatable, Sendable {
        enum Trigger: Equatable, Sendable {
            /// Repeats weekly on `weekdays` (Foundation `Calendar` convention: 1 = Sunday … 7 = Saturday).
            case weekly(hour: Int, minute: Int, weekdays: [Int])
            /// One-shot absolute fire date.
            case fixed(Date)
        }

        let id: UUID
        let profileID: UUID
        let medSyncID: UUID
        let slotMinutes: Int
        let skipTarget: String
        let title: String
        let trigger: Trigger

        /// Earliest upcoming fire date at or after `now`, used for deterministic capping.
        func nextFireDate(after now: Date, calendar: Calendar) -> Date {
            switch trigger {
            case let .fixed(date):
                return date
            case let .weekly(hour, minute, weekdays):
                let candidates = weekdays.compactMap { weekday in
                    calendar.nextDate(
                        after: now,
                        matching: DateComponents(hour: hour, minute: minute, weekday: weekday),
                        matchingPolicy: .nextTime,
                    )
                }
                return candidates.min() ?? .distantFuture
            }
        }
    }

    /// Output of one alarm reconciliation pass.
    nonisolated struct AlarmPlan: Equatable, Sendable {
        var alarms: [PlannedAlarm] = []
        /// Earliest time a background resync can restore a repeating alarm that
        /// one-shots temporarily stood in for (e.g. today's slot was taken early).
        var resyncAfter: Date?
    }

    /// Stable UUID v5 derived from profile, med syncID, slot minutes, and schedule discriminator.
    nonisolated static func alarmID(
        profileID: UUID,
        medSyncID: UUID,
        slotMinutes: Int,
        discriminator: String,
    ) -> UUID {
        let payload = "\(idDomain)\(profileID.uuidString.lowercased())\n\(medSyncID.uuidString.lowercased())\n\(slotMinutes)\n\(discriminator)"
        let digest = Array(SHA256.hash(data: Data(payload.utf8)))
        var bytes = (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15],
        )
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }

    /// Plan all opt-in AlarmKit alarms for `items` in the active profile.
    static func planAlarms(
        items: [DailyDoseItem],
        satisfiedSlots: Set<String>,
        lastDoses: [UUID: MedSchedule.LastDoseAnchor] = [:],
        remindersAllowed: Bool = true,
        hidesNames: Bool = false,
        hidesDetails: Bool = false,
        profileID: UUID = ProfileScope.currentID,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> AlarmPlan {
        guard remindersAllowed else { return AlarmPlan() }

        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let eligible = items.filter {
            !$0.isQuiet && $0.useAlarm && $0.hasConfiguredReminder
        }

        var planned: [PlannedAlarm] = []
        var resyncAfter: Date?

        for item in eligible {
            let name = if let productName = item.productName {
                productName
            } else {
                CustomSubstanceStore.shared.displayName(for: item.substance)
            }
            let doseText = "\(item.amount.doseFormatted) \(item.unit.unitDisplay(for: item.amount))"
            let title = alarmTitle(
                name: name,
                doseText: doseText,
                hidesNames: hidesNames,
                hidesDetails: hidesDetails,
            )

            let schedule = (
                start: item.startDate,
                frequency: item.frequency,
                days: item.frequencyDays,
                interval: item.frequencyIntervalDays,
            )
            let isDue = { (day: Date) in
                MedSchedule.isDue(
                    startDate: schedule.start,
                    frequency: schedule.frequency,
                    frequencyDays: schedule.days,
                    intervalDays: schedule.interval,
                    on: day,
                    calendar: calendar,
                )
            }

            if item.isHourlyInterval || item.usesShiftingInterval {
                let isWindowShifting = item.hasDailyWindow && item.preCutoffReminderMinutes != nil
                let effectiveTimes: [Int] = if isWindowShifting,
                                               let cutoff = item.cutoffMinutes,
                                               let lead = item.preCutoffReminderMinutes {
                    [MedSchedule.preCutoffReminderMinutes(
                        cutoffMinutes: cutoff,
                        leadMinutes: lead,
                        windowStartMinutes: item.windowStartMinutes,
                        boundaryHour: boundaryHour,
                    )]
                } else {
                    item.reminderTimesMinutes
                }
                let satisfiedMinutes: Set<Int> = Set(effectiveTimes.filter { time in
                    let key = RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: isWindowShifting ? nil : time,
                    )
                    return satisfiedSlots.contains(key)
                })
                let anySatisfied = satisfiedSlots.contains(RoutineOccurrenceService.slotKey(
                    substance: item.substance, substanceUID: item.substanceUID,
                    route: item.route, slotMinutes: nil,
                ))
                let firings = MedSchedule.nextIntervalReminderDates(
                    intervalHours: item.intervalHours,
                    frequency: item.frequency,
                    intervalDays: item.frequencyIntervalDays,
                    shiftsFromLastDose: item.shiftsFromLastDose,
                    startDate: item.startDate,
                    reminderTimesMinutes: effectiveTimes,
                    lastDose: lastDoses[item.syncID],
                    satisfiedSlots: satisfiedMinutes,
                    satisfiedToday: isWindowShifting ? anySatisfied : false,
                    limit: DoseNotificationManager.duePrimariesPerSlot,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                )
                for fireDate in firings where fireDate > now {
                    let clock = MedSchedule.clockMinutes(of: fireDate, calendar: calendar)
                    let occSlot: Int? = isWindowShifting ? nil : clock
                    let slotKey = RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: occSlot,
                    )
                    if calendar.journalDay(for: fireDate, boundaryHour: boundaryHour) == today,
                       satisfiedSlots.contains(slotKey) {
                        continue
                    }
                    planned.append(PlannedAlarm(
                        id: alarmID(
                            profileID: profileID,
                            medSyncID: item.syncID,
                            slotMinutes: clock,
                            discriminator: "interval-\(Int(fireDate.timeIntervalSince1970))",
                        ),
                        profileID: profileID,
                        medSyncID: item.syncID,
                        slotMinutes: clock,
                        skipTarget: "slot|\(slotKey)",
                        title: title,
                        trigger: .fixed(fireDate),
                    ))
                }
                continue
            }

            let triggerSlots: [(fireTime: Int, occurrenceSlot: Int?)] = if item.hasDailyWindow,
                                                                           let cutoff = item.cutoffMinutes,
                                                                           let lead = item.preCutoffReminderMinutes {
                [(
                    fireTime: MedSchedule.preCutoffReminderMinutes(
                        cutoffMinutes: cutoff,
                        leadMinutes: lead,
                        windowStartMinutes: item.windowStartMinutes,
                        boundaryHour: boundaryHour,
                    ),
                    occurrenceSlot: nil,
                )]
            } else {
                item.reminderTimesMinutes.sorted().map { (fireTime: $0, occurrenceSlot: $0) }
            }

            for triggerSlot in triggerSlots {
                let timeMinutes = triggerSlot.fireTime
                let slotKey = RoutineOccurrenceService.slotKey(
                    substance: item.substance,
                    substanceUID: item.substanceUID,
                    route: item.route,
                    slotMinutes: triggerSlot.occurrenceSlot,
                )
                let satisfied = satisfiedSlots.contains(slotKey)
                let skipTarget = "slot|\(slotKey)"
                let todaysFiring = calendar.date(ofSlot: timeMinutes, inJournalDay: today, boundaryHour: boundaryHour)

                // Weekly recurrence for specific weekdays when journal day matches calendar day
                // and today's firing does not need to be skipped.
                let specificWeekdays = Array(Set(item.frequencyDays.filter { (1 ... 7).contains($0) })).sorted()
                let canRepeatSpecificDays = item.frequency == .specificDays
                    && !specificWeekdays.isEmpty
                    && timeMinutes >= boundaryHour * 60
                    && item.startDate <= today
                    && !(satisfied && isDue(today) && todaysFiring > now)

                if canRepeatSpecificDays {
                    planned.append(PlannedAlarm(
                        id: alarmID(
                            profileID: profileID,
                            medSyncID: item.syncID,
                            slotMinutes: timeMinutes,
                            discriminator: "repeat",
                        ),
                        profileID: profileID,
                        medSyncID: item.syncID,
                        slotMinutes: timeMinutes,
                        skipTarget: skipTarget,
                        title: title,
                        trigger: .weekly(hour: timeMinutes / 60, minute: timeMinutes % 60, weekdays: specificWeekdays),
                    ))
                    continue
                }

                if let firings = DoseNotificationManager.primaryFirings(
                    timeMinutes: timeMinutes,
                    everyDay: item.frequency == .daily,
                    isDue: isDue,
                    satisfiedToday: satisfied,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ) {
                    if item.frequency == .daily || item.frequency == .specificDays {
                        let restorable = satisfied && todaysFiring > now ? todaysFiring : firings.first?.fireDate
                        if let restorable {
                            resyncAfter = min(resyncAfter ?? restorable, restorable)
                        }
                    }
                    for firing in firings where firing.fireDate > now {
                        planned.append(PlannedAlarm(
                            id: alarmID(
                                profileID: profileID,
                                medSyncID: item.syncID,
                                slotMinutes: timeMinutes,
                                discriminator: firing.dayKey,
                            ),
                            profileID: profileID,
                            medSyncID: item.syncID,
                            slotMinutes: timeMinutes,
                            skipTarget: skipTarget,
                            title: title,
                            trigger: .fixed(firing.fireDate),
                        ))
                    }
                } else {
                    planned.append(PlannedAlarm(
                        id: alarmID(
                            profileID: profileID,
                            medSyncID: item.syncID,
                            slotMinutes: timeMinutes,
                            discriminator: "repeat",
                        ),
                        profileID: profileID,
                        medSyncID: item.syncID,
                        slotMinutes: timeMinutes,
                        skipTarget: skipTarget,
                        title: title,
                        trigger: .weekly(
                            hour: timeMinutes / 60,
                            minute: timeMinutes % 60,
                            weekdays: Array(1 ... 7),
                        ),
                    ))
                }
            }
        }

        let capped = Array(
            planned
                .sorted { $0.nextFireDate(after: now, calendar: calendar) < $1.nextFireDate(after: now, calendar: calendar) }
                .prefix(maxScheduledAlarms),
        )
        return AlarmPlan(alarms: capped, resyncAfter: resyncAfter)
    }

    static func alarmTitle(
        name: String,
        doseText: String,
        hidesNames: Bool,
        hidesDetails: Bool,
    ) -> String {
        if hidesDetails {
            return NotificationDisclosure.hiddenTitle
        }
        if hidesNames {
            return ProfileScope.personalized(DoseNotificationManager.unnamedTitle)
        }
        return ProfileScope.personalized("\(name) · \(doseText)")
    }

    // MARK: - Tracked ID storage

    static func trackedIDs(for profileID: UUID, defaults: UserDefaults = .standard) -> Set<UUID> {
        let key = ProfileScope.key(scheduledIDsKey, for: profileID)
        let raw = defaults.stringArray(forKey: key) ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    static func saveTrackedIDs(_ ids: Set<UUID>, for profileID: UUID, defaults: UserDefaults = .standard) {
        let key = ProfileScope.key(scheduledIDsKey, for: profileID)
        if ids.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(ids.map(\.uuidString).sorted(), forKey: key)
        }
    }

    #if !os(iOS)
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
    #endif
}

// MARK: - Alarm action execution

/// Shared dose-log and skip handlers invoked by AlarmKit `LiveActivityIntent`s
/// and directly by unit tests.
@MainActor
enum MedAlarmActionHandler {
    /// Logs one dose of the med matching `medSyncID` for `slotMinutes` if that slot
    /// is still open today. Idempotent against double taps.
    @discardableResult
    static func logMed(
        syncID medSyncID: UUID,
        slotMinutes: Int,
        in context: ModelContext,
        now: Date = .now,
    ) -> Bool {
        let items = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        guard let item = items.first(where: { $0.syncID == medSyncID }) else { return false }

        RoutineOccurrenceService.reconcile(in: context, now: now)
        let occurrenceSlotMinutes: Int? = item.hasDailyWindow ? nil : slotMinutes
        let slotKey = RoutineOccurrenceService.slotKey(
            substance: item.substance,
            substanceUID: item.substanceUID,
            route: item.route,
            slotMinutes: occurrenceSlotMinutes,
        )
        guard !RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: now).contains(slotKey) else {
            return false
        }

        let entries = DoseEntry.medicationEntries(item, at: now, slotMinutes: occurrenceSlotMinutes)
        guard !entries.isEmpty else { return false }
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        let batch: [(entry: DoseEntry, substance: Substance?)] = entries.map { entry in
            let matched = SubstanceLibrary.lookup(entry.substance).flatMap {
                $0.name.lowercased() == entry.substance.lowercased() ? $0 : nil
            }
            return (entry, matched)
        }
        DoseLogService.shared.logBatch(batch, colors: colors, in: context, fromThisScreen: false)
        DoseNotificationManager.syncMedReminders(in: context)
        return true
    }

    /// Marks the alarm's slot skipped for today and reconciles pending reminders and alarms.
    static func skipMedToday(target: String, container: ModelContainer) {
        DoseNotificationManager.skipMedsToday(target: target, container: container)
    }
}
