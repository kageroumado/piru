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
