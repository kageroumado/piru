import Foundation
import SwiftData
import Testing
@testable import Piru

/// Every-N-hours and shifting interval schedules where taking a dose late shifts
/// the next due time and reminder forward from the logged timestamp.
@MainActor
@Suite("ShiftingIntervalSchedule", .serialized)
struct ShiftingIntervalScheduleTests {
    private static var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    private static let boundary = 4
    private static let profileID = UUID(uuidString: "33333333-4444-5555-6666-777777777777")!

    private static func at(
        _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026,
        calendar: Calendar = paris,
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    // MARK: - 8-hour interval taken 2 hours late

    @Test
    func `8h shifting interval taken 2h late shifts next due, DueNowSlot, MyMeds, notification, and alarm by +2h`() throws {
        let calendar = Calendar.current
        let med = DailyDoseItem(
            substance: "Amoxicillin",
            amount: 500,
            unit: "mg",
            route: .oral,
            startDate: Self.at(12, 3, 0, 0, calendar: calendar),
            productName: "Amoxicillin",
            reminderTimesMinutes: [8 * 60],
            remind: true,
            useAlarm: true,
            intervalHours: 8,
            shiftsFromLastDose: true,
        )

        // Scheduled for 08:00, taken 2 hours late at 10:00.
        let takenLate = Self.at(12, 3, 10, 0, calendar: calendar)
        let expectedNextDue = Self.at(12, 3, 18, 0, calendar: calendar)
        let entry = DoseEntry(medication: med, timestamp: takenLate)

        let nextDue = MedSchedule.nextIntervalDueDate(
            intervalHours: 8,
            frequency: .daily,
            intervalDays: DoseFrequency.defaultIntervalDays,
            shiftsFromLastDose: true,
            startDate: med.startDate,
            reminderTimesMinutes: med.reminderTimesMinutes,
            lastDose: MedSchedule.LastDoseAnchor(timestamp: takenLate),
            now: Self.at(12, 3, 10, 5, calendar: calendar),
            calendar: calendar,
            boundaryHour: Self.boundary,
        )
        #expect(nextDue == expectedNextDue)

        // At 16:00 (when the non-shifting schedule would be due), it is NOT due yet.
        let atSixteen = Self.at(12, 3, 16, 0, calendar: calendar)
        #expect(DueNowSlot.derive(items: [med], todayEntries: [entry], now: atSixteen, calendar: calendar, boundaryHour: Self.boundary).isEmpty)

        // At 18:00 (shifted +2h), it IS due now.
        let atEighteen = Self.at(12, 3, 18, 0, calendar: calendar)
        let dueAt18 = DueNowSlot.derive(items: [med], todayEntries: [entry], now: atEighteen, calendar: calendar, boundaryHour: Self.boundary)
        #expect(dueAt18.count == 1)
        #expect(dueAt18.first?.dueDate == expectedNextDue)

        // MyMedsModel exposes the taken 10:00 dose plus the shifted pending 18:00 slot.
        let slots = MyMedsModel.slots(
            items: [med], occurrences: [], entries: [entry],
            boundaryHour: Self.boundary, now: Self.at(12, 3, 10, 5, calendar: calendar),
        )
        #expect(slots.count == 2)
        #expect(slots.first(where: { $0.state == .taken })?.time == 10 * 60)
        let pending = try #require(slots.first(where: { $0.state == .pending }))
        #expect(pending.dueDate == expectedNextDue)
        #expect(!pending.isDue(at: atSixteen, calendar: calendar, boundaryHour: Self.boundary))
        #expect(pending.isDue(at: atEighteen, calendar: calendar, boundaryHour: Self.boundary))

        // Notification planner and AlarmKit planner reschedule at 18:00 (loggedTimestamp + 8h).
        let anchors = DoseNotificationManager.lastDoseAnchors(for: [med], entries: [entry], now: Self.at(12, 3, 10, 5, calendar: calendar))
        let notifPlan = DoseNotificationManager.planMedRequests(
            items: [med], satisfiedSlots: [], askAgainDefault: [10],
            lastDoses: anchors, alarmDeliveryActive: false,
            now: Self.at(12, 3, 10, 5, calendar: calendar),
        )
        #expect(notifPlan.primaries.first?.fireDate == expectedNextDue)

        let alarmPlan = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], lastDoses: anchors, profileID: Self.profileID,
            now: Self.at(12, 3, 10, 5, calendar: calendar), calendar: calendar, boundaryHour: Self.boundary,
        )
        #expect(alarmPlan.alarms.first?.trigger == .fixed(expectedNextDue))
    }

    @Test
    func `Non-shifting 8h interval keeps fixed slots even when a dose is taken late`() {
        let calendar = Self.paris
        let med = DailyDoseItem(
            substance: "Amoxicillin",
            amount: 500,
            startDate: Self.at(12, 3, 0, 0),
            productName: "Amoxicillin",
            reminderTimesMinutes: [8 * 60],
            intervalHours: 8,
            shiftsFromLastDose: false,
        )
        let fixedSlots = MedSchedule.hourlySlotMinutes(intervalHours: 8, anchorMinutes: 8 * 60, boundaryHour: 4)
        #expect(fixedSlots == [8 * 60, 16 * 60, 0])

        // Taken at 10:00 (2h late) -> fixed next slot is still 16:00, not 18:00.
        let takenLate = DoseEntry(medication: med, timestamp: Self.at(12, 3, 10, 0), slotMinutes: 8 * 60)
        let dueAt16 = DueNowSlot.derive(
            items: [med], todayEntries: [takenLate], now: Self.at(12, 3, 16, 0),
            calendar: calendar, boundaryHour: Self.boundary,
        )
        #expect(dueAt16.map(\.slotMinutes) == [16 * 60])
    }

    // MARK: - Every-3-days taken 1 day late

    @Test
    func `Every-3-days shifting schedule taken 1 day late shifts next due, adherence, notifications, and alarms by +1 day`() {
        let calendar = Calendar.current
        let dec1 = Self.at(12, 1, 0, 0, calendar: calendar)
        let med = DailyDoseItem(
            substance: "Estradiol",
            amount: 4,
            unit: "mg",
            route: .intramuscular,
            frequency: .everyNDays,
            frequencyIntervalDays: 3,
            startDate: dec1,
            productName: "Estradiol",
            reminderTimesMinutes: [9 * 60],
            remind: true,
            useAlarm: true,
            shiftsFromLastDose: true,
        )

        // Dose 1 on time (Dec 1), missed Dec 4, Dose 2 taken 1 day late on Dec 5.
        let dose1 = DoseEntry(medication: med, timestamp: Self.at(12, 1, 9, 0, calendar: calendar))
        let dose2Late = DoseEntry(medication: med, timestamp: Self.at(12, 5, 9, 30, calendar: calendar))
        let history = [dose1, dose2Late]

        // Next due shifts from Dec 7 -> Dec 8 at 09:00.
        let expectedNextDue = Self.at(12, 8, 9, 0, calendar: calendar)
        let nextDue = MedSchedule.nextIntervalDueDate(
            intervalHours: nil,
            frequency: .everyNDays,
            intervalDays: 3,
            shiftsFromLastDose: true,
            startDate: dec1,
            reminderTimesMinutes: [9 * 60],
            lastDose: MedSchedule.LastDoseAnchor(timestamp: dose2Late.timestamp),
            now: Self.at(12, 5, 10, 0, calendar: calendar),
            calendar: calendar,
            boundaryHour: Self.boundary,
        )
        #expect(nextDue == expectedNextDue)

        // Due-day evaluation across the cycle:
        // Dec 4 (missed), Dec 5 (overdue & logged late), Dec 6 & Dec 7 NOT due, Dec 8 DUE!
        #expect(AdherenceCalculator.isDue(med, on: Self.at(12, 4, 12, 0, calendar: calendar), entries: history, includeOverdue: true, calendar: calendar, boundaryHour: Self.boundary))
        #expect(AdherenceCalculator.isDue(med, on: Self.at(12, 5, 12, 0, calendar: calendar), entries: history, includeOverdue: true, calendar: calendar, boundaryHour: Self.boundary))
        #expect(!AdherenceCalculator.isDue(med, on: Self.at(12, 6, 12, 0, calendar: calendar), entries: history, includeOverdue: true, calendar: calendar, boundaryHour: Self.boundary))
        #expect(!AdherenceCalculator.isDue(med, on: Self.at(12, 7, 12, 0, calendar: calendar), entries: history, includeOverdue: true, calendar: calendar, boundaryHour: Self.boundary))
        #expect(AdherenceCalculator.isDue(med, on: Self.at(12, 8, 12, 0, calendar: calendar), entries: history, includeOverdue: true, calendar: calendar, boundaryHour: Self.boundary))

        // Adherence reflects Dec 4 missed, Dec 5 taken late, Dec 7 noData (shifted off), Dec 8 missed if unlogged.
        #expect(AdherenceCalculator.adherence(for: Self.at(12, 4, 12, 0, calendar: calendar), entries: history, dailyItems: [med], calendar: calendar, boundaryHour: Self.boundary).status == .missed)
        #expect(AdherenceCalculator.adherence(for: Self.at(12, 5, 12, 0, calendar: calendar), entries: history, dailyItems: [med], calendar: calendar, boundaryHour: Self.boundary).status == .complete)
        #expect(AdherenceCalculator.adherence(for: Self.at(12, 7, 12, 0, calendar: calendar), entries: history, dailyItems: [med], calendar: calendar, boundaryHour: Self.boundary).status == .noData)
        #expect(AdherenceCalculator.adherence(for: Self.at(12, 8, 12, 0, calendar: calendar), entries: history, dailyItems: [med], calendar: calendar, boundaryHour: Self.boundary).status == .missed)

        // Notifications & alarms after logging on Dec 5 schedule for Dec 8 (and Dec 11), never Dec 7.
        let afterLateLog = Self.at(12, 5, 10, 0, calendar: calendar)
        let anchors = DoseNotificationManager.lastDoseAnchors(for: [med], entries: history, now: afterLateLog)
        let notifPlan = DoseNotificationManager.planMedRequests(
            items: [med], satisfiedSlots: [], askAgainDefault: [10],
            lastDoses: anchors, alarmDeliveryActive: false, now: afterLateLog,
        )
        #expect(notifPlan.primaries.map(\.fireDate) == [
            Self.at(12, 8, 9, 0, calendar: calendar),
            Self.at(12, 11, 9, 0, calendar: calendar),
        ])

        let alarmPlan = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], lastDoses: anchors, profileID: Self.profileID,
            now: afterLateLog, calendar: calendar, boundaryHour: Self.boundary,
        )
        #expect(alarmPlan.alarms.map(\.trigger) == [
            .fixed(Self.at(12, 8, 9, 0, calendar: calendar)),
            .fixed(Self.at(12, 11, 9, 0, calendar: calendar)),
        ])
    }

    // MARK: - No-history initial schedule fallback

    @Test
    func `No-history fallback uses initial anchor for hourly meds and fixed startDate cadence for day-based meds`() {
        let calendar = Calendar.current
        let dec1 = Self.at(12, 1, 0, 0, calendar: calendar)
        let morningDec1 = Self.at(12, 1, 7, 0, calendar: calendar)

        // Hourly shifting med with no history falls back to its first anchor time (08:00).
        let hourly = DailyDoseItem(
            substance: "Amoxicillin",
            amount: 500,
            startDate: dec1,
            productName: "Amoxicillin",
            reminderTimesMinutes: [8 * 60],
            remind: true,
            intervalHours: 8,
            shiftsFromLastDose: true,
        )
        let hourlyNotifs = DoseNotificationManager.planMedRequests(
            items: [hourly], satisfiedSlots: [], askAgainDefault: [], lastDoses: [:], now: morningDec1,
        )
        #expect(hourlyNotifs.primaries.map(\.fireDate) == [
            Self.at(12, 1, 8, 0, calendar: calendar),
            Self.at(12, 1, 16, 0, calendar: calendar),
        ])

        // Every-3-days shifting med with no history falls back to Dec 1, Dec 4, ...
        let every3 = DailyDoseItem(
            substance: "Estradiol",
            amount: 4,
            route: .intramuscular,
            frequency: .everyNDays,
            frequencyIntervalDays: 3,
            startDate: dec1,
            productName: "Estradiol",
            reminderTimesMinutes: [9 * 60],
            remind: true,
            shiftsFromLastDose: true,
        )
        #expect(AdherenceCalculator.isDue(every3, on: Self.at(12, 1, 12, 0, calendar: calendar), entries: [], calendar: calendar, boundaryHour: Self.boundary))
        #expect(!AdherenceCalculator.isDue(every3, on: Self.at(12, 2, 12, 0, calendar: calendar), entries: [], calendar: calendar, boundaryHour: Self.boundary))
        #expect(AdherenceCalculator.isDue(every3, on: Self.at(12, 4, 12, 0, calendar: calendar), entries: [], calendar: calendar, boundaryHour: Self.boundary))

        let dayNotifs = DoseNotificationManager.planMedRequests(
            items: [every3], satisfiedSlots: [], askAgainDefault: [], lastDoses: [:], now: morningDec1,
        )
        #expect(dayNotifs.primaries.map(\.fireDate) == [
            Self.at(12, 1, 9, 0, calendar: calendar),
            Self.at(12, 4, 9, 0, calendar: calendar),
        ])
    }

    // MARK: - Logging through DoseLogService reschedules from logged timestamp

    @Test
    func `Logging a shifting-interval med via DoseLogService updates lastDoseAnchors and reschedules at loggedTimestamp + interval`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let med = DailyDoseItem(
            substance: "Cefalexin",
            amount: 500,
            unit: "mg",
            route: .oral,
            startDate: Self.at(12, 3, 0, 0, calendar: calendar),
            productName: "Cefalexin",
            reminderTimesMinutes: [8 * 60],
            remind: true,
            useAlarm: true,
            intervalHours: 6,
            shiftsFromLastDose: true,
        )
        context.insert(med)
        try context.save()

        let loggedAt = Self.at(12, 3, 9, 30, calendar: calendar)
        let entry = DoseEntry(medication: med, timestamp: loggedAt)
        DoseLogService.shared.log(entry, in: context)

        let checkTime = Self.at(12, 3, 9, 31, calendar: calendar)
        let anchors = DoseNotificationManager.lastDoseAnchors(for: [med], in: context, now: checkTime)
        #expect(anchors[med.syncID]?.timestamp == loggedAt)

        let expectedNext = Self.at(12, 3, 15, 30, calendar: calendar)
        let plan = DoseNotificationManager.planMedRequests(
            items: [med], satisfiedSlots: [], askAgainDefault: [],
            lastDoses: anchors, alarmDeliveryActive: false, now: checkTime,
        )
        #expect(plan.primaries.first?.fireDate == expectedNext)

        let alarmPlan = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], lastDoses: anchors, profileID: Self.profileID,
            now: checkTime, calendar: calendar, boundaryHour: Self.boundary,
        )
        #expect(alarmPlan.alarms.first?.trigger == .fixed(expectedNext))
    }

    // MARK: - Sync & Export round-trip

    @Test
    func `Shifting interval fields survive SyncReplica and Piru native Export/Import round-trip`() throws {
        let sourceContainer = try makeContainer()
        let targetContainer = try makeContainer()
        let sourceContext = sourceContainer.mainContext
        let targetContext = targetContainer.mainContext

        let med = DailyDoseItem(
            substance: "Amoxicillin",
            amount: 500,
            unit: "mg",
            route: .oral,
            frequency: .everyNDays,
            frequencyIntervalDays: 3,
            startDate: Self.at(12, 1, 0, 0),
            productName: "Amoxicillin",
            reminderTimesMinutes: [8 * 60],
            remind: true,
            intervalHours: 8,
            shiftsFromLastDose: true,
        )
        sourceContext.insert(med)
        try sourceContext.save()

        // Sync round-trip.
        let journal = UUID()
        let owner = UUID()
        let deviceA = SyncDeviceID()
        let deviceB = SyncDeviceID()
        var membership = SyncMembership(owner: owner)
        membership.devices[deviceA] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[deviceB] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let storeA = SyncStore(context: sourceContext)
        let storeB = SyncStore(context: targetContext)
        let batch = try #require(replicaA.capture(storeA.observeAll(ledger: replicaA.ledger), membership: membership, now: 1_800_000_000_000).batch)
        guard case let .applied(applications, _) = replicaB.merge(batch, membership: membership, now: 1_800_000_000_001) else {
            Issue.record("Expected sync batch to apply cleanly")
            return
        }
        _ = try storeB.applyWithoutSaving(applications, to: &replicaB)
        try targetContext.save()

        let synced = try #require(try DailyDoseItem.fetchAllForSync(in: targetContext).first)
        #expect(synced.intervalHours == 8)
        #expect(synced.shiftsFromLastDose == true)

        // Native Export / Import round-trip.
        let exportContainer = try makeContainer()
        let exportContext = exportContainer.mainContext
        let (sourcesA, tempDirA) = try makeIsolatedSubstanceStore()
        let (sourcesB, tempDirB) = try makeIsolatedSubstanceStore()
        let suiteA = "piru.tests.shift.a.\(UUID().uuidString)"
        let suiteB = "piru.tests.shift.b.\(UUID().uuidString)"
        defer {
            UserDefaults().removePersistentDomain(forName: suiteA)
            UserDefaults().removePersistentDomain(forName: suiteB)
            tearDownIsolatedSubstanceStore(sourcesA, tempDir: tempDirA)
            tearDownIsolatedSubstanceStore(sourcesB, tempDir: tempDirB)
        }
        let settingsA = try DataExportImport.SettingsScope(
            standard: #require(UserDefaults(suiteName: suiteA)),
            appGroup: #require(UserDefaults(suiteName: suiteA)),
            sources: sourcesA,
        )
        let settingsB = try DataExportImport.SettingsScope(
            standard: #require(UserDefaults(suiteName: suiteB)),
            appGroup: #require(UserDefaults(suiteName: suiteB)),
            sources: sourcesB,
        )
        let customsA = CustomSubstanceStore.forTesting(context: sourceContext)
        let customsB = CustomSubstanceStore.forTesting(context: exportContext)
        let json = try DataExportImport.exportJSON(context: sourceContext, customStore: customsA, settings: settingsA)
        try DataExportImport.importJSON(data: json, context: exportContext, customStore: customsB, mode: .replace, settings: settingsB)
        try exportContext.save()

        let imported = try #require(try exportContext.fetch(FetchDescriptor<DailyDoseItem>()).first)
        #expect(imported.intervalHours == 8)
        #expect(imported.shiftsFromLastDose == true)
    }

    // MARK: - Journal vs Adherence parity for Every-N-hours schedules

    @Test
    func `Shifting Every-6-hours med matches slot count across Journal MyMeds, Adherence day checklist, and monthly summary`() throws {
        let calendar = Calendar.current
        let dec26 = Self.at(12, 26, 0, 0, calendar: calendar)
        let at933 = Self.at(12, 26, 9, 33, calendar: calendar)
        let at925 = Self.at(12, 26, 9, 25, calendar: calendar)
        let at926 = Self.at(12, 26, 9, 26, calendar: calendar)

        let synthroid = DailyDoseItem(
            substance: "Levothyroxine", amount: 50, unit: "µg", route: .oral, sortOrder: 0,
            startDate: dec26, productName: "Synthroid",
            windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, preCutoffReminderMinutes: 30,
        )
        let zoloft = DailyDoseItem(
            substance: "Sertraline", amount: 50, unit: "mg", route: .oral, sortOrder: 1,
            startDate: dec26, productName: "Zoloft", reminderTimesMinutes: [8 * 60],
        )
        let advil = DailyDoseItem(
            substance: "Ibuprofen", amount: 400, unit: "mg", route: .oral, sortOrder: 2,
            startDate: dec26, productName: "Advil", reminderTimesMinutes: [8 * 60],
            intervalHours: 6, shiftsFromLastDose: true,
        )
        let ultram = DailyDoseItem(
            substance: "Tramadol", amount: 50, unit: "mg", route: .oral, sortOrder: 3,
            startDate: dec26, productName: "Ultram",
        )
        let creatine = DailyDoseItem(
            substance: "Creatine Monohydrate", amount: 5, unit: "g", route: .oral, sortOrder: 4,
            startDate: dec26, reminderTimesMinutes: [9 * 60], isQuiet: true,
        )
        let vitaminD = DailyDoseItem(
            substance: "Vitamin D3", amount: 2_000, unit: "IU", route: .oral, sortOrder: 5,
            startDate: dec26, reminderTimesMinutes: [9 * 60], isQuiet: true,
        )
        let items = [synthroid, zoloft, advil, ultram, creatine, vitaminD]

        let entries = [
            DoseEntry(medication: synthroid, timestamp: at925),
            DoseEntry(medication: zoloft, timestamp: at926, slotMinutes: 8 * 60),
            DoseEntry(medication: advil, timestamp: at925, slotMinutes: 8 * 60),
            DoseEntry(medication: ultram, timestamp: at926),
        ]

        let container = try makeContainer()
        let context = container.mainContext
        for item in items { context.insert(item) }
        for entry in entries { context.insert(entry) }
        try context.save()
        RoutineOccurrenceService.reconcile(in: context, now: at933)
        let occurrences = try context.fetch(FetchDescriptor<RoutineOccurrence>())

        let journalSlots = MyMedsModel.slots(
            items: items, occurrences: occurrences, entries: entries,
            boundaryHour: Self.boundary, now: at933,
        )
        let journalTaken = journalSlots.count(where: \.taken)
        let journalTotal = journalSlots.count

        let daySnap = AdherenceModel.daySnapshot(
            for: dec26, dayEntries: entries, dailyItems: items, occurrences: occurrences,
            allEntries: entries, now: at933, calendar: calendar, boundaryHour: Self.boundary,
        )
        let dayCalc = AdherenceCalculator.adherence(
            for: dec26, entries: entries, dailyItems: items,
            calendar: calendar, boundaryHour: Self.boundary, allEntries: entries, now: at933,
        )

        #expect(journalTaken == 4)
        #expect(journalTotal == 7)
        #expect(daySnap.takenCount == journalTaken)
        #expect(daySnap.totalCount == journalTotal)
        #expect(dayCalc.takenCount == journalTaken)
        #expect(dayCalc.totalCount == journalTotal)

        // Both Advil slots (8:00 AM taken + 3:25 PM shifted pending) appear on Adherence's day checklist.
        let advilAdherenceSlots = daySnap.slots.filter { $0.med.substance == "Ibuprofen" }
        #expect(advilAdherenceSlots.count == 2)
        #expect(advilAdherenceSlots.first(where: { $0.state == .taken })?.slotMinutes == 8 * 60)
        #expect(advilAdherenceSlots.first(where: { $0.state == .pending })?.slotMinutes == 15 * 60 + 25)
    }

    @Test
    func `Fixed non-shifting Every-8-hours med agrees across Journal, Adherence day, and Adherence calculator`() {
        let calendar = Calendar.current
        let dec26 = Self.at(12, 26, 0, 0, calendar: calendar)
        let at10 = Self.at(12, 26, 10, 0, calendar: calendar)
        let med = DailyDoseItem(
            substance: "Amoxicillin", amount: 500, unit: "mg", route: .oral,
            startDate: dec26, reminderTimesMinutes: [8 * 60],
            intervalHours: 8, shiftsFromLastDose: false,
        )
        let taken = DoseEntry(medication: med, timestamp: Self.at(12, 26, 8, 10, calendar: calendar), slotMinutes: 8 * 60)

        let journalSlots = MyMedsModel.slots(items: [med], occurrences: [], entries: [taken], boundaryHour: Self.boundary, now: at10)
        let daySnap = AdherenceModel.daySnapshot(
            for: dec26, dayEntries: [taken], dailyItems: [med], occurrences: [],
            allEntries: [taken], now: at10, calendar: calendar, boundaryHour: Self.boundary,
        )
        let dayCalc = AdherenceCalculator.adherence(
            for: dec26, entries: [taken], dailyItems: [med],
            calendar: calendar, boundaryHour: Self.boundary, allEntries: [taken], now: at10,
        )

        #expect(journalSlots.count == 3)
        #expect(daySnap.slots.count == 3)
        #expect(daySnap.totalCount == 3)
        #expect(daySnap.takenCount == 1)
        #expect(dayCalc.totalCount == 3)
        #expect(dayCalc.takenCount == 1)
    }
}
