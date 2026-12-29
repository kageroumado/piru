import Foundation
import Testing
@testable import Piru

extension UsageAnalyticsTests {
    @MainActor
    @Suite("End to end")
    struct EndToEndTests {
        // MARK: - End to end

        @Test
        func `A full pass wires every section together`() {
            let now = date(2_026, 6, 15, 12)
            var entries: [UsageEntrySnapshot] = []
            for day in 1 ... 14 {
                entries.append(snapshot(substance: 0, category: 0, route: 0, level: 3, at: date(2_026, 6, day, 8)))
                if day.isMultiple(of: 2) {
                    entries.append(snapshot(substance: 1, category: 4, route: 3, level: nil, at: date(2_026, 6, day, 21)))
                }
            }
            let refs = [
                UsageSubstanceRef(name: "Caffeine", displayName: "Caffeine", categoryIndex: 0),
                UsageSubstanceRef(name: "Melatonin", displayName: "Melatonin", categoryIndex: 4),
            ]

            let result = UsageAnalytics.compute(
                entries: entries, substances: refs, range: .thirtyDays, calendar: utc, now: now,
            )

            #expect(result.entryCount == 21)
            #expect(result.overview.uniqueSubstances == 2)
            #expect(result.overview.window.buckets.reduce(0, +) == 21)
            #expect(result.trends.count == 2)
            #expect(result.doseLevels.resolvedEntries == 14)
            #expect(result.routes.routesAreMeaningful)
            #expect(result.coUse.count == 1)
            #expect(result.coUse[0].days == 7)
            #expect(result.categories.map(\.categoryIndex) == [0, 4])
            #expect(result.heatmap.maxCount == 2)
        }

        @Test
        func `A left-out class is counted nowhere but keeps its own pill in Activity`() {
            let now = date(2_026, 6, 15, 12)
            let entries = [
                snapshot(substance: 0, category: 0, commonDoses: 1, at: date(2_026, 6, 10, 9)),
                snapshot(substance: 1, category: 4, commonDoses: 1, at: date(2_026, 6, 10, 9)),
                snapshot(substance: 1, category: 4, commonDoses: 1, at: date(2_026, 6, 10, 21)),
                snapshot(substance: 1, category: 4, at: date(2_026, 6, 12, 21)),
            ]
            let refs = [
                UsageSubstanceRef(name: "Caffeine", displayName: "Caffeine", categoryIndex: 0),
                UsageSubstanceRef(name: "Magnesium", displayName: "Magnesium", categoryIndex: 4),
            ]
            let result = UsageAnalytics.compute(
                entries: entries, substances: refs, range: .thirtyDays, calendar: utc, now: now, leftOut: [4],
            )

            #expect(result.entryCount == 1)
            #expect(result.overview.uniqueSubstances == 1)
            #expect(result.categories.map(\.categoryIndex) == [0])
            #expect(result.leftOutCategories.map(\.categoryIndex) == [4])
            let shared = result.heatmap.cellByDate[utc.sessionDayStart(for: date(2_026, 6, 10, 9))]
            #expect(shared?.total == 1)
            #expect(shared?.commonTotal == 1)
            #expect(shared?.byCategory[4] == 2)
            // The left-out class's busier day has a ramp of its own, so it never pales All's.
            #expect(result.heatmap.maxCount == 1)
            #expect(result.heatmap.maxCommon == 1)
            #expect(result.heatmap.leftOutMaxCount == [4: 2])
            #expect(result.heatmap.leftOutMaxCommon == [4: 2])
            #expect(result.hours.all.total[21] == 0)
            #expect(result.hours.all.bins(category: 4)[21] == 2)
            #expect(result.hours.all.commonBins(category: 4)[21] == 1)
            // A day only the left-out class fills still has bins for a tap.
            let leftOutDay = utc.sessionDayStart(for: date(2_026, 6, 12, 21))
            #expect(result.hours.byDay[leftOutDay]?.bins(category: 4)[21] == 1)

            let onlyLeftOut = UsageAnalytics.compute(
                entries: [entries[3]], substances: refs, range: .thirtyDays, calendar: utc, now: now, leftOut: [4],
            )
            #expect(onlyLeftOut.entryCount == 0)
            #expect(!onlyLeftOut.isEmpty)

            // The history, and the All range, open at the first entry, counted or not.
            let earlier = snapshot(substance: 1, category: 4, at: date(2_026, 5, 20, 9))
            let opened = UsageAnalytics.compute(
                entries: [earlier] + entries, substances: refs, range: .all, calendar: utc, now: now, leftOut: [4],
            )
            #expect(opened.leftOutCategories.map(\.count) == [4])
            #expect(opened.heatmap.cellByDate[utc.sessionDayStart(for: earlier.timestamp)]?.byCategory[4] == 1)
        }

        @Test
        func `An empty history produces an empty, non-crashing result`() {
            let result = UsageAnalytics.compute(
                entries: [], substances: [], range: .ninetyDays, calendar: utc, now: date(2_026, 6, 15),
            )

            #expect(result.isEmpty)
            #expect(result.overview.entryCount == 0)
            #expect(result.overview.doseIntensity == nil)
            #expect(result.trends.isEmpty)
            #expect(result.coUse.isEmpty)
            #expect(!result.routes.routesAreMeaningful)
        }
    }
}
