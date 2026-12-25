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
    func `Notification planner omits duplicate primary notifications when alarm delivery is active and falls back otherwise`() throws {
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
        #expect(withAlarms.primaries.count == 1)
        #expect(withAlarms.primaries.first?.notice.title == "Regular Med")
        // Follow-ups stay armed for both meds in case the user silences the alarm without logging.
        #expect(withAlarms.followUps.contains { $0.title == "Alarm Med" })

        let fallback = DoseNotificationManager.planMedRequests(
            items: [alarmMed, regularMed],
            satisfiedSlots: [],
            askAgainDefault: [10],
            alarmDeliveryActive: false,
            now: now,
        )
        #expect(fallback.primaries.count == 2)
    }

    @Test
    func `Alarm Log action logs once idempotently for an open slot`() throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = container.mainContext
        let med = DailyDoseItem(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            productName: "Caffeine",
            reminderTimesMinutes: [480],
            remind: true,
            useAlarm: true,
        )
        context.insert(med)
        try context.save()

        let logged = MedAlarmActionHandler.logMed(syncID: med.syncID, slotMinutes: 480, in: context, now: .now)
        #expect(logged)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.medSlotMinutes == 480)
        #expect(entries.first?.substance == "Caffeine")

        // Second tap on the same alarm does not double-log.
        let duplicate = MedAlarmActionHandler.logMed(syncID: med.syncID, slotMinutes: 480, in: context, now: .now)
        #expect(!duplicate)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }

    @Test
    func `Tracked alarm IDs round-trip in isolated UserDefaults`() throws {
        let suite = "piru.tests.medAlarm.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let ids: Set<UUID> = [UUID(), UUID()]
        MedAlarmManager.saveTrackedIDs(ids, for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedIDs(for: Self.profileID, defaults: defaults) == ids)

        MedAlarmManager.saveTrackedIDs([], for: Self.profileID, defaults: defaults)
        #expect(MedAlarmManager.trackedIDs(for: Self.profileID, defaults: defaults).isEmpty)
    }
}
