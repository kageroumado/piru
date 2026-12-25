import Foundation
import SwiftData
import Testing
@testable import Piru

/// Daily administration windows with a cutoff time and conditional pre-cutoff reminders.
@MainActor
@Suite("DailyWindowSchedule", .serialized)
struct DailyWindowScheduleTests {
    private static var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    private static let boundary = 4
    private static let profileID = UUID(uuidString: "22222222-3333-4444-5555-666666666666")!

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

    private func windowMed(
        _ substance: String = "Lisdexamfetamine",
        start: Int? = 7 * 60,
        cutoff: Int = 11 * 60,
        lead: Int? = 30,
        remind: Bool = true,
        useAlarm: Bool = false,
        frequency: DoseFrequency = .daily,
        startDate: Date = .distantPast,
    ) -> DailyDoseItem {
        DailyDoseItem(
            substance: substance,
            amount: 40,
            unit: "mg",
            route: .oral,
            frequency: frequency,
            startDate: startDate,
            productName: substance,
            remind: remind,
            useAlarm: useAlarm,
            windowStartMinutes: start,
            cutoffMinutes: cutoff,
            preCutoffReminderMinutes: lead,
        )
    }

    // MARK: - Window phase & pre-cutoff math

    @Test
    func `Window transitions cleanly from upcoming to open to missed across start and cutoff`() {
        // 7:00 AM - 11:00 AM window
        #expect(MedSchedule.windowPhase(windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, nowMinutes: 6 * 60 + 59, boundaryHour: 4)
            == .upcoming(opensAtMinutes: 7 * 60))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, nowMinutes: 7 * 60, boundaryHour: 4)
            == .open(cutoffMinutes: 11 * 60))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, nowMinutes: 11 * 60, boundaryHour: 4)
            == .open(cutoffMinutes: 11 * 60))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, nowMinutes: 11 * 60 + 1, boundaryHour: 4)
            == .missed(cutoffMinutes: 11 * 60))

        // Without an explicit start, open from journal-day start until cutoff.
        #expect(MedSchedule.windowPhase(windowStartMinutes: nil, cutoffMinutes: 11 * 60, nowMinutes: 4 * 60, boundaryHour: 4)
            == .open(cutoffMinutes: 11 * 60))
        #expect(MedSchedule.windowPhase(windowStartMinutes: nil, cutoffMinutes: 11 * 60, nowMinutes: 11 * 60 + 5, boundaryHour: 4)
            == .missed(cutoffMinutes: 11 * 60))

        // Post-midnight cutoff (00:30) on a 4 AM journal day belongs to the evening before.
        #expect(MedSchedule.windowPhase(windowStartMinutes: 21 * 60, cutoffMinutes: 30, nowMinutes: 20 * 60, boundaryHour: 4)
            == .upcoming(opensAtMinutes: 21 * 60))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 21 * 60, cutoffMinutes: 30, nowMinutes: 23 * 60, boundaryHour: 4)
            == .open(cutoffMinutes: 30))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 21 * 60, cutoffMinutes: 30, nowMinutes: 24 * 60 + 30, boundaryHour: 4)
            == .open(cutoffMinutes: 30))
        #expect(MedSchedule.windowPhase(windowStartMinutes: 21 * 60, cutoffMinutes: 30, nowMinutes: 24 * 60 + 31, boundaryHour: 4)
            == .missed(cutoffMinutes: 30))
    }

    @Test
    func `Pre-cutoff reminder minute subtracts lead time and clamps to window start and journal day`() {
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 11 * 60, leadMinutes: 15, boundaryHour: 4) == 10 * 60 + 45)
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 11 * 60, leadMinutes: 30, boundaryHour: 4) == 10 * 60 + 30)
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 11 * 60, leadMinutes: 60, boundaryHour: 4) == 10 * 60)
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 11 * 60, leadMinutes: 120, boundaryHour: 4) == 9 * 60)
        // Post-midnight cutoff wraps back before midnight on the same journal day.
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 30, leadMinutes: 60, windowStartMinutes: 21 * 60, boundaryHour: 4) == 23 * 60 + 30)
        // Clamped so it never fires before windowStartMinutes.
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 9 * 60 + 30, leadMinutes: 120, windowStartMinutes: 9 * 60, boundaryHour: 4) == 9 * 60)
        // Clamped to day start when cutoff is shortly after the day boundary.
        #expect(MedSchedule.preCutoffReminderMinutes(cutoffMinutes: 4 * 60 + 15, leadMinutes: 60, windowStartMinutes: nil, boundaryHour: 4) == 4 * 60)
    }

    @Test
    func `Window validation requires start before cutoff on the journal-day clock`() {
        #expect(MedSchedule.isValidWindow(startMinutes: nil, cutoffMinutes: 11 * 60, boundaryHour: 4))
        #expect(MedSchedule.isValidWindow(startMinutes: 7 * 60, cutoffMinutes: 11 * 60, boundaryHour: 4))
        #expect(!MedSchedule.isValidWindow(startMinutes: 11 * 60, cutoffMinutes: 11 * 60, boundaryHour: 4))
        #expect(!MedSchedule.isValidWindow(startMinutes: 13 * 60, cutoffMinutes: 11 * 60, boundaryHour: 4))
        // 22:00 to 01:00 is valid on a 4 AM journal day.
        #expect(MedSchedule.isValidWindow(startMinutes: 22 * 60, cutoffMinutes: 60, boundaryHour: 4))
    }

    // MARK: - DueNowSlot & MyMedsCard / MyMedsModel

    @Test
    func `DueNowSlot includes a daily-window med only while its window is open and unlogged`() {
        let med = windowMed(start: 7 * 60, cutoff: 11 * 60)
        let beforeStart = Self.at(12, 3, 6, 30)
        let insideWindow = Self.at(12, 3, 9, 0)
        let afterCutoff = Self.at(12, 3, 11, 15)

        #expect(DueNowSlot.derive(items: [med], todayEntries: [], now: beforeStart, calendar: Self.paris, boundaryHour: Self.boundary).isEmpty)

        let openSlots = DueNowSlot.derive(items: [med], todayEntries: [], now: insideWindow, calendar: Self.paris, boundaryHour: Self.boundary)
        #expect(openSlots.count == 1)
        #expect(openSlots.first?.cutoffMinutes == 11 * 60)
        #expect(openSlots.first?.windowStartMinutes == 7 * 60)

        // Stops showing as actively due once past cutoff.
        #expect(DueNowSlot.derive(items: [med], todayEntries: [], now: afterCutoff, calendar: Self.paris, boundaryHour: Self.boundary).isEmpty)

        // Logging inside the window clears DueNowSlot immediately.
        let taken = DoseEntry(medication: med, timestamp: insideWindow)
        #expect(DueNowSlot.derive(items: [med], todayEntries: [taken], now: insideWindow, calendar: Self.paris, boundaryHour: Self.boundary).isEmpty)
    }

    @Test
    func `MyMedsCard slot surfaces upcoming, due, and missed-yet-loggable states and supports Skip Today`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let med = windowMed(start: 7 * 60, cutoff: 11 * 60)
        context.insert(med)
        try context.save()

        let now = Self.at(12, 3, 12, 0, calendar: .current)
        RoutineOccurrenceService.reconcile(in: context, now: now)
        let occurrences = try context.fetch(FetchDescriptor<RoutineOccurrence>())
        let slot = try #require(MyMedsModel.slots(items: [med], occurrences: occurrences, boundaryHour: 4, now: now).first)

        #expect(slot.hasDailyWindow)
        #expect(slot.time == nil)

        // Before start: upcoming ("Window opens at …"), not due, not missed.
        #expect(!slot.isDue(at: 6 * 60 + 30, boundaryHour: 4))
        #expect(!slot.isWindowMissed(at: 6 * 60 + 30, boundaryHour: 4))
        #expect(slot.windowStatusText(at: 6 * 60 + 30, boundaryHour: 4)?.contains(ClockTime.text(7 * 60)) == true)

        // Inside window: due ("Take by <cutoff>"), not missed.
        #expect(slot.isDue(at: 9 * 60, boundaryHour: 4))
        #expect(!slot.isWindowMissed(at: 9 * 60, boundaryHour: 4))
        #expect(slot.windowStatusText(at: 9 * 60, boundaryHour: 4)?.contains(ClockTime.text(11 * 60)) == true)

        // Past cutoff: stops showing as due, clearly marked missed, yet still 1-tap loggable (isLate == false, state == .pending).
        #expect(!slot.isDue(at: 11 * 60 + 30, boundaryHour: 4))
        #expect(slot.isWindowMissed(at: 11 * 60 + 30, boundaryHour: 4))
        #expect(!slot.isLate(at: 11 * 60 + 30, boundaryHour: 4))
        #expect(slot.state == .pending)

        // Skip Today / Undo Skip work on the window slot.
        RoutineOccurrenceService.skipToday(slotKeys: [slot.slotKey], in: context, now: now)
        let skipped = try #require(MyMedsModel.slots(items: [med], occurrences: try context.fetch(FetchDescriptor()), boundaryHour: 4, now: now).first)
        #expect(skipped.state == .skipped)
        #expect(!skipped.isWindowMissed(at: 11 * 60 + 30, boundaryHour: 4))

        RoutineOccurrenceService.undoSkip(slotKeys: [slot.slotKey], in: context, now: now)
        // Taking late after cutoff still satisfies the occurrence and marks it taken.
        let lateDose = DoseEntry(medication: med, timestamp: Self.at(12, 3, 13, 0, calendar: .current))
        context.insert(lateDose)
        try context.save()
        RoutineOccurrenceService.reconcile(in: context, now: now)
        let taken = try #require(MyMedsModel.slots(items: [med], occurrences: try context.fetch(FetchDescriptor()), boundaryHour: 4, now: now).first)
        #expect(taken.state == .taken)
        #expect(!taken.isWindowMissed(at: 13 * 60 + 5, boundaryHour: 4))
    }

    // MARK: - Adherence

    @Test
    func `Adherence counts a logged window dose as taken and an unlogged past-cutoff window as missed`() {
        let calendar = Self.paris
        let today = calendar.startOfDay(for: Self.at(12, 3, 12, 0))
        let med = windowMed(start: 7 * 60, cutoff: 11 * 60, startDate: today)

        // Unlogged before cutoff vs after cutoff.
        #expect(!AdherenceCalculator.isWindowMissed(med, entries: [], on: today, at: Self.at(12, 3, 10, 0), calendar: calendar, boundaryHour: 4))
        #expect(AdherenceCalculator.isWindowMissed(med, entries: [], on: today, at: Self.at(12, 3, 11, 1), calendar: calendar, boundaryHour: 4))
        let missed = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [med], calendar: calendar, boundaryHour: 4)
        #expect(missed.status == .missed)
        #expect(missed.takenCount == 0)
        #expect(missed.totalCount == 1)

        // Logged on that day (even late after cutoff) counts as taken.
        let lateEntry = DoseEntry(medication: med, timestamp: Self.at(12, 3, 12, 30))
        #expect(!AdherenceCalculator.isWindowMissed(med, entries: [lateEntry], on: today, at: Self.at(12, 3, 13, 0), calendar: calendar, boundaryHour: 4))
        let taken = AdherenceCalculator.adherence(for: today, entries: [lateEntry], dailyItems: [med], calendar: calendar, boundaryHour: 4)
        #expect(taken.status == .complete)
        #expect(taken.takenCount == 1)
        #expect(taken.totalCount == 1)
    }

    // MARK: - Conditional pre-cutoff notifications & alarms

    @Test
    func `Pre-cutoff reminder fires at cutoff minus lead only when unlogged and cancels on log or skip`() throws {
        let med = windowMed(start: 7 * 60, cutoff: 11 * 60, lead: 30, remind: true)
        let now = Self.at(12, 3, 8, 0, calendar: .current)
        let todayPreCutoff = Self.at(12, 3, 10, 30, calendar: .current)
        let tomorrowPreCutoff = Self.at(12, 4, 10, 30, calendar: .current)

        let unloggedPlan = DoseNotificationManager.planMedRequests(
            items: [med], satisfiedSlots: [], askAgainDefault: [10, 45], now: now,
        )
        #expect(unloggedPlan.primaries.count == 1)
        #expect(unloggedPlan.primaries.first?.timeMinutes == 10 * 60 + 30)
        #expect(unloggedPlan.primaries.first?.fireDate == nil)
        // Follow-up at +10 min (10:40, before 11:00 cutoff) stays; +45 min (11:15, past cutoff) is dropped.
        let todayFollowUps = unloggedPlan.followUps.filter { Calendar.current.isDate($0.fireDate, inSameDayAs: now) }
        #expect(todayFollowUps.count == 1)
        #expect(todayFollowUps.first?.fireDate == Self.at(12, 3, 10, 40, calendar: .current))

        // Satisfied (logged or skipped) cancels today's pre-cutoff reminder immediately.
        let slotKey = RoutineOccurrenceService.slotKey(
            substance: med.substance, substanceUID: med.substanceUID, route: med.route, slotMinutes: nil,
        )
        let loggedPlan = DoseNotificationManager.planMedRequests(
            items: [med], satisfiedSlots: [slotKey], askAgainDefault: [10], now: now,
        )
        #expect(loggedPlan.primaries.allSatisfy { $0.fireDate != nil && $0.fireDate != todayPreCutoff })
        #expect(loggedPlan.primaries.first?.fireDate == tomorrowPreCutoff)
        #expect(loggedPlan.followUps.allSatisfy { !Calendar.current.isDate($0.fireDate, inSameDayAs: now) })

        // No lead time configured -> no reminder scheduled.
        let silentWindow = windowMed(start: 7 * 60, cutoff: 11 * 60, lead: nil, remind: true)
        let silentPlan = DoseNotificationManager.planMedRequests(
            items: [silentWindow], satisfiedSlots: [], askAgainDefault: [10], now: now,
        )
        #expect(silentPlan.primaries.isEmpty)
        #expect(silentPlan.followUps.isEmpty)
    }

    @Test
    func `Pre-cutoff AlarmKit alarm schedules at cutoff minus lead, cancels on satisfaction, and logs via handler`() throws {
        let med = windowMed(start: 7 * 60, cutoff: 11 * 60, lead: 60, remind: true, useAlarm: true)
        let now = Self.at(12, 3, 8, 0)

        let openPlan = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [], profileID: Self.profileID,
            now: now, calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(openPlan.alarms.count == 1)
        #expect(openPlan.alarms.first?.slotMinutes == 10 * 60)
        #expect(openPlan.alarms.first?.trigger == .weekly(hour: 10, minute: 0, weekdays: [1, 2, 3, 4, 5, 6, 7]))

        let slotKey = RoutineOccurrenceService.slotKey(
            substance: med.substance, substanceUID: med.substanceUID, route: med.route, slotMinutes: nil,
        )
        let satisfiedPlan = MedAlarmManager.planAlarms(
            items: [med], satisfiedSlots: [slotKey], profileID: Self.profileID,
            now: now, calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(satisfiedPlan.alarms.first?.trigger == .fixed(Self.at(12, 4, 10, 0)))

        // Alarm Log action marks the daily-window occurrence logged idempotently.
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(med)
        try context.save()

        let logged = MedAlarmActionHandler.logMed(syncID: med.syncID, slotMinutes: 10 * 60, in: context, now: .now)
        #expect(logged)
        let duplicate = MedAlarmActionHandler.logMed(syncID: med.syncID, slotMinutes: 10 * 60, in: context, now: .now)
        #expect(!duplicate)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }
}
