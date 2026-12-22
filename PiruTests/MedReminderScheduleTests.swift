import Foundation
import Testing
@testable import Piru

/// A med's due days and the reminders scheduled on them: a weekday or
/// every-other-day med is due only on its own journal days, around midnight
/// and across DST, and a slot taken early has no reminder left for the day.
@Suite("Med reminder schedule")
struct MedReminderScheduleTests {
    /// Paris: DST starts 2026-03-29 and ends 2026-10-25.
    private static let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private static let boundary = 4
    /// Monday and Wednesday, as `Calendar` numbers weekdays (Sunday is 1).
    private static let mondayWednesday = [2, 4]

    private static func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static func isDue(
        _ frequency: DoseFrequency, days: [Int] = [], start: Date = at(1, 1, 0), at instant: Date,
    ) -> Bool {
        let journalDay = paris.journalDay(for: instant, boundaryHour: boundary)
        return MedSchedule.isDue(
            startDate: start, frequency: frequency, frequencyDays: days, intervalDays: 2, on: journalDay, calendar: paris,
        )
    }

    private static func dueClosure(_ frequency: DoseFrequency, days: [Int] = [], start: Date = at(1, 1, 0)) -> (Date) -> Bool {
        { day in
            MedSchedule.isDue(startDate: start, frequency: frequency, frequencyDays: days, intervalDays: 2, on: day, calendar: paris)
        }
    }

    private static func firings(
        _ minutes: Int, everyDay: Bool, isDue: (Date) -> Bool = { _ in true }, satisfied: Bool, now: Date,
    ) -> [(dayKey: String, fireDate: Date)]? {
        DoseNotificationManager.primaryFirings(
            timeMinutes: minutes, everyDay: everyDay, isDue: isDue, satisfiedToday: satisfied, now: now,
            calendar: paris, boundaryHour: boundary,
        )
    }

    private static func dayOfMonth(_ date: Date) -> Int {
        paris.component(.day, from: date)
    }

    // MARK: - Due days

    @Test
    func `A Monday and Wednesday med is not due on a Thursday`() {
        #expect(Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(11, 30, 12)))
        #expect(Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 2, 12)))
        #expect(!Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 3, 12)))
        #expect(!Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 6, 12)))
    }

    @Test
    func `After midnight and before Day Starts At it is still the day before`() {
        // 01:30 Thursday belongs to Wednesday's journal day; 04:30 is Thursday's.
        #expect(Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 3, 1, 30)))
        #expect(!Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 3, 4, 30)))
        // 23:59 Tuesday is Tuesday, an off day.
        #expect(!Self.isDue(.specificDays, days: Self.mondayWednesday, at: Self.at(12, 1, 23, 59)))
    }

    @Test
    func `Every other day alternates across both DST changes`() {
        let spring = Self.at(3, 27, 0)
        #expect(Self.isDue(.everyOtherDay, start: spring, at: Self.at(3, 27, 12)))
        #expect(!Self.isDue(.everyOtherDay, start: spring, at: Self.at(3, 28, 12)))
        #expect(Self.isDue(.everyOtherDay, start: spring, at: Self.at(3, 29, 12)))
        #expect(!Self.isDue(.everyOtherDay, start: spring, at: Self.at(3, 30, 12)))
        #expect(Self.isDue(.everyOtherDay, start: spring, at: Self.at(3, 31, 12)))

        let autumn = Self.at(10, 24, 0)
        #expect(Self.isDue(.everyOtherDay, start: autumn, at: Self.at(10, 24, 12)))
        #expect(!Self.isDue(.everyOtherDay, start: autumn, at: Self.at(10, 25, 12)))
        #expect(Self.isDue(.everyOtherDay, start: autumn, at: Self.at(10, 26, 12)))
        #expect(!Self.isDue(.everyOtherDay, start: autumn, at: Self.at(10, 27, 12)))
    }

    @Test
    func `Every other day counts from the start's date whatever its time`() {
        for start in [Self.at(12, 1, 0, 1), Self.at(12, 1, 23, 59)] {
            #expect(Self.isDue(.everyOtherDay, start: start, at: Self.at(12, 1, 12)))
            #expect(!Self.isDue(.everyOtherDay, start: start, at: Self.at(12, 2, 12)))
            #expect(Self.isDue(.everyOtherDay, start: start, at: Self.at(12, 3, 12)))
        }
    }

    @Test
    func `Only cadences that count from a start date use one`() {
        let anchored = DoseFrequency.allCases.filter(\.countsFromStartDate)
        #expect(Set(anchored) == [.everyOtherDay, .everyNDays, .weekly, .biweekly, .monthly])
    }

    // MARK: - Primary reminders

    @Test
    func `A daily slot not yet taken keeps its repeating reminder`() {
        #expect(Self.firings(9 * 60, everyDay: true, satisfied: false, now: Self.at(12, 3, 7)) == nil)
    }

    @Test
    func `A daily slot taken early drops today's reminder`() throws {
        let now = Self.at(12, 3, 7)
        let firings = try #require(Self.firings(9 * 60, everyDay: true, satisfied: true, now: now))
        #expect(firings.count == DoseNotificationManager.skippedDayPrimaries)
        #expect(firings.allSatisfy { $0.fireDate > Self.at(12, 3, 23, 59) })
        #expect(firings.first?.fireDate == Self.at(12, 4, 9))
        #expect(Set(firings.map(\.dayKey)).count == firings.count)
    }

    @Test
    func `A daily slot taken after its time keeps its repeating reminder`() {
        #expect(Self.firings(9 * 60, everyDay: true, satisfied: true, now: Self.at(12, 3, 10)) == nil)
    }

    @Test
    func `A slot after midnight taken the evening before skips that night`() throws {
        // 00:30 belongs to the journal day before it: taken at 23:55 on the
        // 3rd, the 00:30 firing on the 4th is that day's and is dropped.
        let firings = try #require(Self.firings(30, everyDay: true, satisfied: true, now: Self.at(12, 3, 23, 55)))
        #expect(firings.first?.fireDate == Self.at(12, 5, 0, 30))
    }

    @Test
    func `A Monday and Wednesday med is never reminded on another day`() throws {
        let isDue = Self.dueClosure(.specificDays, days: Self.mondayWednesday)
        let firings = try #require(Self.firings(9 * 60, everyDay: false, isDue: isDue, satisfied: false, now: Self.at(12, 3, 7)))
        #expect(firings.map(\.fireDate) == [Self.at(12, 7, 9), Self.at(12, 9, 9)])
    }

    @Test
    func `A late-night weekday slot fires after midnight of its own day`() throws {
        // Wednesday's 01:00 slot fires in the small hours of Thursday, never
        // of Wednesday (that is Tuesday's journal day).
        let isDue = Self.dueClosure(.specificDays, days: Self.mondayWednesday)
        let firings = try #require(Self.firings(60, everyDay: false, isDue: isDue, satisfied: false, now: Self.at(12, 1, 12)))
        #expect(firings.map(\.fireDate) == [Self.at(12, 3, 1), Self.at(12, 8, 1)])
    }

    @Test
    func `Every other day reminds on alternate days and skips today once taken`() throws {
        let isDue = Self.dueClosure(.everyOtherDay, start: Self.at(12, 1, 0))
        let open = try #require(Self.firings(9 * 60, everyDay: false, isDue: isDue, satisfied: false, now: Self.at(12, 3, 7)))
        #expect(open.map { Self.dayOfMonth($0.fireDate) } == [3, 5])
        let taken = try #require(Self.firings(9 * 60, everyDay: false, isDue: isDue, satisfied: true, now: Self.at(12, 3, 7)))
        #expect(taken.map { Self.dayOfMonth($0.fireDate) } == [5, 7])
    }

    @Test
    func `Every other day keeps its clock time across the spring DST change`() throws {
        let isDue = Self.dueClosure(.everyOtherDay, start: Self.at(3, 27, 0))
        let firings = try #require(Self.firings(9 * 60, everyDay: false, isDue: isDue, satisfied: false, now: Self.at(3, 28, 12)))
        #expect(firings.map(\.fireDate) == [Self.at(3, 29, 9), Self.at(3, 31, 9)])
    }

    @Test
    func `A daily med that starts later is reminded on its first day, not before`() throws {
        let isDue = Self.dueClosure(.daily, start: Self.at(12, 7, 0))
        let firings = try #require(Self.firings(9 * 60, everyDay: true, isDue: isDue, satisfied: false, now: Self.at(12, 3, 7)))
        let days = (0 ..< DoseNotificationManager.skippedDayPrimaries).map { Self.at(12, 7 + $0, 9) }
        #expect(firings.map(\.fireDate) == days)
    }

    // MARK: - Request budget

    /// Daily meds at `minutes` in the device's own calendar, named so the plan
    /// reads no substance catalog.
    private static func dailyMeds(_ count: Int, at minutes: [Int]) -> [DailyDoseItem] {
        (0 ..< count).map { index in
            DailyDoseItem(
                substance: "Budget Med \(index)", amount: 10, productName: "Budget Med \(index)",
                reminderTimesMinutes: minutes,
            )
        }
    }

    private static func localTime(_ hour: Int, _ minute: Int, dayOffset: Int = 0) -> Date {
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3 + dayOffset))!
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    @Test @MainActor
    func `Ten daily meds taken early stay within the request budget`() {
        let meds = Self.dailyMeds(10, at: [8 * 60])
        let satisfied = Set(meds.map {
            RoutineOccurrenceService.slotKey(
                substance: $0.substance, substanceUID: $0.substanceUID, route: $0.route, slotMinutes: 8 * 60,
            )
        })
        let now = Self.localTime(7, 40)
        let plan = DoseNotificationManager.planMedRequests(
            items: meds, satisfiedSlots: satisfied, askAgainDefault: [10, 30, 60], now: now,
        )
        #expect(plan.count <= DoseNotificationManager.medRequestBudget)
        let skipped = DoseNotificationManager.skippedDayPrimaries
        let coveredDays = (1 ... skipped).map { Self.localTime(8, 0, dayOffset: $0) }
        #expect(plan.primaries.count == 10 * skipped)
        #expect(plan.primaries.allSatisfy { $0.fireDate.map(coveredDays.contains) == true })
        #expect(coveredDays.allSatisfy { day in plan.primaries.count(where: { $0.fireDate == day }) == 10 })
        #expect(plan.followUps.allSatisfy { $0.fireDate > Self.localTime(8, 0, dayOffset: 1) })
        #expect(plan.resyncAfter == Self.localTime(8, 0))
    }

    @Test @MainActor
    func `Past the budget the farthest reminders are the ones left out`() {
        let meds = Self.dailyMeds(30, at: [8 * 60, 21 * 60])
        let now = Self.localTime(12, 0)
        let plan = DoseNotificationManager.planMedRequests(
            items: meds, satisfiedSlots: [], askAgainDefault: [10], now: now,
        )
        #expect(plan.count == DoseNotificationManager.medRequestBudget)
        #expect(plan.followUps.isEmpty)
        // Every 21:00 reminder fires before any 08:00 one, so all 30 stay.
        #expect(plan.primaries.count(where: { $0.timeMinutes == 21 * 60 }) == 30)
        #expect(plan.resyncAfter == nil)
    }

    @Test @MainActor
    func `With names hidden no reminder says what or how much`() {
        let regular = DailyDoseItem(substance: "Sertraline", amount: 50, unit: "mg", route: .oral, reminderTimesMinutes: [8 * 60], remind: true)
        let quiet = DailyDoseItem(
            substance: "Magnesium", amount: 300, unit: "mg", route: .oral,
            reminderTimesMinutes: [8 * 60], remind: true, isQuiet: true,
        )
        let plan = DoseNotificationManager.planMedRequests(
            items: [regular, quiet], satisfiedSlots: [], askAgainDefault: [10], hidesNames: true, now: Self.localTime(7, 0),
        )
        #expect(plan.primaries.count == 2)
        let said = plan.primaries.flatMap { [$0.notice.title, $0.notice.body, $0.notice.followUpBody] }
            + plan.followUps.flatMap { [$0.title, $0.body] }
        #expect(!said.contains { text in ["Sertraline", "Magnesium", "50", "300"].contains { text.contains($0) } })
    }

    // MARK: - Start date on save

    @Test
    func `A schedule without a start date keeps the stored one, never later than today`() {
        let today = Self.at(12, 3, 0)
        let ahead = Self.at(12, 7, 0)
        #expect(MedSchedule.startDateToSave(
            stored: .distantPast, picked: today, frequency: .daily, isAsNeeded: false, today: today,
        ) == .distantPast)
        #expect(MedSchedule.startDateToSave(
            stored: ahead, picked: ahead, frequency: .specificDays, isAsNeeded: false, today: today,
        ) == today)
        #expect(MedSchedule.startDateToSave(
            stored: nil, picked: ahead, frequency: .daily, isAsNeeded: false, today: today,
        ) == today)
        #expect(MedSchedule.startDateToSave(
            stored: .distantPast, picked: ahead, frequency: .everyNDays, isAsNeeded: false, today: today,
        ) == ahead)
    }

    // MARK: - Follow-ups

    @Test
    func `Follow-ups land only on due days`() {
        let slots = DoseNotificationManager.followUpFireDates(
            timeMinutes: 9 * 60, offsets: [15], days: 7, skipToday: false,
            isDue: Self.dueClosure(.specificDays, days: Self.mondayWednesday),
            now: Self.at(12, 3, 7), calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(slots.map(\.fireDate) == [Self.at(12, 7, 9, 15), Self.at(12, 9, 9, 15)])
    }

    @Test
    func `A slot taken early has no follow-ups left today`() {
        let slots = DoseNotificationManager.followUpFireDates(
            timeMinutes: 9 * 60, offsets: [15, 45], days: 2, skipToday: true,
            now: Self.at(12, 3, 7), calendar: Self.paris, boundaryHour: Self.boundary,
        )
        #expect(slots.map(\.fireDate) == [Self.at(12, 4, 9, 15), Self.at(12, 4, 9, 45)])
    }
}
