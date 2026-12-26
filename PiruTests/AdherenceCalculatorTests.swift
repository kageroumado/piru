import Foundation
import SwiftData
import Testing

/// Noon today: inside the current journal day for any Day Starts At hour before noon, so the
/// suite never depends on the hour CI happens to run at.
private let suiteNow = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
@testable import Piru

@Suite("AdherenceCalculator")
struct AdherenceCalculatorTests {
    // MARK: - Helpers

    private func makeEntry(
        substance: String,
        route: RouteOfAdministration = .oral,
        substanceUID: String? = nil,
        timestamp: Date = suiteNow,
    ) -> DoseEntry {
        DoseEntry(substance: substance, amount: 10, route: route, substanceUID: substanceUID, timestamp: timestamp)
    }

    private func makeItem(
        substance: String,
        route: RouteOfAdministration = .oral,
        frequency: DoseFrequency = .daily,
        frequencyDays: [Int] = [],
        startDate: Date = .distantPast,
        substanceUID: String? = nil,
        reminderTimesMinutes: [Int] = [],
        isAsNeeded: Bool = false,
    ) -> DailyDoseItem {
        DailyDoseItem(
            substance: substance, amount: 10, unit: "mg", route: route,
            frequency: frequency, frequencyDays: frequencyDays, startDate: startDate,
            substanceUID: substanceUID,
            reminderTimesMinutes: reminderTimesMinutes, isAsNeeded: isAsNeeded,
        )
    }

    private var calendar: Calendar {
        Calendar.current
    }

    private var today: Date {
        calendar.startOfDay(for: suiteNow)
    }

    private func dayOffset(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: today)!
    }

    // MARK: - entryMatches

    @Test
    func `Entry matches item case-insensitive`() {
        let entry = makeEntry(substance: "Caffeine")
        let item = makeItem(substance: "caffeine")
        #expect(AdherenceCalculator.entryMatches(entry: entry, item: item))
    }

    @Test
    func `Entry does not match different substance`() {
        let entry = makeEntry(substance: "Caffeine")
        let item = makeItem(substance: "Melatonin")
        #expect(!AdherenceCalculator.entryMatches(entry: entry, item: item))
    }

    @Test
    func `Identity join credits a brand-name item from a generic-name dose`() {
        // Same resolved PSID identity under different display names.
        let entry = makeEntry(substance: "Methylphenidate", substanceUID: "psid:mph")
        let item = makeItem(substance: "Concerta", substanceUID: "psid:mph")
        #expect(AdherenceCalculator.entryMatches(entry: entry, item: item))
    }

    @Test
    func `Route mismatch never credits, even with matching identity`() {
        // Boundary semantics: MPH injected is a journal entry, not adherence
        // credit against the oral prescription.
        let entry = makeEntry(substance: "Methylphenidate", route: .intravenous, substanceUID: "psid:mph")
        let item = makeItem(substance: "Methylphenidate", route: .oral, substanceUID: "psid:mph")
        #expect(!AdherenceCalculator.entryMatches(entry: entry, item: item))
    }

    @Test
    func `Name fallback still matches when only one side is PSID-resolved`() {
        let entry = makeEntry(substance: "Caffeine")
        let item = makeItem(substance: "caffeine", substanceUID: "psid:caffeine")
        #expect(AdherenceCalculator.entryMatches(entry: entry, item: item))
    }

    // MARK: - isDue()

    @Test
    func `Daily item is always due`() {
        let item = makeItem(substance: "Caffeine", frequency: .daily)
        #expect(AdherenceCalculator.isDue(item, on: today))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(-5)))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(10)))
    }

    @Test
    func `Weekly item due on start day only`() {
        let item = makeItem(substance: "Testosterone", frequency: .weekly, startDate: today)
        #expect(AdherenceCalculator.isDue(item, on: today))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(1)))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(3)))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(7)))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(14)))
    }

    @Test
    func `Every other day alternates correctly`() {
        let item = makeItem(substance: "Vitamin D", frequency: .everyOtherDay, startDate: today)
        #expect(AdherenceCalculator.isDue(item, on: today))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(1)))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(2)))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(3)))
    }

    @Test
    func `Biweekly item due every 14 days`() {
        let item = makeItem(substance: "B12", frequency: .biweekly, startDate: today)
        #expect(AdherenceCalculator.isDue(item, on: today))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(7)))
        #expect(AdherenceCalculator.isDue(item, on: dayOffset(14)))
    }

    @Test
    func `Specific days checks weekday`() throws {
        // Monday=2, Wednesday=4, Friday=6 in Calendar
        let item = makeItem(substance: "Methotrexate", frequency: .specificDays, frequencyDays: [2, 4, 6])

        // Find next Monday from today
        var monday = today
        while calendar.component(.weekday, from: monday) != 2 {
            monday = try #require(calendar.date(byAdding: .day, value: 1, to: monday))
        }
        let tuesday = try #require(calendar.date(byAdding: .day, value: 1, to: monday))
        let wednesday = try #require(calendar.date(byAdding: .day, value: 2, to: monday))

        #expect(AdherenceCalculator.isDue(item, on: monday))
        #expect(!AdherenceCalculator.isDue(item, on: tuesday))
        #expect(AdherenceCalculator.isDue(item, on: wednesday))
    }

    @Test
    func `Item not due before start date`() {
        let item = makeItem(substance: "New Med", frequency: .daily, startDate: today)
        #expect(AdherenceCalculator.isDue(item, on: today))
        #expect(!AdherenceCalculator.isDue(item, on: dayOffset(-1)))
    }

    // MARK: - Before a schedule begins

    @Test
    func `A day before a med's start date is no data, never a missed day`() {
        let item = makeItem(substance: "Concerta", startDate: dayOffset(-3))
        let before = AdherenceCalculator.adherence(for: dayOffset(-4), entries: [], dailyItems: [item])
        #expect(before.status == .noData)
        #expect(before.totalCount == 0)

        let first = AdherenceCalculator.adherence(for: dayOffset(-3), entries: [], dailyItems: [item])
        #expect(first.status == .missed)
        #expect(first.totalCount == 1)
    }

    @Test
    func `A med with no start date opens on the day of its first dose`() {
        // Imported with no start date, taken on each of the last four days.
        let item = makeItem(substance: "Concerta")
        let entries = (-3 ... 0).map { makeEntry(substance: "Concerta", timestamp: dayOffset($0).addingTimeInterval(9 * 3_600)) }
        let opens = AdherenceCalculator.scheduleOpens(for: [item], entries: entries, now: suiteNow)
        #expect(opens[ObjectIdentifier(item)] == dayOffset(-3))

        let days = (-20 ... 0).map {
            AdherenceCalculator.adherence(for: dayOffset($0), entries: entries, dailyItems: [item], scheduleOpens: opens)
        }
        // 4 of 4: the sixteen days before the first dose are no data, never missed.
        #expect(days.reduce(0) { $0 + $1.totalCount } == 4)
        #expect(days.reduce(0) { $0 + $1.takenCount } == 4)
        #expect(days.count { $0.status == .missed } == 0)
        #expect(days.count { $0.status == .noData } == 17)
    }

    @Test
    func `A med with no start date and no dose yet is due from today`() {
        let item = makeItem(substance: "Concerta")
        let opens = AdherenceCalculator.scheduleOpens(for: [item], entries: [], now: suiteNow)
        #expect(opens[ObjectIdentifier(item)] == today)

        let yesterday = AdherenceCalculator.adherence(for: dayOffset(-1), entries: [], dailyItems: [item], scheduleOpens: opens)
        #expect(yesterday.status == .noData)
        let now = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [item], scheduleOpens: opens)
        #expect(now.status == .missed)
        #expect(now.totalCount == 1)
    }

    @Test
    func `A missed day after an undated med's first dose still counts`() {
        // First dose five days ago, then nothing until today.
        let item = makeItem(substance: "Concerta")
        let entries = [-5, 0].map { makeEntry(substance: "Concerta", timestamp: dayOffset($0).addingTimeInterval(9 * 3_600)) }
        let opens = AdherenceCalculator.scheduleOpens(for: [item], entries: entries, now: suiteNow)
        let days = (-10 ... 0).map {
            AdherenceCalculator.adherence(for: dayOffset($0), entries: entries, dailyItems: [item], scheduleOpens: opens)
        }

        #expect(days.reduce(0) { $0 + $1.totalCount } == 6)
        #expect(days.count { $0.status == .missed } == 4)
    }

    @Test
    func `Each undated med opens on its earliest matching dose, whatever order the journal is in`() {
        let concerta = makeItem(substance: "Concerta")
        let melatonin = makeItem(substance: "Melatonin")
        let at9 = 9.0 * 3_600
        var entries = [-6, -2, -9, 0].map { makeEntry(substance: "Concerta", timestamp: dayOffset($0).addingTimeInterval(at9)) }
        entries += [-4, -1].map { makeEntry(substance: "Melatonin", timestamp: dayOffset($0).addingTimeInterval(at9)) }
        // Melatonin by another route is a plain journal entry, so it opens nothing.
        entries.append(makeEntry(substance: "Melatonin", route: .sublingual, timestamp: dayOffset(-8).addingTimeInterval(at9)))

        let orders = [entries, entries.reversed(), entries.sorted { $0.timestamp < $1.timestamp }, entries.sorted { $0.timestamp > $1.timestamp }]
        for order in orders {
            let opens = AdherenceCalculator.scheduleOpens(for: [concerta, melatonin], entries: order, now: suiteNow)
            #expect(opens[ObjectIdentifier(concerta)] == dayOffset(-9))
            #expect(opens[ObjectIdentifier(melatonin)] == dayOffset(-4))
        }
    }

    @Test
    func `A med with a start date keeps it, whatever was logged before`() {
        let item = makeItem(substance: "Concerta", startDate: dayOffset(-3))
        let entries = [makeEntry(substance: "Concerta", timestamp: dayOffset(-9).addingTimeInterval(9 * 3_600))]
        #expect(AdherenceCalculator.scheduleOpens(for: [item], entries: entries, now: suiteNow).isEmpty)
    }

    @Test
    func `Days before a med began add nothing to the scheduled count`() {
        // Started three days ago, taken every day since: 4 of 4, however far back the month reaches.
        let item = makeItem(substance: "Concerta", startDate: dayOffset(-3))
        let entries = (-3 ... 0).map { makeEntry(substance: "Concerta", timestamp: dayOffset($0).addingTimeInterval(9 * 3_600)) }
        let days = (-20 ... 0).map { AdherenceCalculator.adherence(for: dayOffset($0), entries: entries, dailyItems: [item]) }

        #expect(days.reduce(0) { $0 + $1.totalCount } == 4)
        #expect(days.reduce(0) { $0 + $1.takenCount } == 4)
        #expect(days.count { $0.status == .missed } == 0)
    }

    // MARK: - adherence()

    @Test
    func `No daily items returns noData`() {
        let result = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [])
        #expect(result.status == .noData)
        #expect(result.takenCount == 0)
        #expect(result.totalCount == 0)
        #expect(result.items.isEmpty)
    }

    @Test
    func `All items taken returns complete`() throws {
        let items = [makeItem(substance: "Caffeine"), makeItem(substance: "Melatonin")]
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let entries = [
            makeEntry(substance: "Caffeine", timestamp: noon),
            makeEntry(substance: "Melatonin", timestamp: noon),
        ]
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: items)
        #expect(result.status == .complete)
        #expect(result.takenCount == 2)
        #expect(result.totalCount == 2)
    }

    @Test
    func `Some items taken returns partial`() throws {
        let items = [makeItem(substance: "Caffeine"), makeItem(substance: "Melatonin")]
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let entries = [makeEntry(substance: "Caffeine", timestamp: noon)]
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: items)
        #expect(result.status == .partial)
        #expect(result.takenCount == 1)
        #expect(result.totalCount == 2)
    }

    @Test
    func `No items taken returns missed`() {
        let items = [makeItem(substance: "Caffeine")]
        let result = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: items)
        #expect(result.status == .missed)
        #expect(result.takenCount == 0)
        #expect(result.totalCount == 1)
    }

    @Test
    func `Entries from different day not counted`() {
        let items = [makeItem(substance: "Caffeine")]
        let yesterday = dayOffset(-1).addingTimeInterval(3_600 * 12)
        let entries = [makeEntry(substance: "Caffeine", timestamp: yesterday)]
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: items)
        #expect(result.status == .missed)
    }

    @Test
    func `Case-insensitive matching in adherence`() throws {
        let items = [makeItem(substance: "CAFFEINE")]
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let entries = [makeEntry(substance: "caffeine", timestamp: noon)]
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: items)
        #expect(result.status == .complete)
    }

    @Test
    func `Adherence date is set correctly`() {
        let result = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [])
        #expect(calendar.isDate(result.date, inSameDayAs: today))
    }

    // MARK: - Frequency-aware adherence

    @Test
    func `Weekly item not due returns noData for off-days`() {
        let item = makeItem(substance: "Injection", frequency: .weekly, startDate: today)
        // Tomorrow is not a due day
        let result = AdherenceCalculator.adherence(for: dayOffset(1), entries: [], dailyItems: [item])
        #expect(result.status == .noData)
        #expect(result.totalCount == 0)
    }

    @Test
    func `Weekly item due day shows missed when no entry`() {
        let item = makeItem(substance: "Injection", frequency: .weekly, startDate: today)
        let result = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [item])
        #expect(result.status == .missed)
        #expect(result.totalCount == 1)
    }

    @Test
    func `Mixed frequencies: daily + weekly on off-day only checks daily`() throws {
        let daily = makeItem(substance: "Caffeine", frequency: .daily)
        let weekly = makeItem(substance: "Injection", frequency: .weekly, startDate: today)
        // Tomorrow: daily is due, weekly is not
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: dayOffset(1)))
        let entries = [makeEntry(substance: "Caffeine", timestamp: noon)]
        let result = AdherenceCalculator.adherence(for: dayOffset(1), entries: entries, dailyItems: [daily, weekly])
        #expect(result.status == .complete)
        #expect(result.totalCount == 1) // Only the daily item
    }

    @Test
    func `Per-item detail tracks taken/missed`() throws {
        let items = [makeItem(substance: "Caffeine"), makeItem(substance: "Melatonin")]
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let entries = [makeEntry(substance: "Caffeine", timestamp: noon)]
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: items)

        #expect(result.items.count == 2)
        let caffeine = result.items.first { $0.item.substance == "Caffeine" }
        let melatonin = result.items.first { $0.item.substance == "Melatonin" }
        #expect(caffeine?.taken == true)
        #expect(melatonin?.taken == false)
    }

    // MARK: - Multi-time expectations & PRN

    @Test
    func `Multi-time med expects one slot per reminder time`() throws {
        let item = makeItem(substance: "Methylphenidate", reminderTimesMinutes: [480, 780])
        let morning = try #require(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: today))

        let oneDose = AdherenceCalculator.adherence(
            for: today, entries: [makeEntry(substance: "Methylphenidate", timestamp: morning)], dailyItems: [item],
        )
        #expect(oneDose.status == .partial)
        #expect(oneDose.takenCount == 1)
        #expect(oneDose.totalCount == 2)

        let afternoon = try #require(calendar.date(bySettingHour: 13, minute: 5, second: 0, of: today))
        let bothDoses = AdherenceCalculator.adherence(
            for: today,
            entries: [
                makeEntry(substance: "Methylphenidate", timestamp: morning),
                makeEntry(substance: "Methylphenidate", timestamp: afternoon),
            ],
            dailyItems: [item],
        )
        #expect(bothDoses.status == .complete)
        #expect(bothDoses.takenCount == 2)
    }

    @Test
    func `Extra doses beyond expectations do not overcount`() throws {
        let item = makeItem(substance: "Caffeine")
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let entries = (0 ..< 3).map { makeEntry(substance: "Caffeine", timestamp: noon.addingTimeInterval(Double($0) * 3_600)) }
        let result = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: [item])
        #expect(result.status == .complete)
        #expect(result.takenCount == 1)
        #expect(result.totalCount == 1)
    }

    @Test
    func `As-needed items carry no expectation`() {
        let prn = makeItem(substance: "Ibuprofen", isAsNeeded: true)
        let result = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [prn])
        #expect(result.status == .noData)
        #expect(result.totalCount == 0)
    }

    @Test
    func `As-needed items are excluded alongside scheduled ones`() throws {
        let daily = makeItem(substance: "Sertraline")
        let prn = makeItem(substance: "Ibuprofen", isAsNeeded: true)
        let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today))
        let result = AdherenceCalculator.adherence(
            for: today, entries: [makeEntry(substance: "Sertraline", timestamp: noon)], dailyItems: [daily, prn],
        )
        #expect(result.status == .complete)
        #expect(result.totalCount == 1)
        #expect(result.items.count == 1)
    }

    // MARK: - Half-lit days

    @Test
    func `A day scheduled on both sides of noon splits into halves`() {
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        let morningDose = makeEntry(substance: "Testine", timestamp: today.addingTimeInterval(8 * 3_600))
        let day = AdherenceCalculator.adherence(for: today, entries: [morningDose], dailyItems: [item])
        #expect(day.halves?.morning == .complete)
        #expect(day.halves?.evening == .missed)
    }

    @Test
    func `An evening-only miss shades the trailing half`() {
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        let eveningDose = makeEntry(substance: "Testine", timestamp: today.addingTimeInterval(20 * 3_600))
        let day = AdherenceCalculator.adherence(for: today, entries: [eveningDose], dailyItems: [item])
        #expect(day.halves?.morning == .missed)
        #expect(day.halves?.evening == .complete)
    }

    @Test
    func `A morning dose checked off in the afternoon at its slot time stays in the morning`() {
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        // Taken at 8:00, ticked at 15:00 through "Taken at 8:00".
        let morningDose = makeEntry(
            substance: "Testine", timestamp: AdherenceCalculator.slotDate(minutes: 8 * 60, on: today),
        )
        let eveningDose = makeEntry(
            substance: "Testine", timestamp: AdherenceCalculator.slotDate(minutes: 20 * 60, on: today),
        )
        let day = AdherenceCalculator.adherence(for: today, entries: [morningDose, eveningDose], dailyItems: [item])
        #expect(day.halves?.morning == .complete)
        #expect(day.halves?.evening == .complete)
        #expect(day.halves?.mismatchDescription == nil)
    }

    @Test
    func `A morning dose stamped when it was ticked off in the afternoon reads as late`() {
        // By design: the half follows the dose's time, so a dose recorded at
        // 15:00 is an afternoon dose. "Taken at <slot time>" is the way to
        // record one taken on time.
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        let late = makeEntry(substance: "Testine", timestamp: AdherenceCalculator.slotDate(minutes: 15 * 60, on: today))
        let day = AdherenceCalculator.adherence(for: today, entries: [late], dailyItems: [item])
        #expect(day.halves?.morning == .missed)
        #expect(day.halves?.evening == .complete)
    }

    @Test
    func `A noon slot belongs to the evening half, and so does a dose at noon`() {
        let morning = makeItem(substance: "Morningine", reminderTimesMinutes: [8 * 60])
        let noon = makeItem(substance: "Noonine", reminderTimesMinutes: [12 * 60])
        let entries = [
            makeEntry(substance: "Morningine", timestamp: AdherenceCalculator.slotDate(minutes: 8 * 60, on: today)),
            makeEntry(substance: "Noonine", timestamp: AdherenceCalculator.slotDate(minutes: 12 * 60, on: today)),
        ]
        let day = AdherenceCalculator.adherence(for: today, entries: entries, dailyItems: [morning, noon])
        #expect(day.halves == DayAdherence.Halves(morningTaken: 1, morningTotal: 1, eveningTaken: 1, eveningTotal: 1))
    }

    @Test
    func `A dose backdated past midnight belongs to the day it was taken`() {
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        let lastNight = makeEntry(
            substance: "Testine", timestamp: AdherenceCalculator.slotDate(minutes: 20 * 60, on: dayOffset(-1)),
        )
        let yesterday = AdherenceCalculator.adherence(for: dayOffset(-1), entries: [lastNight], dailyItems: [item])
        let todayResult = AdherenceCalculator.adherence(for: today, entries: [lastNight], dailyItems: [item])
        #expect(yesterday.halves?.evening == .complete)
        #expect(todayResult.takenCount == 0)
    }

    @Test(arguments: [
        ("2026-03-08", "America/New_York"), // spring forward: the day is 23 hours
        ("2026-11-01", "America/New_York"), // fall back: the day is 25 hours
        ("2026-03-29", "Europe/Madrid"),
        ("2026-06-15", "Asia/Shanghai"),
    ])
    func `slotDate keeps the wall-clock time on daylight-saving days`(day: String, zone: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let date = try #require(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 15)))
        for minutes in [7 * 60 + 30, 11 * 60 + 59, 12 * 60, 20 * 60] {
            let slot = AdherenceCalculator.slotDate(minutes: minutes, on: date, calendar: calendar)
            let fields = calendar.dateComponents([.day, .hour, .minute], from: slot)
            #expect(fields.day == parts[2])
            #expect(fields.hour == minutes / 60)
            #expect(fields.minute == minutes % 60)
        }
    }

    @Test(arguments: [
        (AdherenceStatus.complete, AdherenceStatus.missed, "Evening dose not logged"),
        (.complete, .partial, "Evening dose not logged"),
        (.missed, .complete, "Morning dose not logged"),
        (.partial, .complete, "Morning dose not logged"),
        (.partial, .missed, "Morning partly logged, evening not logged"),
        (.missed, .partial, "Morning not logged, evening partly logged"),
    ])
    func `A split day says which half went unlogged`(morning: AdherenceStatus, evening: AdherenceStatus, expected: String) {
        let halves = Self.halves(morning: morning, evening: evening)
        #expect(halves.mismatchDescription?.key == expected)
    }

    @Test(arguments: [AdherenceStatus.complete, .partial, .missed])
    func `Matching halves leave the day's own status to speak`(status: AdherenceStatus) {
        #expect(Self.halves(morning: status, evening: status).mismatchDescription == nil)
    }

    /// Halves of two slots each, standing at `morning` and `evening`.
    private static func halves(morning: AdherenceStatus, evening: AdherenceStatus) -> DayAdherence.Halves {
        func taken(_ status: AdherenceStatus) -> Int {
            switch status {
            case .complete: 2
            case .partial: 1
            case .missed, .noData: 0
            }
        }
        return DayAdherence.Halves(
            morningTaken: taken(morning), morningTotal: 2, eveningTaken: taken(evening), eveningTotal: 2,
        )
    }

    @Test
    func `A routine living in one half of the day gets no split`() {
        let item = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 10 * 60])
        let day = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [item])
        #expect(day.halves == nil)
    }

    @Test
    func `A med with no reminder times takes the whole day's split away`() {
        let timed = makeItem(substance: "Testine", reminderTimesMinutes: [8 * 60, 20 * 60])
        let untimed = makeItem(substance: "Otherine")
        let day = AdherenceCalculator.adherence(for: today, entries: [], dailyItems: [timed, untimed])
        #expect(day.halves == nil)
    }

    @Test
    func `A dose logged before a med's start date shows on that day without marking unlogged earlier days missed`() {
        let item = makeItem(substance: "L-Theanine", startDate: today, reminderTimesMinutes: [8 * 60, 20 * 60])
        let twoDaysAgo = dayOffset(-2)
        let entries = [makeEntry(substance: "L-Theanine", timestamp: twoDaysAgo.addingTimeInterval(9 * 3_600))]

        let loggedDay = AdherenceCalculator.adherence(for: twoDaysAgo, entries: entries, dailyItems: [item])
        #expect(loggedDay.status == .partial)
        #expect(loggedDay.takenCount == 1)
        #expect(loggedDay.totalCount == 2)

        let unloggedBetween = AdherenceCalculator.adherence(for: dayOffset(-1), entries: entries, dailyItems: [item])
        #expect(unloggedBetween.status == .noData)
        #expect(unloggedBetween.totalCount == 0)
    }

    @Test
    func `An extra dose on a weekly med's off-day after start date does not make that day scheduled`() {
        let weekly = makeItem(substance: "Injection", frequency: .weekly, startDate: today)
        let tomorrow = dayOffset(1)
        let entries = [makeEntry(substance: "Injection", timestamp: tomorrow.addingTimeInterval(12 * 3_600))]
        let result = AdherenceCalculator.adherence(for: tomorrow, entries: entries, dailyItems: [weekly])
        #expect(result.status == .noData)
        #expect(result.totalCount == 0)
    }
}

@MainActor
@Suite("AdherenceModel")
struct AdherenceModelTests {
    private var calendar: Calendar { Calendar.current }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0, in cal: Calendar? = nil) -> Date {
        let c = cal ?? calendar
        return c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test
    func `weekDays honors firstWeekday and spans month boundaries cleanly`() throws {
        // Dec 1, 2026 is a Tuesday.
        var monCal = Calendar(identifier: .gregorian)
        monCal.firstWeekday = 2 // Monday
        let dec1 = date(2026, 12, 1, in: monCal)
        let monWeek = AdherenceModel.weekDays(containing: dec1, calendar: monCal)
        #expect(monWeek.count == 7)
        #expect(try monCal.dateComponents([.month, .day], from: #require(monWeek.first)) == DateComponents(month: 11, day: 30))
        #expect(try monCal.dateComponents([.month, .day], from: #require(monWeek.last)) == DateComponents(month: 12, day: 6))

        var sunCal = Calendar(identifier: .gregorian)
        sunCal.firstWeekday = 1 // Sunday
        let sunWeek = AdherenceModel.weekDays(containing: dec1, calendar: sunCal)
        #expect(sunWeek.count == 7)
        #expect(try sunCal.dateComponents([.month, .day], from: #require(sunWeek.first)) == DateComponents(month: 11, day: 29))
        #expect(try sunCal.dateComponents([.month, .day], from: #require(sunWeek.last)) == DateComponents(month: 12, day: 5))
    }

    @Test
    func `defaultTimestamp stamps now on today, scheduled time or noon on past days, and respects day boundary`() throws {
        let now = date(2026, 12, 18, hour: 15, minute: 30)
        let today = calendar.journalDay(for: now, boundaryHour: 4)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))

        #expect(AdherenceModel.defaultTimestamp(for: 8 * 60, on: today, now: now, calendar: calendar, boundaryHour: 4) == now)

        let pastTimed = AdherenceModel.defaultTimestamp(for: 8 * 60, on: yesterday, now: now, calendar: calendar, boundaryHour: 4)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: pastTimed)
            == DateComponents(year: 2026, month: 12, day: 17, hour: 8, minute: 0))

        let pastAnytime = AdherenceModel.defaultTimestamp(for: nil, on: yesterday, now: now, calendar: calendar, boundaryHour: 4)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: pastAnytime)
            == DateComponents(year: 2026, month: 12, day: 17, hour: 12, minute: 0))

        // 02:00 slot with 4 AM boundary falls after midnight on the next calendar date (same journal day).
        let pastAfterMidnight = AdherenceModel.defaultTimestamp(for: 2 * 60, on: yesterday, now: now, calendar: calendar, boundaryHour: 4)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: pastAfterMidnight)
            == DateComponents(year: 2026, month: 12, day: 18, hour: 2, minute: 0))
    }

    @Test
    func `defaultTimestamp lands inside a Time Window on past days instead of falling back to noon`() throws {
        let now = date(2026, 12, 26, hour: 9, minute: 30)
        let today = calendar.journalDay(for: now, boundaryHour: 4)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))

        // Window 7:00 AM – 11:00 AM -> midpoint 9:00 AM (inside window, before 11:00 AM cutoff).
        let withStart = AdherenceModel.defaultTimestamp(
            for: nil, windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60,
            on: yesterday, now: now, calendar: calendar, boundaryHour: 4,
        )
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: withStart)
            == DateComponents(year: 2026, month: 12, day: 25, hour: 9, minute: 0))

        // Cutoff-only (Take by 11:00 AM) -> 10:00 AM (1 hour before cutoff).
        let cutoffOnly = AdherenceModel.defaultTimestamp(
            for: nil, windowStartMinutes: nil, cutoffMinutes: 11 * 60,
            on: yesterday, now: now, calendar: calendar, boundaryHour: 4,
        )
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: cutoffOnly)
            == DateComponents(year: 2026, month: 12, day: 25, hour: 10, minute: 0))

        // Overnight window 22:00 – 01:00 on a 4 AM journal day -> midpoint 23:30 on Dec 25.
        let overnight = AdherenceModel.defaultTimestamp(
            for: nil, windowStartMinutes: 22 * 60, cutoffMinutes: 1 * 60,
            on: yesterday, now: now, calendar: calendar, boundaryHour: 4,
        )
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: overnight)
            == DateComponents(year: 2026, month: 12, day: 25, hour: 23, minute: 30))

        // Convenience slot overload picks up window bounds directly from AdherenceDaySlot.
        let med = DailyDoseItem(
            substance: "Levothyroxine", amount: 50, unit: "µg", route: .oral,
            windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60,
        )
        let slot = AdherenceDaySlot(
            med: DailyMedSnapshot(med), itemID: med.persistentModelID,
            slotMinutes: nil, slotIndex: 0, slotCount: 1,
            state: .pending, satisfyingEntryID: nil, loggedTimestamp: nil, isScheduledOnDay: true,
            windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60,
        )
        let fromSlot = AdherenceModel.defaultTimestamp(for: slot, on: yesterday, now: now, calendar: calendar, boundaryHour: 4)
        #expect(fromSlot == withStart)
    }

    @Test
    func `daySnapshot assigns medSlotMinutes first, nearest slot second, and honors skipped occurrences`() {
        let day = calendar.startOfDay(for: date(2026, 12, 16))
        let item = DailyDoseItem(
            substance: "L-Theanine", amount: 200, unit: "mg", route: .oral,
            startDate: calendar.startOfDay(for: date(2026, 12, 1)),
            reminderTimesMinutes: [8 * 60, 14 * 60, 21 * 60],
        )
        // Logged at 19:00 but explicitly tagged for the 08:00 slot.
        let morningTagged = DoseEntry(
            substance: "L-Theanine", amount: 200, unit: "mg", route: .oral,
            timestamp: date(2026, 12, 16, hour: 19, minute: 0),
            medSlotMinutes: 8 * 60,
        )
        // 14:00 slot was explicitly skipped.
        let skipped = RoutineOccurrence(
            substance: "L-Theanine", route: .oral, dueDay: day, slotMinutes: 14 * 60,
        )
        skipped.state = .skipped
        // Untagged dose at 15:00 should skip the skipped 14:00 slot and claim 21:00.
        let untagged = DoseEntry(
            substance: "L-Theanine", amount: 200, unit: "mg", route: .oral,
            timestamp: date(2026, 12, 16, hour: 15, minute: 0),
        )

        let snap = AdherenceModel.daySnapshot(
            for: day,
            dayEntries: [morningTagged, untagged],
            dailyItems: [item],
            occurrences: [skipped],
            calendar: calendar,
            boundaryHour: 4,
        )

        #expect(snap.slots.count == 3)
        #expect(snap.slots[0].slotMinutes == 8 * 60)
        #expect(snap.slots[0].state == MyMedsCard.SlotState.taken)
        #expect(snap.slots[0].satisfyingEntryID == morningTagged.id)
        #expect(snap.slots[1].slotMinutes == 14 * 60)
        #expect(snap.slots[1].state == MyMedsCard.SlotState.skipped)
        #expect(snap.slots[2].slotMinutes == 21 * 60)
        #expect(snap.slots[2].state == MyMedsCard.SlotState.taken)
        #expect(snap.slots[2].satisfyingEntryID == untagged.id)
        #expect(snap.takenCount == 2)
        #expect(snap.totalCount == 3)
        #expect(!snap.isPreStartOnly)
    }

    @Test
    func `daySnapshot exposes pre-start backfill rows without counting unlogged meds as missed`() {
        let start = calendar.startOfDay(for: date(2026, 12, 10))
        let beforeStart = calendar.startOfDay(for: date(2026, 12, 8))
        let medA = DailyDoseItem(
            substance: "Lamotrigine", amount: 100, unit: "mg", route: .oral,
            sortOrder: 0, startDate: start, reminderTimesMinutes: [8 * 60],
        )
        let medB = DailyDoseItem(
            substance: "Magnesium", amount: 300, unit: "mg", route: .oral,
            sortOrder: 1, startDate: start, isQuiet: true,
        )

        let emptyBefore = AdherenceModel.daySnapshot(
            for: beforeStart, dayEntries: [], dailyItems: [medA, medB], occurrences: [], calendar: calendar,
        )
        #expect(emptyBefore.isPreStartOnly)
        #expect(emptyBefore.slots.count == 2)
        #expect(emptyBefore.slots.allSatisfy { !$0.isScheduledOnDay && $0.state == MyMedsCard.SlotState.pending })
        #expect(emptyBefore.takenCount == 0)
        #expect(emptyBefore.totalCount == 0)

        let backfilledDose = DoseEntry(
            substance: "Lamotrigine", amount: 100, unit: "mg", route: .oral,
            timestamp: date(2026, 12, 8, hour: 8, minute: 0), medSlotMinutes: 8 * 60,
        )
        let partialBefore = AdherenceModel.daySnapshot(
            for: beforeStart, dayEntries: [backfilledDose], dailyItems: [medA, medB], occurrences: [], calendar: calendar,
        )
        #expect(partialBefore.isPreStartOnly)
        #expect(partialBefore.takenCount == 1)
        #expect(partialBefore.totalCount == 1)
        #expect(partialBefore.slots.first(where: { $0.med.substance == "Lamotrigine" })?.taken == true)
        #expect(partialBefore.slots.first(where: { $0.med.substance == "Magnesium" })?.taken == false)
    }

    @Test
    func `recompute populates month-straddling week strip days in adherenceByDay`() {
        let model = AdherenceModel()
        let start = calendar.startOfDay(for: date(2026, 11, 1))
        let med = DailyDoseItem(
            substance: "Caffeine", amount: 90, unit: "mg", route: .oral,
            startDate: start, reminderTimesMinutes: [8 * 60],
        )
        let nov30 = calendar.startOfDay(for: date(2026, 11, 30))
        let dec1 = calendar.startOfDay(for: date(2026, 12, 1))
        let entry = DoseEntry(
            substance: "Caffeine", amount: 90, unit: "mg", route: .oral,
            timestamp: date(2026, 11, 30, hour: 8, minute: 0),
        )

        model.recompute(
            entries: [entry], dailyItems: [med], occurrences: [],
            displayedMonth: dec1, weekAnchor: dec1, selectedDay: dec1,
        )

        #expect(model.adherenceByDay[nov30]?.status == .complete)
        #expect(model.adherenceByDay[dec1]?.status == .missed)
    }

    @Test
    func `toggleMonthExpanded and stepPeriod clamp to today and snap collapsed week back to selectedDay`() {
        let now = date(2026, 12, 18, hour: 12, minute: 0)
        let today = calendar.journalDay(for: now)
        let dec10 = calendar.startOfDay(for: date(2026, 12, 10))
        let model = AdherenceModel(now: now)

        model.selectDay(dec10, now: now)
        #expect(model.selectedDay == dec10)

        model.toggleMonthExpanded()
        #expect(model.monthExpanded)
        model.stepPeriod(by: -1, now: now)
        #expect(calendar.component(.month, from: model.displayedMonth) == 11)

        // Stepping forward past current month clamps to December 2026.
        model.stepPeriod(by: 5, now: now)
        #expect(calendar.component(.month, from: model.displayedMonth) == 12)

        // Collapsing snaps weekAnchor and displayedMonth back onto selectedDay.
        model.stepPeriod(by: -1, now: now)
        model.toggleMonthExpanded()
        #expect(!model.monthExpanded)
        #expect(model.weekAnchor == dec10)
        #expect(calendar.component(.month, from: model.displayedMonth) == 12)

        // Stepping forward in week mode never passes today.
        model.stepPeriod(by: 10, now: now)
        #expect(model.weekAnchor == today)

        // Expanding while paged to an earlier week keeps that paged month instead
        // of snapping back to selectedDay's month.
        model.selectDay(today, now: now)
        model.stepPeriod(by: -3, now: now) // late November
        #expect(calendar.component(.month, from: model.displayedMonth) == 11)
        model.toggleMonthExpanded()
        #expect(model.monthExpanded)
        #expect(calendar.component(.month, from: model.displayedMonth) == 11)
    }

    @Test
    func `daySnapshot hides unstarted meds on scheduled days and matches AdherenceCalculator on off-cycle days`() {
        let dec1 = calendar.startOfDay(for: date(2026, 12, 1))
        let dec8 = calendar.startOfDay(for: date(2026, 12, 8))
        let dec15 = calendar.startOfDay(for: date(2026, 12, 15))
        let activeMed = DailyDoseItem(
            substance: "Lamotrigine", amount: 100, unit: "mg", route: .oral,
            sortOrder: 0, startDate: dec1, reminderTimesMinutes: [8 * 60],
        )
        let futureMed = DailyDoseItem(
            substance: "Magnesium", amount: 300, unit: "mg", route: .oral,
            sortOrder: 1, startDate: dec15, isQuiet: true,
        )

        let mixed = AdherenceModel.daySnapshot(
            for: dec8, dayEntries: [], dailyItems: [activeMed, futureMed], occurrences: [], calendar: calendar,
        )
        #expect(!mixed.isPreStartOnly)
        #expect(mixed.slots.map(\.med.substance) == ["Lamotrigine"])
        #expect(mixed.totalCount == 1)

        // Off-cycle weekly med after startDate with an extra dose stays excluded from adherence totals.
        let weekly = DailyDoseItem(
            substance: "Injection", amount: 10, unit: "mg", route: .intramuscular,
            frequency: .weekly, startDate: dec1,
        )
        let offDay = calendar.startOfDay(for: date(2026, 12, 3))
        let extraDose = DoseEntry(
            substance: "Injection", amount: 10, unit: "mg", route: .intramuscular,
            timestamp: date(2026, 12, 3, hour: 12, minute: 0),
        )
        let offSnap = AdherenceModel.daySnapshot(
            for: offDay, dayEntries: [extraDose], dailyItems: [weekly], occurrences: [], calendar: calendar,
        )
        let calcDay = AdherenceCalculator.adherence(for: offDay, entries: [extraDose], dailyItems: [weekly], calendar: calendar)
        #expect(offSnap.totalCount == calcDay.totalCount)
        #expect(offSnap.takenCount == calcDay.takenCount)
    }

    @Test
    func `AdherenceDaySlot isDueNow and isLate respect today, anytime, and the 4 AM day boundary`() {
        let med = DailyDoseItem(substance: "Caffeine", amount: 90, unit: "mg", route: .oral, reminderTimesMinutes: [8 * 60])
        let slot = AdherenceDaySlot(
            med: DailyMedSnapshot(med), itemID: med.persistentModelID,
            slotMinutes: 8 * 60, slotIndex: 0, slotCount: 1,
            state: .pending, satisfyingEntryID: nil, loggedTimestamp: nil, isScheduledOnDay: true,
        )
        // Before 8:00 AM -> not due, not late.
        #expect(!slot.isDueNow(isToday: true, nowMinutes: 7 * 60 + 30, boundaryHour: 4))
        #expect(!slot.isLate(isToday: true, nowMinutes: 7 * 60 + 30, boundaryHour: 4))
        // At 8:30 AM -> due, not yet >60m late.
        #expect(slot.isDueNow(isToday: true, nowMinutes: 8 * 60 + 30, boundaryHour: 4))
        #expect(!slot.isLate(isToday: true, nowMinutes: 8 * 60 + 30, boundaryHour: 4))
        // At 9:05 AM -> due and late; on a past day -> neither prompts.
        #expect(slot.isLate(isToday: true, nowMinutes: 9 * 60 + 5, boundaryHour: 4))
        #expect(!slot.isLate(isToday: false, nowMinutes: 9 * 60 + 5, boundaryHour: 4))
        #expect(!slot.isDueNow(isToday: false, nowMinutes: 9 * 60 + 5, boundaryHour: 4))

        // Post-midnight 01:00 slot with 4 AM boundary sits at minute 1500.
        let lateNight = AdherenceDaySlot(
            med: DailyMedSnapshot(med), itemID: med.persistentModelID,
            slotMinutes: 1 * 60, slotIndex: 0, slotCount: 1,
            state: .pending, satisfyingEntryID: nil, loggedTimestamp: nil, isScheduledOnDay: true,
        )
        #expect(!lateNight.isDueNow(isToday: true, nowMinutes: 23 * 60, boundaryHour: 4))
        #expect(lateNight.isDueNow(isToday: true, nowMinutes: 25 * 60 + 10, boundaryHour: 4))
    }

    @Test
    func `mayLog skips interaction blocking on past days and AppNavigator openAdherence deduplicates routes`() throws {
        let now = date(2026, 12, 18, hour: 12, minute: 0)
        let today = calendar.journalDay(for: now)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let model = AdherenceModel(now: now)
        let med = DailyDoseItem(substance: "Tramadol", amount: 50, unit: "mg", route: .oral)
        let slot = AdherenceDaySlot(
            med: DailyMedSnapshot(med), itemID: med.persistentModelID,
            slotMinutes: 8 * 60, slotIndex: 0, slotCount: 1,
            state: .pending, satisfyingEntryID: nil, loggedTimestamp: nil, isScheduledOnDay: true,
        )
        let recentMAOI = DoseEntry(substance: "Phenelzine", amount: 15, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-600))
        #expect(model.mayLog(slots: [slot], on: yesterday, at: nil, against: [recentMAOI], now: now))

        let nav = AppNavigator(selectedTab: .journal, paths: [.insights: [.insight(.usage)]])
        nav.openAdherence(on: yesterday)
        #expect(nav.pendingAdherenceDay == yesterday)
        #expect(nav.selectedTab == .insights)
        #expect(nav.path(for: .insights) == [.insight(.adherence)])

        // Calling again does not push a duplicate Adherence view; it bumps recordReopenings.
        let beforeReopen = nav.recordReopenings[.insights, default: 0]
        nav.openAdherence(on: yesterday)
        #expect(nav.path(for: .insights) == [.insight(.adherence)])
        #expect(nav.recordReopenings[.insights, default: 0] == beforeReopen + 1)
    }
}
