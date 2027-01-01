import Foundation
import Testing
@testable import Piru

extension UsageAnalyticsTests {
    @MainActor
    @Suite("Windows, periods and buckets")
    struct PeriodTests {
        // MARK: - Windowing

        @Test
        func `A fixed range ends now and is exactly its own length`() {
            let now = date(2_026, 6, 15)
            let result = UsageAnalytics.bounds(for: .thirtyDays, entries: [], now: now)
            #expect(result.end == now)
            #expect(result.lengthDays == 30)
            #expect(result.start == now.addingTimeInterval(-30 * 86_400))
            #expect(result.hasPreviousPeriod)
        }

        @Test
        func `All spans the first entry to now and has no previous period`() {
            let now = date(2_026, 6, 15)
            let first = date(2_026, 5, 16)
            let result = UsageAnalytics.bounds(
                for: .all,
                entries: [snapshot(at: first), snapshot(at: date(2_026, 6, 1))],
                now: now,
            )
            #expect(result.start == first)
            #expect(result.end == now)
            #expect(abs(result.lengthDays - 30) < 0.001)
            #expect(!result.hasPreviousPeriod)
        }

        // MARK: - Period over period

        @Test
        func `Period-over-period delta compares the window to the one before it`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            // 3 entries this week, 2 the week before.
            let all = [
                snapshot(at: now.addingTimeInterval(-1 * 86_400)),
                snapshot(at: now.addingTimeInterval(-2 * 86_400)),
                snapshot(at: now.addingTimeInterval(-3 * 86_400)),
                snapshot(at: now.addingTimeInterval(-9 * 86_400)),
                snapshot(at: now.addingTimeInterval(-11 * 86_400)),
                // Two weeks back — outside both windows.
                snapshot(at: now.addingTimeInterval(-20 * 86_400)),
            ]
            let inRange = all.filter { $0.timestamp >= window.start }
            let overview = UsageAnalytics.overview(all: all, inRange: inRange, bounds: window, calendar: utc)

            #expect(overview.entryCount == 3)
            #expect(overview.previousEntryCount == 2)
            #expect(overview.percentChange == 0.5)
        }

        @Test
        func `An empty previous period yields no percentage rather than an infinite one`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            let all = [snapshot(at: now.addingTimeInterval(-1 * 86_400))]
            let overview = UsageAnalytics.overview(all: all, inRange: all, bounds: window, calendar: utc)

            #expect(overview.previousEntryCount == 0)
            #expect(overview.percentChange == nil)
        }

        @Test
        func `All has no previous period so no comparison is offered`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-30 * 86_400), now, previous: false)
            let all = [snapshot(at: now.addingTimeInterval(-1 * 86_400))]
            let overview = UsageAnalytics.overview(all: all, inRange: all, bounds: window, calendar: utc)

            #expect(overview.previousEntryCount == nil)
            #expect(overview.percentChange == nil)
        }

        @Test
        func `New substances are the ones whose first-ever dose falls in the window`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            let all = [
                // Substance 0 debuted long ago and is still in use — not new.
                snapshot(substance: 0, at: now.addingTimeInterval(-40 * 86_400)),
                snapshot(substance: 0, at: now.addingTimeInterval(-2 * 86_400)),
                // Substance 1 appears for the first time inside the window — new.
                snapshot(substance: 1, at: now.addingTimeInterval(-3 * 86_400)),
            ]
            let inRange = all.filter { $0.timestamp >= window.start }
            let overview = UsageAnalytics.overview(all: all, inRange: inRange, bounds: window, calendar: utc)

            #expect(overview.uniqueSubstances == 2)
            #expect(overview.newSubstances == 1)
        }

        /// A new product of a substance already in the journal is not a new substance, and the
        /// two rows count as one.
        @Test
        func `Products of one molecule count as one substance`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            let all = [
                // Ritalin since long ago; Concerta, the same molecule, first logged this week.
                UsageEntrySnapshot(substanceIndex: 1, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: now.addingTimeInterval(-40 * 86_400)),
                UsageEntrySnapshot(substanceIndex: 1, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: now.addingTimeInterval(-2 * 86_400)),
                UsageEntrySnapshot(substanceIndex: 0, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: now.addingTimeInterval(-86_400)),
            ]
            let inRange = all.filter { $0.timestamp >= window.start }
            let overview = UsageAnalytics.overview(all: all, inRange: inRange, bounds: window, calendar: utc)

            #expect(overview.uniqueSubstances == 1)
            #expect(overview.newSubstances == 0)
        }

        @Test
        func `Dose intensity counts only entries that landed on a ladder`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            let all = [
                snapshot(level: 2, at: now.addingTimeInterval(-1 * 86_400)), // light
                snapshot(level: 3, at: now.addingTimeInterval(-2 * 86_400)), // common
                snapshot(level: 5, at: now.addingTimeInterval(-3 * 86_400)), // heavy
                snapshot(level: nil, at: now.addingTimeInterval(-4 * 86_400)), // unplaceable
                snapshot(level: nil, at: now.addingTimeInterval(-5 * 86_400)),
            ]
            let overview = UsageAnalytics.overview(all: all, inRange: all, bounds: window, calendar: utc)

            #expect(overview.entryCount == 5)
            #expect(overview.doseResolvedCount == 3)
            #expect(overview.commonOrAboveCount == 2)
            #expect(overview.heavyCount == 1)
            // 2 of 3 *resolved* entries, not 2 of 5 logged ones.
            #expect(overview.doseIntensity == 2.0 / 3.0)
        }

        @Test
        func `Dose intensity is absent, not zero, when nothing could be placed`() {
            let now = date(2_026, 6, 15)
            let window = bounds(now.addingTimeInterval(-7 * 86_400), now)
            let all = [snapshot(level: nil, at: now.addingTimeInterval(-1 * 86_400))]
            let overview = UsageAnalytics.overview(all: all, inRange: all, bounds: window, calendar: utc)

            #expect(overview.doseIntensity == nil)
        }

        @Test
        func `The window count splits the window into equal buckets`() {
            let start = date(2_026, 6, 1, 0)
            let end = date(2_026, 6, 8, 0)
            let window = bounds(start, end)
            // One entry per day for seven days → one per bucket.
            let stamps = (0 ..< 7).map { start.addingTimeInterval(Double($0) * 86_400 + 3_600) }

            #expect(UsageAnalytics.windowCount(stamps, bounds: window).buckets == [1, 1, 1, 1, 1, 1, 1])
        }

        @Test
        func `Per day divides by the days the journal covers, not the whole range`() {
            // A journal that began a week ago: 28 entries, four a day.
            let now = date(2_026, 6, 15, 12)
            let first = now.addingTimeInterval(-7 * 86_400)
            let stamps = (0 ..< 28).map { first.addingTimeInterval(Double($0) * 6 * 3_600) }

            // The same four a day on every range, All included.
            for range in UsageTimeRange.allCases {
                let count = UsageAnalytics.windowCount(stamps, range: range, now: now, calendar: utc, boundaryHour: 0)
                #expect(count.entryCount == 28)
                #expect(count.averagePerDay == 4)
            }
        }

        @Test
        func `Per day divides by the range once the journal is older than it`() {
            let now = date(2_026, 6, 15, 12)
            // One entry a day for 100 days: 30 of them fall in the 30-day range.
            let stamps = (0 ..< 100).map { now.addingTimeInterval(-Double($0) * 86_400 - 3_600) }
            let count = UsageAnalytics.windowCount(stamps, range: .thirtyDays, now: now, calendar: utc, boundaryHour: 0)

            #expect(count.entryCount == 30)
            #expect(count.averagePerDay == 1)
        }

        @Test
        func `A substance filter leaves per day on the journal's days`() {
            // The journal began 20 days ago; the filtered substance was logged twice, yesterday.
            let now = date(2_026, 6, 15, 12)
            let filtered = [snapshot(at: now.addingTimeInterval(-86_400)), snapshot(at: now.addingTimeInterval(-80_000))]
            let result = UsageAnalytics.compute(
                entries: filtered, substances: [], range: .thirtyDays, calendar: utc, now: now,
                journalStart: now.addingTimeInterval(-20 * 86_400),
            )

            #expect(result.overview.averagePerDay == 0.1)
        }

        @Test
        func `A rate above zero never reads as zero`() {
            #expect(UsageAnalytics.rateText(0) == "0")
            #expect(UsageAnalytics.rateText(0.02) == "<" + 0.1.formatted(.number.precision(.fractionLength(1))))
            #expect(UsageAnalytics.rateText(0.06) == 0.1.formatted(.number.precision(.fractionLength(1))))
            #expect(UsageAnalytics.rateText(4) == "4")
        }

        @Test
        func `An entry at the very end of the window lands in the last bucket`() {
            let start = date(2_026, 6, 1, 0)
            let end = date(2_026, 6, 8, 0)
            let window = bounds(start, end)

            #expect(UsageAnalytics.windowCount([end], bounds: window).buckets == [0, 0, 0, 0, 0, 0, 1])
            #expect(UsageAnalytics.windowCount([start], bounds: window).buckets == [1, 0, 0, 0, 0, 0, 0])
        }

        @Test
        func `The window count leaves out entries past now and before the window`() {
            let now = date(2_026, 6, 15, 9, 41)
            let stamps = [
                now.addingTimeInterval(-31 * 86_400), // before a 30-day window
                now.addingTimeInterval(-29 * 86_400),
                now.addingTimeInterval(-3_600),
                now.addingTimeInterval(1_140), // 10:00, later than now
            ]
            let count = UsageAnalytics.windowCount(stamps, range: .thirtyDays, now: now, calendar: utc, boundaryHour: 0)

            #expect(count.entryCount == 2)
            // 30 days ending at 09:41 touch 31 calendar days.
            #expect(count.buckets.count == 31)
            #expect(count.buckets.reduce(0, +) == 2)
            #expect(count.averagePerDay == 2.0 / 30)
        }

        /// The Insights card's bars are journal days: at 10:00, a dose at 23:00
        /// yesterday and one at 08:00 today are two bars, and with a 4 AM day start
        /// a 02:00 dose belongs to the evening before it.
        @Test
        func `The Insights card buckets by journal day`() throws {
            let now = date(2_026, 6, 15, 10)
            let stamps = [date(2_026, 6, 14, 23), date(2_026, 6, 15, 8), date(2_026, 6, 14, 2)]
            let count = UsageAnalytics.windowCount(stamps, range: .thirtyDays, now: now, calendar: utc, boundaryHour: 4)
            #expect(count.entryCount == 3)
            let today = try #require(count.buckets.last)
            #expect(today == 1)
            #expect(count.buckets[count.buckets.count - 2] == 1)
            #expect(count.buckets[count.buckets.count - 3] == 1)
            #expect(count.buckets.reduce(0, +) == 3)
        }

        @Test
        func `The Insights card and the Usage screen count the same entries`() {
            let now = date(2_026, 6, 15, 9, 41)
            let entries = (0 ..< 40).map { snapshot(at: now.addingTimeInterval(Double($0) * -86_400 * 0.9 + 1_800)) }
            let screen = UsageAnalytics.compute(
                entries: entries, substances: [UsageSubstanceRef(name: "A", displayName: "A", categoryIndex: 0)],
                range: UsageTimeRange.opening, calendar: utc, now: now,
            )
            let card = UsageAnalytics.windowCount(entries.map(\.timestamp), range: UsageTimeRange.opening, now: now, calendar: utc)

            #expect(card.entryCount == screen.overview.entryCount)
            #expect(card.averagePerDay == screen.overview.averagePerDay)
        }

        // MARK: - Bucketing

        @Test
        func `Daily bucketing emits one bucket per day, inclusive of both ends`() {
            let window = bounds(date(2_026, 6, 1, 9), date(2_026, 6, 5, 9))
            let starts = UsageAnalytics.bucketStarts(bounds: window, weekly: false, calendar: utc)

            #expect(starts.count == 5)
            #expect(starts.first == utc.sessionDayStart(for: date(2_026, 6, 1, 9)))
            #expect(starts.last == utc.sessionDayStart(for: date(2_026, 6, 5, 9)))
        }

        @Test
        func `Weekly bucketing snaps to week starts`() {
            // 2026-06-01 is a Monday and 2026-06-20 a Saturday; with firstWeekday =
            // Sunday that is the weeks beginning 05-31, 06-07 and 06-14.
            let window = bounds(date(2_026, 6, 1, 9), date(2_026, 6, 20, 9))
            let starts = UsageAnalytics.bucketStarts(bounds: window, weekly: true, calendar: utc)

            #expect(starts == [date(2_026, 5, 31, 0), date(2_026, 6, 7, 0), date(2_026, 6, 14, 0)])
            for start in starts {
                #expect(utc.component(.weekday, from: start) == utc.firstWeekday)
            }
        }

        @Test
        func `A timestamp resolves to the last bucket that started before it`() {
            let starts = [date(2_026, 6, 1, 0), date(2_026, 6, 8, 0), date(2_026, 6, 15, 0)]

            #expect(UsageAnalytics.bucket(for: date(2_026, 6, 10), in: starts) == starts[1])
            #expect(UsageAnalytics.bucket(for: date(2_026, 6, 8, 0), in: starts) == starts[1])
            #expect(UsageAnalytics.bucket(for: date(2_026, 6, 20), in: starts) == starts[2])
            // Before the first bucket, clamp forward rather than dropping the entry.
            #expect(UsageAnalytics.bucket(for: date(2_026, 5, 1), in: starts) == starts[0])
            #expect(UsageAnalytics.bucket(for: date(2_026, 6, 1), in: []) == nil)
        }
    }
}
