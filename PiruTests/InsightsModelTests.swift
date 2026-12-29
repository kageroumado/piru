import Foundation
import Testing
@testable import Piru

/// What the Insights tab's own model publishes for its cards.
@MainActor
@Suite("InsightsModel")
struct InsightsModelTests {
    /// The adherence calendar draws this month. Each cell is its day's adherence
    /// over the doses whose journal day it is, whatever older history the journal
    /// holds and whichever zone a dose was logged in.
    @Test
    func `The month's cells count each day's doses out of the whole journal`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: .now)
        let monthStart = try #require(calendar.date(from: calendar.dateComponents([.year, .month], from: today)))
        let med = DailyDoseItem(substance: "Caffeine", amount: 100)
        let entries = [
            DoseEntry(substance: "Caffeine", amount: 100, timestamp: calendar.journalDayStart(of: today).addingTimeInterval(60)),
            // Hours before the month opens on this clock. On the clock the dose was
            // logged by, the easternmost, the month can already be open.
            DoseEntry(
                substance: "Caffeine", amount: 100,
                timestamp: monthStart.addingTimeInterval(-6 * 3_600), timeZoneIdentifier: "Pacific/Kiritimati",
            ),
            DoseEntry(substance: "Caffeine", amount: 100, timestamp: monthStart.addingTimeInterval(-40 * 86_400)),
            DoseEntry(substance: "Caffeine", amount: 100, timestamp: monthStart.addingTimeInterval(-400 * 86_400)),
        ]

        let model = InsightsModel()
        await model.recompute(entries: entries, dailyItems: [med], substanceColors: [], leavingOut: [])
        let cells = model.monthCells.compactMap(\.self)

        var byDay: [Date: [DoseEntry]] = [:]
        for entry in entries {
            byDay[entry.journalDay(in: calendar, boundaryHour: boundaryHour), default: []].append(entry)
        }
        let opens = AdherenceCalculator.scheduleOpens(for: [med], entries: entries, boundaryHour: boundaryHour)
        #expect(cells.count == calendar.range(of: .day, in: .month, for: monthStart)?.count)
        for cell in cells {
            let expected = AdherenceCalculator.adherence(
                for: cell.date, entries: byDay[cell.date] ?? [], dailyItems: [med], scheduleOpens: opens,
            )
            #expect(cell.status == expected.status, "\(cell.date)")
            #expect(cell.takenCount == expected.takenCount, "\(cell.date)")
            #expect(cell.totalCount == expected.totalCount, "\(cell.date)")
        }
        let todayCell = try #require(cells.first { $0.date == today })
        #expect(todayCell.takenCount == 1)
    }
}
