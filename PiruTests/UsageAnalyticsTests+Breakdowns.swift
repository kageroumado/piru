import Foundation
import Testing
@testable import Piru

extension UsageAnalyticsTests {
    @MainActor
    @Suite("Co-use, routes, heatmap and weekdays")
    struct BreakdownTests {
        // MARK: - Co-occurrence

        @Test
        func `Co-use pairs count the days two substances share`() {
            let entries = [
                // Day 1: A, B, C — three pairs.
                snapshot(substance: 0, at: date(2_026, 6, 1, 10)),
                snapshot(substance: 1, at: date(2_026, 6, 1, 11)),
                snapshot(substance: 2, at: date(2_026, 6, 1, 12)),
                // Day 2: A, B.
                snapshot(substance: 0, at: date(2_026, 6, 2, 10)),
                snapshot(substance: 1, at: date(2_026, 6, 2, 11)),
                // Day 3: A only.
                snapshot(substance: 0, at: date(2_026, 6, 3, 10)),
            ]
            let pairs = UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc))

            // A+B twice; A+C and B+C once each, which is below the threshold.
            #expect(pairs.count == 1)
            #expect(pairs[0].firstIndex == 0)
            #expect(pairs[0].secondIndex == 1)
            #expect(pairs[0].days == 2)
            // A on three days, B on two, together on two → union of three.
            #expect(pairs[0].unionDays == 3)
            #expect(abs(pairs[0].overlap - 2.0 / 3.0) < 0.0001)
        }

        @Test
        func `Two doses of the same substance on one day are not a pair`() {
            let entries = [
                snapshot(substance: 0, at: date(2_026, 6, 1, 10)),
                snapshot(substance: 0, at: date(2_026, 6, 1, 18)),
                snapshot(substance: 0, at: date(2_026, 6, 2, 10)),
                snapshot(substance: 0, at: date(2_026, 6, 2, 18)),
            ]
            #expect(UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc)).isEmpty)
        }

        /// Concerta in the morning and a Ritalin booster are one drug, methylphenidate: their rows
        /// never pair, and together they make one methylphenidate pair with a different substance.
        @Test
        func `Two products of one molecule are not a pair`() throws {
            let concerta = 0, ritalin = 1, caffeine = 2
            let entries = (1 ... 3).flatMap { day in
                [
                    UsageEntrySnapshot(substanceIndex: concerta, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, day, 8)),
                    UsageEntrySnapshot(substanceIndex: ritalin, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, day, 14)),
                    UsageEntrySnapshot(substanceIndex: caffeine, moleculeIndex: 1, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, day, 9)),
                ]
            }
            let pairs = UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc))
            try #require(pairs.count == 1)
            let pair = pairs[0]
            #expect(pair.firstIndex == concerta)
            #expect(pair.secondIndex == caffeine)
            #expect(pair.days == 3)
            #expect(pair.firstSpansRows)
            #expect(!pair.secondSpansRows)
        }

        /// Concerta with Adderall one day and Ritalin with Adderall the next are two
        /// days of one methylphenidate-and-amphetamine pair, enough to surface.
        @Test
        func `Products of one molecule add their days to one pair`() throws {
            let concerta = 0, ritalin = 1, adderall = 2
            let entries = [
                UsageEntrySnapshot(substanceIndex: concerta, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, 1, 8)),
                UsageEntrySnapshot(substanceIndex: adderall, moleculeIndex: 1, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, 1, 9)),
                UsageEntrySnapshot(substanceIndex: ritalin, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, 2, 8)),
                UsageEntrySnapshot(substanceIndex: adderall, moleculeIndex: 1, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, 2, 9)),
                UsageEntrySnapshot(substanceIndex: ritalin, moleculeIndex: 0, categoryIndex: 0, routeIndex: 0, doseLevelIndex: nil, timestamp: date(2_026, 6, 3, 8)),
            ]
            let pairs = UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc))
            try #require(pairs.count == 1)
            let pair = pairs[0]
            // Ritalin is the molecule's most-logged row; the pair names it by its molecule.
            #expect(pair.firstIndex == ritalin)
            #expect(pair.secondIndex == adderall)
            #expect(pair.days == 2)
            #expect(pair.unionDays == 3)
            #expect(pair.firstSpansRows)
        }

        @Test
        func `A single shared day is a coincidence and is not shown`() {
            let entries = [
                snapshot(substance: 0, at: date(2_026, 6, 1, 10)),
                snapshot(substance: 1, at: date(2_026, 6, 1, 11)),
            ]
            #expect(UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc)).isEmpty)
        }

        @Test
        func `Pairs are capped and ranked by shared days`() {
            var entries: [UsageEntrySnapshot] = []
            // Eight substances every day for four days = 28 pairs, all above the
            // threshold; only the cap's worth should come back.
            for day in 1 ... 4 {
                for substance in 0 ..< 8 {
                    entries.append(snapshot(substance: substance, at: date(2_026, 6, day, 10 + substance)))
                }
            }
            let pairs = UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc))

            #expect(pairs.count == UsageAnalytics.maximumCoUsePairs)
            #expect(pairs.allSatisfy { $0.days == 4 })
        }

        @Test
        func `A late-night dose pairs with the evening it belongs to`() {
            // 02:00 rolls into the previous session day, so this is one night out,
            // not two separate days with no overlap.
            let entries = [
                snapshot(substance: 0, at: date(2_026, 6, 1, 22)),
                snapshot(substance: 1, at: date(2_026, 6, 2, 2)),
                snapshot(substance: 0, at: date(2_026, 6, 8, 22)),
                snapshot(substance: 1, at: date(2_026, 6, 9, 2)),
            ]
            let pairs = UsageAnalytics.coUsePairs(dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc))

            #expect(pairs.count == 1)
            #expect(pairs[0].days == 2)
        }

        // MARK: - Routes

        @Test
        func `One route is not a color breakdown`() {
            let entries = (1 ... 3).map { snapshot(route: 0, at: date(2_026, 6, $0, 9)) }
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: [(substanceIndex: 0, count: 3)])

            #expect(breakdown.distinctRoutes == [0])
            #expect(!breakdown.routesAreMeaningful)
        }

        @Test
        func `Two routes split a substance's bar, most-used first`() {
            let entries = [
                snapshot(route: 0, at: date(2_026, 6, 1, 9)),
                snapshot(route: 0, at: date(2_026, 6, 2, 9)),
                snapshot(route: 3, at: date(2_026, 6, 3, 9)),
            ]
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: [(substanceIndex: 0, count: 3)])

            #expect(breakdown.routesAreMeaningful)
            #expect(breakdown.rows.count == 1)
            #expect(breakdown.rows[0].total == 3)
            #expect(breakdown.rows[0].byRoute.map(\.routeIndex) == [0, 3])
            #expect(breakdown.rows[0].byRoute.map(\.count) == [2, 1])
        }

        @Test
        func `Common-dose totals sum per substance and split by route`() throws {
            // Two oral doses at 1.0 and 2.0 common each, one rectal at 0.5.
            let entries = [
                snapshot(route: 0, commonDoses: 1.0, at: date(2_026, 6, 1, 9)),
                snapshot(route: 0, commonDoses: 2.0, at: date(2_026, 6, 2, 9)),
                snapshot(route: 3, commonDoses: 0.5, at: date(2_026, 6, 3, 9)),
            ]
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: [(substanceIndex: 0, count: 3)])
            let row = try #require(breakdown.rows.first)

            #expect(row.commonTotal == 3.5)
            // Route 0 carries 3.0 of it, route 3 the remaining 0.5.
            #expect(row.byRoute.first { $0.routeIndex == 0 }?.common == 3.0)
            #expect(row.byRoute.first { $0.routeIndex == 3 }?.common == 0.5)
        }

        @Test
        func `A substance with no common-dose data has a nil total, not zero`() throws {
            // Logged, but nothing resolved to a common-dose value.
            let entries = (1 ... 3).map { snapshot(route: 0, at: date(2_026, 6, $0, 9)) }
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: [(substanceIndex: 0, count: 3)])
            let row = try #require(breakdown.rows.first)

            #expect(row.total == 3)
            #expect(row.commonTotal == nil)
        }

        @Test
        func `The ranking keeps every substance, not a top-N slice`() {
            // Twelve substances, one entry each — more than the view's row cap. The
            // compute must return all so the view can re-rank by common-dose units.
            let entries = (0 ..< 12).map { snapshot(substance: $0, at: date(2_026, 6, 1, 9 + $0)) }
            let ranking = (0 ..< 12).map { (substanceIndex: $0, count: 1) }
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: ranking)

            #expect(breakdown.rows.count == 12)
        }

        @Test
        func `Under common doses a substance without one stays in Most logged, below the weighed ones`() {
            // Twelve weighed substances fill the row cap; substance 12, logged most
            // often, has no common dose.
            var entries = (0 ..< 12).map { snapshot(substance: $0, commonDoses: Double(12 - $0), at: date(2_026, 6, 1, 9)) }
            entries += (0 ..< 20).map { _ in snapshot(substance: 12, at: date(2_026, 6, 1, 10)) }
            let ranking = [(substanceIndex: 12, count: 20)] + (0 ..< 12).map { (substanceIndex: $0, count: 1) }
            let breakdown = UsageAnalytics.routeBreakdown(entries, ranking: ranking)

            let rows = breakdown.rankedRows(metric: .commonDoses, limit: 10)
            #expect(rows.count == 11)
            #expect(rows.first?.substanceIndex == 0)
            #expect(rows.last?.substanceIndex == 12)
            #expect(rows.last?.total == 20)
            #expect(breakdown.rankedRows(metric: .entries, limit: 10).first?.substanceIndex == 12)
        }

        // MARK: - Heatmap

        @Test
        func `The heatmap lays out whole weeks and marks out-of-range padding`() {
            // 2026-06-03 is a Wednesday; the range starts mid-week, so the first
            // column has leading cells outside it.
            let window = bounds(date(2_026, 6, 3, 9), date(2_026, 6, 16, 9))
            let entries = [
                snapshot(at: date(2_026, 6, 3, 10)),
                snapshot(at: date(2_026, 6, 3, 20)),
                snapshot(category: 1, at: date(2_026, 6, 10, 10)),
            ]
            let heatmap = UsageAnalytics.heatmap(
                dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc), bounds: window, calendar: utc,
            )

            #expect(heatmap.rowWeekdays == [1, 2, 3, 4, 5, 6, 7])
            #expect(heatmap.cells.count == heatmap.weekStarts.count * 7)
            #expect(heatmap.maxCount == 2)
            // The Sunday and Monday before the range are padding.
            #expect(heatmap.cell(column: 0, row: 0)?.inRange == false)
            let busiest = heatmap.cells.first { $0.total == 2 }
            #expect(busiest?.inRange == true)
            #expect(busiest?.date == utc.sessionDayStart(for: date(2_026, 6, 3, 10)))
        }

        @Test
        func `The heatmap spans the history and marks the selected range's days`() {
            // History from Wednesday 2026-06-03; "Last 7 Days" ends 06-16 09:00.
            let history = bounds(date(2_026, 6, 3, 9), date(2_026, 6, 16, 9))
            let window = bounds(date(2_026, 6, 9, 9), date(2_026, 6, 16, 9))
            let entries = [snapshot(at: date(2_026, 6, 3, 10)), snapshot(at: date(2_026, 6, 15, 10))]
            let heatmap = UsageAnalytics.heatmap(
                dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc), bounds: history, window: window, calendar: utc,
            )
            let windowDays = heatmap.cells.filter(\.inWindow).map(\.date)

            // 06-09 (the window's partial first day) through 06-16.
            #expect(windowDays.count == 8)
            #expect(windowDays.first == utc.sessionDayStart(for: date(2_026, 6, 9, 12)))
            // The older logged day is still drawn, outside the range.
            let older = heatmap.cells.first { $0.date == utc.sessionDayStart(for: date(2_026, 6, 3, 10)) }
            #expect(older?.total == 1)
            #expect(older?.inRange == true)
            #expect(older?.inWindow == false)
        }

        @Test
        func `Heatmap cells keep a per-category split for the filter pills`() {
            let entries = [
                snapshot(category: 0, at: date(2_026, 6, 3, 10)),
                snapshot(category: 4, at: date(2_026, 6, 3, 12)),
                snapshot(category: 4, at: date(2_026, 6, 3, 14)),
            ]
            let window = bounds(date(2_026, 6, 1, 0), date(2_026, 6, 7, 23))
            let heatmap = UsageAnalytics.heatmap(
                dayIndex: UsageAnalytics.groupByDay(entries, calendar: utc), bounds: window, calendar: utc,
            )
            let day = heatmap.cells.first { $0.total == 3 }

            #expect(day?.byCategory[0] == 1)
            #expect(day?.byCategory[4] == 2)
        }

        @Test
        func `The hour histogram has 24 bins, overall and per day`() {
            let entries = [
                snapshot(at: date(2_026, 6, 3, 9)),
                snapshot(at: date(2_026, 6, 3, 9)),
                snapshot(category: 2, at: date(2_026, 6, 3, 22)),
                snapshot(at: date(2_026, 6, 4, 9)),
            ]
            let profile = UsageAnalytics.hourProfile(entries, calendar: utc)

            #expect(profile.all.total.count == 24)
            #expect(profile.all.total[9] == 3)
            #expect(profile.all.total[22] == 1)
            #expect(profile.all.bins(category: 2)[22] == 1)
            #expect(profile.all.bins(category: 2)[9] == 0)

            let day = utc.sessionDayStart(for: date(2_026, 6, 3, 9))
            #expect(profile.byDay[day]?.total[9] == 2)
            #expect(profile.byDay[day]?.total[22] == 1)
        }

        // MARK: - Weekdays

        @Test
        func `A partial range divides by the weekdays it actually contains`() {
            // Ten days: some weekdays come around twice, some once.
            let window = bounds(date(2_026, 6, 1, 0), date(2_026, 6, 10, 23))
            let occurrences = UsageAnalytics.weekdayOccurrences(bounds: window, calendar: utc)

            #expect(occurrences.values.reduce(0, +) == 10)
            #expect(occurrences[2] == 2) // Mondays: the 1st and the 8th
            #expect(occurrences[5] == 1) // Thursday: only the 4th
        }
    }
}
