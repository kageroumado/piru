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

/// Platform-independent AlarmKit planning and deterministic alarm identity for
/// opt-in medication alarms (`DailyDoseItem.useAlarm`).
///
/// The `AlarmKit` driver lives in `MedAlarmManager+iOS.swift` (excluded on
/// macOS and Android); non-iOS platforms use the no-op stubs at the bottom of this file.
@MainActor
enum MedAlarmManager {
    /// Conservative ceiling under iOS's per-app AlarmKit limit.
    nonisolated static let maxScheduledAlarms = 24

    /// How long Snooze holds a ringing alarm before it rings again.
    nonisolated static let snoozeSeconds: TimeInterval = 10 * 60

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
        /// The slot minutes of the occurrence this alarm rings for; `nil` for a
        /// daily window, whose one occurrence has no clock time.
        let occurrenceSlot: Int?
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
        /// The meds that ring alarms at all, with what names their occurrences.
        var alarmMeds: [UUID: MedIdentity] = [:]
        /// Today's slots already logged or skipped.
        var satisfiedSlots: Set<String> = []
        /// How much the alarm titles show (``TitlePrivacy``).
        var titlePrivacy: TitlePrivacy = []
    }

    /// The part of a med that names its occurrence slots.
    nonisolated struct MedIdentity: Equatable, Sendable {
        let substance: String
        let substanceUID: String?
        let route: RouteOfAdministration

        func slotKey(slotMinutes: Int?) -> String {
            RoutineOccurrenceService.slotKey(
                substance: substance, substanceUID: substanceUID, route: route, slotMinutes: slotMinutes,
            )
        }
    }

    /// What a set of alarm titles leaves out.
    nonisolated struct TitlePrivacy: OptionSet, Sendable {
        let rawValue: Int
        static let hidesNames = TitlePrivacy(rawValue: 1 << 0)
        static let hidesDetails = TitlePrivacy(rawValue: 1 << 1)
    }

    /// What is kept on the device about one tracked alarm. It names no
    /// substance: UserDefaults is outside the journal's seal, so the slot is
    /// kept as its med's identifier and clock minutes.
    nonisolated struct TrackedSlot: Equatable, Sendable {
        let medSyncID: UUID
        let occurrenceSlot: Int?
        /// The privacy its title was written under.
        let titlePrivacy: TitlePrivacy
    }

    /// The alarms a resync leaves as they are. One that is ringing or snoozed
    /// keeps its countdown while its slot is still open and its med still rings
    /// alarms; re-registering it would drop the snooze and silence the ring.
    /// One whose title was written under other privacy settings is replaced
    /// instead, so a name hidden since then leaves the Lock Screen at once.
    nonisolated static func heldAlarms(
        active: Set<UUID>,
        slots: [UUID: TrackedSlot],
        plan: AlarmPlan,
    ) -> Set<UUID> {
        active.filter { id in
            guard let slot = slots[id], slot.titlePrivacy == plan.titlePrivacy,
                  let med = plan.alarmMeds[slot.medSyncID]
            else { return false }
            return !plan.satisfiedSlots.contains(med.slotKey(slotMinutes: slot.occurrenceSlot))
        }
    }

    /// What showing the decoy journal does with the tracked alarms of one
    /// journal behind it. An alarm already under the hidden title stays; one
    /// waiting for its time is set again under it; one that is ringing or
    /// snoozed, or that the system no longer holds, is cancelled.
    nonisolated static func hiddenTitlePass(
        tracked: Set<UUID>,
        slots: [UUID: TrackedSlot],
        scheduled: Set<UUID>,
    ) -> (reset: Set<UUID>, cancel: Set<UUID>) {
        let named = tracked.filter { slots[$0]?.titlePrivacy.contains(.hidesDetails) != true }
        return (reset: named.intersection(scheduled), cancel: named.subtracting(scheduled))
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
        let alarmMeds = Dictionary(
            eligible.map {
                ($0.syncID, MedIdentity(substance: $0.substance, substanceUID: $0.substanceUID, route: $0.route))
            },
            uniquingKeysWith: { first, _ in first },
        )
        var titlePrivacy: TitlePrivacy = []
        if hidesNames { titlePrivacy.insert(.hidesNames) }
        if hidesDetails { titlePrivacy.insert(.hidesDetails) }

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
                        occurrenceSlot: occSlot,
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
                        occurrenceSlot: triggerSlot.occurrenceSlot,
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
                            occurrenceSlot: triggerSlot.occurrenceSlot,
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
                        occurrenceSlot: triggerSlot.occurrenceSlot,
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
        return AlarmPlan(
            alarms: capped,
            resyncAfter: resyncAfter,
            alarmMeds: alarmMeds,
            satisfiedSlots: satisfiedSlots,
            titlePrivacy: titlePrivacy,
        )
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

    /// What a plan's run does with the alarms it scheduled, once its awaits return.
    enum PlanOutcome: Equatable {
        /// Keep them, and track them under the profile.
        case record
        /// Cancel them. With `forgetTracked`, also forget what the profile tracked: a
        /// reset moved the generation. A profile removed meanwhile has nothing recorded
        /// under its id, which nothing would ever clear.
        case cancel(forgetTracked: Bool)
    }

    static func planOutcome(
        profileID: UUID, generation: Int, currentGeneration: Int, directory: URL = ProfileRegistry.containerURL,
    ) -> PlanOutcome {
        if currentGeneration != generation { return .cancel(forgetTracked: true) }
        if ProfileRegistry.profile(id: profileID, in: directory) == nil { return .cancel(forgetTracked: false) }
        return .record
    }

    static func trackedIDs(for profileID: UUID, defaults: UserDefaults = .standard) -> Set<UUID> {
        Set(defaults[.medAlarmScheduledIDs.forProfile(profileID)].compactMap(UUID.init(uuidString:)))
    }

    static func saveTrackedIDs(_ ids: Set<UUID>, for profileID: UUID, defaults: UserDefaults = .standard) {
        let key: DefaultsKey<[String]> = .medAlarmScheduledIDs.forProfile(profileID)
        if ids.isEmpty {
            defaults.remove(key)
        } else {
            defaults[key] = ids.map(\.uuidString).sorted()
        }
    }

    static func trackedSlots(for profileID: UUID, defaults: UserDefaults = .standard) -> [UUID: TrackedSlot] {
        defaults[.medAlarmScheduledSlots.forProfile(profileID)].slots
    }

    static func saveTrackedSlots(_ slots: [UUID: TrackedSlot], for profileID: UUID, defaults: UserDefaults = .standard) {
        defaults[.medAlarmScheduledSlots.forProfile(profileID)] = TrackedSlots(slots: slots)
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

        static func hideTitles(ofProfiles _: Set<UUID>) async {}

        static func cancelAll(keeping _: Set<UUID> = []) async {}
    #endif
}

/// The alarms a profile tracks, stored as a property list: alarm id → `med` (the med's sync id),
/// `privacy` (its title privacy) and `slot` (its occurrence slot, when it has one). TestFlight
/// builds wrote this form, so it stays. An empty set removes the key.
nonisolated struct TrackedSlots: DefaultsValue {
    var slots: [UUID: MedAlarmManager.TrackedSlot] = [:]

    static func read(from defaults: UserDefaults, name: String) -> Self? {
        Self(propertyList: defaults.dictionary(forKey: name))
    }

    func write(to defaults: UserDefaults, name: String) {
        guard let raw = propertyList else {
            defaults.removeObject(forKey: name)
            return
        }
        defaults.set(raw, forKey: name)
    }

    /// `nil` for an empty set, which removes the key.
    var propertyList: Any? {
        guard !slots.isEmpty else { return nil }
        var raw: [String: [String: Any]] = [:]
        for (id, slot) in slots {
            var fields: [String: Any] = ["med": slot.medSyncID.uuidString, "privacy": slot.titlePrivacy.rawValue]
            fields["slot"] = slot.occurrenceSlot
            raw[id.uuidString] = fields
        }
        return raw
    }
}

// An extension, so the struct keeps its memberwise initializer.
nonisolated extension TrackedSlots {
    init?(propertyList: Any?) {
        guard let raw = propertyList as? [String: [String: Any]] else { return nil }
        var slots: [UUID: MedAlarmManager.TrackedSlot] = [:]
        for (id, fields) in raw {
            guard let alarm = UUID(uuidString: id),
                  let med = (fields["med"] as? String).flatMap(UUID.init(uuidString:)),
                  let privacy = fields["privacy"] as? Int
            else { continue }
            slots[alarm] = MedAlarmManager.TrackedSlot(
                medSyncID: med,
                occurrenceSlot: fields["slot"] as? Int,
                titlePrivacy: MedAlarmManager.TitlePrivacy(rawValue: privacy),
            )
        }
        self.init(slots: slots)
    }
}
