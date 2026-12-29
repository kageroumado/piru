import Foundation
import Testing
@testable import Piru

extension UsageAnalyticsTests {
    @MainActor
    @Suite("Rolling windows")
    struct RollingTests {
        // MARK: - Rolling windows

        @Test
        func `A daily trend point counts the trailing seven days, normalized per week`() {
            let start = date(2_026, 6, 1, 0)
            // One dose a day for ten days.
            let entries = (0 ..< 10).map { snapshot(at: start.addingTimeInterval(Double($0) * 86_400 + 3_600)) }
            let starts = (0 ..< 10).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 10)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(10 * 86_400),
            )

            #expect(series.count == 1)
            let points = series[0].points
            #expect(points.count == 10)
            // Day 0's window closes at the end of day 0 and covers one dose.
            #expect(points[0].value == 1)
            // From day 6 on, a full week of daily dosing sits inside the window.
            #expect(points[6].value == 7)
            #expect(points[9].value == 7)
        }

        @Test
        func `A trend point at the range's start averages the days before the range`() {
            // One dose a day for 40 days; the chart shows the last 10.
            let start = date(2_026, 6, 1, 0)
            let entries = (0 ..< 40).map { snapshot(at: start.addingTimeInterval(Double($0) * 86_400 + 3_600)) }
            let starts = (30 ..< 40).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 10)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(40 * 86_400),
                journalStart: start,
            )

            // Seven a week from the first point on: no climb from zero at the left edge.
            #expect(series[0].points.count == 10)
            #expect(series[0].points.allSatisfy { $0.value == 7 })
        }

        @Test
        func `A trend line begins once a full window of journal lies behind it`() {
            // The journal began on day 0 with a dose a day; the range shows days 0 to 9.
            let start = date(2_026, 6, 1, 0)
            let entries = (0 ..< 10).map { snapshot(at: start.addingTimeInterval(Double($0) * 86_400 + 3_600)) }
            let starts = (0 ..< 10).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 10)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(10 * 86_400),
                journalStart: start,
            )

            // Days 0 to 5 have under a week behind them and are left out.
            #expect(series[0].points.map(\.date) == Array(starts[6...]))
            #expect(series[0].points.allSatisfy { $0.value == 7 })

            // The scrub readout finds no value before the line begins, rather than the first point's.
            #expect(series[0].point(nearest: starts[2]) == nil)
            #expect(series[0].point(nearest: starts[6].addingTimeInterval(-6 * 3_600))?.date == starts[6])
            #expect(series[0].point(nearest: starts[9].addingTimeInterval(20 * 3_600))?.date == starts[9])
        }

        @Test
        func `A journal younger than the rolling window draws no trend line`() {
            // Five days of entries against a four-week window.
            let now = date(2_026, 6, 15, 12)
            let entries = (0 ..< 5).map { snapshot(at: now.addingTimeInterval(-Double($0) * 86_400 - 3_600)) }
            let result = UsageAnalytics.compute(
                entries: entries, substances: [], range: .ninetyDays, calendar: utc, now: now,
            )

            #expect(result.trends.count == 1)
            #expect(result.trends[0].points.isEmpty)
        }

        @Test
        func `Raw daily buckets include the journal's first day`() {
            // 7D draws each day's own count, so the first day has a full window behind it.
            let now = date(2_026, 6, 15, 12)
            let entries = (0 ..< 3).map { snapshot(at: now.addingTimeInterval(-Double($0) * 86_400 - 3_600)) }
            let result = UsageAnalytics.compute(
                entries: entries, substances: [], range: .sevenDays, calendar: utc, now: now,
            )

            #expect(result.trends[0].points.count == 3)
        }

        @Test
        func `The time axis spans the selected range, however little of it is logged`() {
            let now = date(2_026, 6, 15, 12)
            let result = UsageAnalytics.compute(
                entries: [snapshot(at: now.addingTimeInterval(-3_600))], substances: [],
                range: .thirtyDays, calendar: utc, now: now,
            )

            #expect(result.timeAxis.lowerBound == utc.sessionDayStart(for: now.addingTimeInterval(-30 * 86_400)))
            #expect(result.timeAxis.upperBound == utc.sessionDayStart(for: now).addingTimeInterval(86_400))
        }

        @Test
        func `The common-dose entry count says how much the lens can weigh`() {
            let now = date(2_026, 6, 15, 12)
            let entries = [
                snapshot(commonDoses: 1, at: now.addingTimeInterval(-3_600)),
                snapshot(substance: 1, at: now.addingTimeInterval(-7_200)),
                snapshot(substance: 1, at: now.addingTimeInterval(-90_000)),
            ]
            let result = UsageAnalytics.compute(entries: entries, substances: [], range: .sevenDays, calendar: utc, now: now)

            #expect(result.entryCount == 3)
            #expect(result.commonDoseEntryCount == 1)
        }

        @Test
        func `A trend point also sums common-dose units per week`() {
            let start = date(2_026, 6, 1, 0)
            // One dose a day for ten days, each worth 2 common doses.
            let entries = (0 ..< 10).map {
                snapshot(commonDoses: 2.0, at: start.addingTimeInterval(Double($0) * 86_400 + 3_600))
            }
            let starts = (0 ..< 10).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 10)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(10 * 86_400),
            )

            #expect(series[0].hasCommonDoses)
            // Day 6 on: seven daily doses × 2 common each = 14 common doses per week.
            #expect(series[0].points[6].commonValue == 14)
            // The entry-count value is unchanged alongside it.
            #expect(series[0].points[6].value == 7)
        }

        @Test
        func `A series with no common-dose data reports zero and is flagged`() {
            let start = date(2_026, 6, 1, 0)
            let entries = (0 ..< 5).map { snapshot(at: start.addingTimeInterval(Double($0) * 86_400 + 3_600)) }
            let starts = (0 ..< 5).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 5)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(5 * 86_400),
            )

            #expect(!series[0].hasCommonDoses)
            #expect(series[0].points.allSatisfy { $0.commonValue == 0 })
        }

        @Test
        func `A four-week window is still reported as entries per week`() {
            let start = date(2_026, 6, 1, 0)
            // 28 doses over 28 days = one per day = seven per week.
            let entries = (0 ..< 28).map { snapshot(at: start.addingTimeInterval(Double($0) * 86_400 + 3_600)) }
            let starts = (0 ..< 4).map { start.addingTimeInterval(Double($0) * 7 * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 28)], bucketStarts: starts,
                bucketDays: 7, windowDays: 28, rangeEnd: start.addingTimeInterval(28 * 86_400),
            )

            #expect(series[0].points.last?.value == 7)
        }

        @Test
        func `A dry spell draws zero instead of breaking the line`() {
            let start = date(2_026, 6, 1, 0)
            let entries = [snapshot(at: start.addingTimeInterval(3_600))]
            let starts = (0 ..< 20).map { start.addingTimeInterval(Double($0) * 86_400) }

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 1)], bucketStarts: starts,
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(20 * 86_400),
            )

            #expect(series[0].points.count == 20)
            #expect(series[0].points.allSatisfy { $0.value >= 0 })
            #expect(series[0].points.last?.value == 0)
        }

        @Test
        func `The newest point closes its window at the range end, not the bucket start`() {
            // A week-bucketed range whose last bucket has only just begun: the point
            // must still reflect the doses logged inside it.
            let weekStart = date(2_026, 6, 7, 0)
            let rangeEnd = date(2_026, 6, 9, 12)
            let entries = [snapshot(at: date(2_026, 6, 8, 10)), snapshot(at: date(2_026, 6, 9, 10))]

            let series = UsageAnalytics.trends(
                entries, ranking: [(substanceIndex: 0, count: 2)], bucketStarts: [weekStart],
                bucketDays: 7, windowDays: 28, rangeEnd: rangeEnd,
            )

            // Two doses inside a four-week window → 2 × 7/28 = 0.5 per week.
            #expect(series[0].points.first?.value == 0.5)
        }

        @Test
        func `Only the top substances get a line`() {
            let start = date(2_026, 6, 1, 0)
            var entries: [UsageEntrySnapshot] = []
            var ranking: [(substanceIndex: Int, count: Int)] = []
            for index in 0 ..< 14 {
                entries.append(snapshot(substance: index, at: start.addingTimeInterval(Double(index) * 3_600)))
                ranking.append((substanceIndex: index, count: 14 - index))
            }

            let series = UsageAnalytics.trends(
                entries, ranking: ranking, bucketStarts: [start],
                bucketDays: 1, windowDays: 7, rangeEnd: start.addingTimeInterval(86_400),
            )

            #expect(series.count == UsageAnalytics.maximumTrendSubstances)
            #expect(series.first?.substanceIndex == 0)
        }
    }
}
