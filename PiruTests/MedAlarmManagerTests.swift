import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("MedAlarmManager")
struct MedAlarmManagerTests {
    private static var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    private static let boundary = 4
    private static let profileID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    /// A suite beside a folder whose registry lists ``profileID`` as one of the user's own
    /// profiles, so what is tracked for it stays in the suite.
    private func ownProfileDefaults(_ suite: String) throws -> (defaults: UserDefaults, folder: URL) {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("med-alarm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let owner = PiruProfile.defaultOwner(name: "Me", id: UUID())
        let profile = PiruProfile(
            id: Self.profileID, name: "Alice", avatar: owner.avatar, color: owner.color,
            storeFileName: PiruProfile.storeFileName(for: Self.profileID), createdAt: .now,
        )
        try ProfileRegistry.save([owner, profile], to: folder)
        let defaults = try #require(UserDefaults(suiteName: suite))
        DeviceOnlyDefaults.pair(defaults, in: folder)
        return (defaults, folder)
    }

    private static func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test
    func `Daily alarm med plans a repeating 7-day alarm and switches to fixed one-shots when satisfied early`() throws {
        let med = DailyDoseItem(
            substance: "Sertraline",
            amount: 50,
            unit: "mg",
            route: .oral,
            productName: "Sertraline",
            reminderTimesMinutes: [8 * 60],
            remind: true,
            useAlarm: true,
        )
        let now = Self.at(12, 3, 7, 30)

        let openPlan = MedAlarmManager.planAlarms(
            items: [med],
            satisfiedSlots: [],
            profileID: Self.profileID,
            now: now,
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(openPlan.alarms.count == 1)
        let repeating = try #require(openPlan.alarms.first)
        #expect(repeating.trigger == .weekly(hour: 8, minute: 0, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        #expect(repeating.title.contains("Sertraline"))
        #expect(repeating.title.contains("50 mg"))
        #expect(openPlan.resyncAfter == nil)

        let slotKey = RoutineOccurrenceService.slotKey(
            substance: med.substance, substanceUID: med.substanceUID, route: med.route, slotMinutes: 8 * 60,
        )
        let takenPlan = MedAlarmManager.planAlarms(
            items: [med],
            satisfiedSlots: [slotKey],
            profileID: Self.profileID,
            now: now,
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(takenPlan.alarms.count == DoseNotificationManager.skippedDayPrimaries)
        #expect(takenPlan.alarms.first?.trigger == .fixed(Self.at(12, 4, 8, 0)))
        #expect(takenPlan.resyncAfter == Self.at(12, 3, 8, 0))
    }

    @Test
    func `Specific-days med plans weekly recurrence on selected weekdays and falls back to one-shots when skipped today`() {
        let med = DailyDoseItem(
            substance: "Methotrexate",
            amount: 15,
            unit: "mg",
            route: .oral,
            frequency: .specificDays,
            frequencyDays: [2, 4, 6],
            productName: "Methotrexate",
            reminderTimesMinutes: [9 * 60],
            remind: true,
            useAlarm: true,
        )
        // 2026-12-07 is a Monday (weekday 2).
        let mondayMorning = Self.at(12, 7, 7, 0)

        let openPlan = MedAlarmManager.planAlarms(
            items: [med],
            satisfiedSlots: [],
            profileID: Self.profileID,
            now: mondayMorning,
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(openPlan.alarms.count == 1)
        #expect(openPlan.alarms.first?.trigger == .weekly(hour: 9, minute: 0, weekdays: [2, 4, 6]))

        let slotKey = RoutineOccurrenceService.slotKey(
            substance: med.substance, substanceUID: med.substanceUID, route: med.route, slotMinutes: 9 * 60,
        )
        let skippedPlan = MedAlarmManager.planAlarms(
            items: [med],
            satisfiedSlots: [slotKey],
            profileID: Self.profileID,
            now: mondayMorning,
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(skippedPlan.alarms.map(\.trigger) == [
            .fixed(Self.at(12, 9, 9, 0)),
            .fixed(Self.at(12, 11, 9, 0)),
        ])
        #expect(skippedPlan.resyncAfter == Self.at(12, 7, 9, 0))
    }

    @Test
    func `Interval cadences schedule fixed due-day alarms`() {
        let med = DailyDoseItem(
            substance: "Estradiol",
            amount: 4,
            unit: "mg",
            route: .intramuscular,
            frequency: .everyNDays,
            frequencyIntervalDays: 5,
            startDate: Self.at(12, 1, 0, 0),
            productName: "Estradiol",
            reminderTimesMinutes: [10 * 60],
            remind: true,
            useAlarm: true,
        )
        let plan = MedAlarmManager.planAlarms(
            items: [med],
            satisfiedSlots: [],
            profileID: Self.profileID,
            now: Self.at(12, 2, 12, 0),
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(plan.alarms.map(\.trigger) == [
            .fixed(Self.at(12, 6, 10, 0)),
            .fixed(Self.at(12, 11, 10, 0)),
        ])
    }

    @Test
    func `Opt-out, quiet, as-needed, disabled remind, and paused reminders produce no alarms`() {
        let off = DailyDoseItem(substance: "Med A", amount: 10, productName: "Med A", reminderTimesMinutes: [480], remind: true, useAlarm: false)
        let quiet = DailyDoseItem(substance: "Med B", amount: 10, productName: "Med B", reminderTimesMinutes: [480], remind: true, useAlarm: true, isQuiet: true)
        let prn = DailyDoseItem(substance: "Med C", amount: 10, productName: "Med C", reminderTimesMinutes: [480], remind: true, useAlarm: true, isAsNeeded: true)
        let noRemind = DailyDoseItem(substance: "Med D", amount: 10, productName: "Med D", reminderTimesMinutes: [480], remind: false, useAlarm: true)
        let active = DailyDoseItem(substance: "Med E", amount: 10, productName: "Med E", reminderTimesMinutes: [480], remind: true, useAlarm: true)

        let plan = MedAlarmManager.planAlarms(
            items: [off, quiet, prn, noRemind],
            satisfiedSlots: [],
            profileID: Self.profileID,
            now: Self.at(12, 3, 7, 0),
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(plan.alarms.isEmpty)

        let paused = MedAlarmManager.planAlarms(
            items: [active],
            satisfiedSlots: [],
            remindersAllowed: false,
            profileID: Self.profileID,
            now: Self.at(12, 3, 7, 0),
            calendar: Self.paris,
            boundaryHour: Self.boundary,
        )
        #expect(paused.alarms.isEmpty)
    }

    @Test
    func `Privacy settings hide substance names and details on alarm titles`() {
        let med = DailyDoseItem(
            substance: "Sertraline", amount: 50, unit: "mg", route: .oral,
            productName: "Sertraline", reminderTimesMinutes: [480], remind: true, useAlarm: true,
        )
        let now = Self.at(12, 3, 7, 0)

        let hiddenNames = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], hidesNames: true, hidesDetails: false,
            profileID: Self.profileID, now: now, calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(hiddenNames.alarms.first?.title == DoseNotificationManager.unnamedTitle)
        #expect(hiddenNames.alarms.first?.title.contains("Sertraline") == false)

        let hiddenDetails = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], hidesNames: false, hidesDetails: true,
            profileID: Self.profileID, now: now, calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(hiddenDetails.alarms.first?.title == NotificationDisclosure.hiddenTitle)
    }

    @Test
    func `Alarm IDs are deterministic per profile, med, slot, and discriminator`() {
        let medA = UUID()
        let medB = UUID()
        let otherProfile = UUID()

        let id1 = MedAlarmManager.alarmID(profileID: Self.profileID, medSyncID: medA, slotMinutes: 480, discriminator: "repeat")
        let id2 = MedAlarmManager.alarmID(profileID: Self.profileID, medSyncID: medA, slotMinutes: 480, discriminator: "repeat")
        let diffSlot = MedAlarmManager.alarmID(profileID: Self.profileID, medSyncID: medA, slotMinutes: 780, discriminator: "repeat")
        let diffMed = MedAlarmManager.alarmID(profileID: Self.profileID, medSyncID: medB, slotMinutes: 480, discriminator: "repeat")
        let diffProfile = MedAlarmManager.alarmID(profileID: otherProfile, medSyncID: medA, slotMinutes: 480, discriminator: "repeat")

        #expect(id1 == id2)
        #expect(id1 != diffSlot)
        #expect(id1 != diffMed)
        #expect(id1 != diffProfile)
    }

    @Test
    func `A med that rings an alarm still gets its reminder, soundless, with Ask Again on or off`() throws {
        let alarmMed = DailyDoseItem(
            substance: "Alarm Med", amount: 25, unit: "mg", route: .oral,
            productName: "Alarm Med", reminderTimesMinutes: [8 * 60], remind: true, useAlarm: true,
        )
        let regularMed = DailyDoseItem(
            substance: "Regular Med", amount: 10, unit: "mg", route: .oral,
            productName: "Regular Med", reminderTimesMinutes: [8 * 60], remind: true, useAlarm: false,
        )
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 7, minute: 0)))

        let withAlarms = DoseNotificationManager.planMedRequests(
            items: [alarmMed, regularMed],
            satisfiedSlots: [],
            askAgainDefault: [10],
            alarmDeliveryActive: true,
            now: now,
        )
        #expect(withAlarms.primaries.count == 2)
        #expect(withAlarms.primaries.first { $0.notice.title == "Alarm Med" }?.underAlarm == true)
        #expect(withAlarms.primaries.first { $0.notice.title == "Regular Med" }?.underAlarm == false)
        #expect(withAlarms.followUps.contains { $0.title == "Alarm Med" })

        // The alarm offers Snooze and Stop only: with no re-ask, the reminder
        // is the one place Log and Skip Today are.
        alarmMed.askAgainOverrideMinutes = []
        for followUpsAllowed in [true, false] {
            let noReask = DoseNotificationManager.planMedRequests(
                items: [alarmMed],
                satisfiedSlots: [],
                askAgainDefault: [],
                followUpsAllowed: followUpsAllowed,
                alarmDeliveryActive: true,
                now: now,
            )
            #expect(noReask.followUps.isEmpty)
            #expect(noReask.primaries.count == 1)
            #expect(noReask.primaries.first?.underAlarm == true)
        }

        let fallback = DoseNotificationManager.planMedRequests(
            items: [alarmMed, regularMed],
            satisfiedSlots: [],
            askAgainDefault: [10],
            alarmDeliveryActive: false,
            now: now,
        )
        #expect(fallback.primaries.count == 2)
        #expect(fallback.primaries.allSatisfy { !$0.underAlarm })
    }

    @Test
    func `A window or interval med that rings an alarm still gets its reminders, soundless`() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 7, minute: 0)))
        let windowMed = DailyDoseItem(
            substance: "Window Med", amount: 40, unit: "mg", route: .oral,
            productName: "Window Med", remind: true, useAlarm: true,
            windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, preCutoffReminderMinutes: 30,
        )
        let intervalMed = DailyDoseItem(
            substance: "Interval Med", amount: 500, unit: "mg", route: .oral,
            startDate: now.addingTimeInterval(-2 * 86400),
            productName: "Interval Med", reminderTimesMinutes: [8 * 60], remind: true, useAlarm: true,
            intervalHours: 8,
        )
        for med in [windowMed, intervalMed] {
            let withAlarms = DoseNotificationManager.planMedRequests(
                items: [med], satisfiedSlots: [], askAgainDefault: [], alarmDeliveryActive: true, now: now,
            )
            let fallback = DoseNotificationManager.planMedRequests(
                items: [med], satisfiedSlots: [], askAgainDefault: [], alarmDeliveryActive: false, now: now,
            )
            #expect(!withAlarms.primaries.isEmpty)
            #expect(withAlarms.primaries.allSatisfy { $0.underAlarm })
            #expect(withAlarms.primaries.map(\.identifier) == fallback.primaries.map(\.identifier))
            #expect(fallback.primaries.allSatisfy { !$0.underAlarm })
        }
    }

    @Test
    func `Tracked alarm IDs round-trip in isolated UserDefaults`() throws {
        let suite = "piru.tests.medAlarm.\(UUID().uuidString)"
        let (defaults, folder) = try ownProfileDefaults(suite)
        defer {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        let ids: Set<UUID> = [UUID(), UUID()]
        MedAlarmManager.saveTrackedIDs(ids, for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedIDs(for: Self.profileID, defaults: defaults) == ids)

        MedAlarmManager.saveTrackedIDs([], for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedIDs(for: Self.profileID, defaults: defaults).isEmpty)
    }

    @Test
    func `Tracked alarm slots round-trip in isolated UserDefaults`() throws {
        let suite = "piru.tests.medAlarm.\(UUID().uuidString)"
        let (defaults, folder) = try ownProfileDefaults(suite)
        defer {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        let slots = [
            UUID(): MedAlarmManager.TrackedSlot(medSyncID: UUID(), occurrenceSlot: 480, titlePrivacy: []),
            UUID(): MedAlarmManager.TrackedSlot(medSyncID: UUID(), occurrenceSlot: nil, titlePrivacy: [.hidesNames, .hidesDetails]),
        ]
        MedAlarmManager.saveTrackedSlots(slots, for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedSlots(for: Self.profileID, defaults: defaults) == slots)

        MedAlarmManager.saveTrackedSlots([:], for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedSlots(for: Self.profileID, defaults: defaults).isEmpty)
    }

    @Test
    func `A resync leaves a snoozed alarm alone until its slot is logged, skipped, or its med stops ringing`() {
        let med = UUID()
        let snoozed = UUID()
        let identity = MedAlarmManager.MedIdentity(substance: "Caffeine", substanceUID: nil, route: .oral)
        let slots = [snoozed: MedAlarmManager.TrackedSlot(medSyncID: med, occurrenceSlot: 480, titlePrivacy: [])]
        var plan = MedAlarmManager.AlarmPlan(alarmMeds: [med: identity])
        #expect(MedAlarmManager.heldAlarms(active: [snoozed], slots: slots, plan: plan) == [snoozed])

        // An alarm that is only scheduled is re-registered like any other.
        #expect(MedAlarmManager.heldAlarms(active: [], slots: slots, plan: plan).isEmpty)
        // One with no recorded slot cannot be judged, so it is replaced.
        #expect(MedAlarmManager.heldAlarms(active: [UUID()], slots: slots, plan: plan).isEmpty)

        // Another time of the same med done today leaves this one owed.
        plan.satisfiedSlots = [identity.slotKey(slotMinutes: 1200)]
        #expect(MedAlarmManager.heldAlarms(active: [snoozed], slots: slots, plan: plan) == [snoozed])
        plan.satisfiedSlots = [identity.slotKey(slotMinutes: 480)]
        #expect(MedAlarmManager.heldAlarms(active: [snoozed], slots: slots, plan: plan).isEmpty)

        plan = MedAlarmManager.AlarmPlan(alarmMeds: [:])
        #expect(MedAlarmManager.heldAlarms(active: [snoozed], slots: slots, plan: plan).isEmpty)
    }

    @Test
    func `A snoozed alarm titled before names were hidden is replaced on the next resync`() {
        let med = UUID()
        let snoozed = UUID()
        let identity = MedAlarmManager.MedIdentity(substance: "Caffeine", substanceUID: nil, route: .oral)
        let slots = [snoozed: MedAlarmManager.TrackedSlot(medSyncID: med, occurrenceSlot: 480, titlePrivacy: [])]
        let plan = MedAlarmManager.AlarmPlan(alarmMeds: [med: identity], titlePrivacy: [.hidesNames])
        #expect(MedAlarmManager.heldAlarms(active: [snoozed], slots: slots, plan: plan).isEmpty)

        let item = DailyDoseItem(substance: "Caffeine", amount: 100, reminderTimesMinutes: [480], useAlarm: true)
        let hidden = MedAlarmManager.planAlarms(items: [item], satisfiedSlots: [], hidesNames: true, hidesDetails: true)
        #expect(hidden.titlePrivacy == [.hidesNames, .hidesDetails])
        #expect(MedAlarmManager.planAlarms(items: [item], satisfiedSlots: []).titlePrivacy == [])
    }

    @Test
    func `What is kept about a tracked alarm names no substance`() throws {
        let suite = "piru.tests.medAlarm.\(UUID().uuidString)"
        let (defaults, folder) = try ownProfileDefaults(suite)
        defer {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        let item = DailyDoseItem(substance: "Caffeine", amount: 100, reminderTimesMinutes: [480], useAlarm: true)
        let plan = MedAlarmManager.planAlarms(items: [item], satisfiedSlots: [], profileID: Self.profileID)
        let alarm = try #require(plan.alarms.first)
        let slot = MedAlarmManager.TrackedSlot(
            medSyncID: alarm.medSyncID, occurrenceSlot: alarm.occurrenceSlot, titlePrivacy: plan.titlePrivacy,
        )
        MedAlarmManager.saveTrackedSlots([alarm.id: slot], for: Self.profileID, defaults: defaults)

        let stored = try #require(defaults.persistentDomain(forName: suite))
        #expect(!"\(stored)".localizedCaseInsensitiveContains("caffeine"))
        #expect(MedAlarmManager.trackedSlots(for: Self.profileID, defaults: defaults) == [alarm.id: slot])
    }

    @Test
    func `A plan whose profile was removed while it scheduled cancels its alarms and records nothing`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("med-alarm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let owner = PiruProfile.defaultOwner(name: "Me", id: UUID())
        let alice = PiruProfile.new(name: "Alice", avatar: owner.avatar, color: owner.color)
        try ProfileRegistry.save([owner, alice], to: folder)
        #expect(MedAlarmManager.planOutcome(profileID: alice.id, generation: 3, currentGeneration: 3, directory: folder) == .record)
        #expect(
            MedAlarmManager.planOutcome(profileID: alice.id, generation: 3, currentGeneration: 4, directory: folder)
                == .cancel(forgetTracked: true),
        )

        try ProfileRegistry.save([owner], to: folder)
        #expect(
            MedAlarmManager.planOutcome(profileID: alice.id, generation: 3, currentGeneration: 3, directory: folder)
                == .cancel(forgetTracked: false),
        )
    }

    @Test
    func `Showing the decoy journal sets waiting alarms again under the hidden title and cancels ringing ones`() {
        let waiting = UUID()
        let snoozed = UUID()
        let hidden = UUID()
        let untracked = UUID()
        let med = UUID()
        let slots = [
            waiting: MedAlarmManager.TrackedSlot(medSyncID: med, occurrenceSlot: 480, titlePrivacy: []),
            snoozed: MedAlarmManager.TrackedSlot(medSyncID: med, occurrenceSlot: 720, titlePrivacy: .hidesNames),
            hidden: MedAlarmManager.TrackedSlot(medSyncID: med, occurrenceSlot: 1200, titlePrivacy: .hidesDetails),
        ]
        let pass = MedAlarmManager.hiddenTitlePass(
            tracked: [waiting, snoozed, hidden, untracked], slots: slots, scheduled: [waiting, hidden],
        )
        #expect(pass.reset == [waiting])
        // No record of what its title says, and the system no longer holds it as waiting.
        #expect(pass.cancel == [snoozed, untracked])
    }
}
