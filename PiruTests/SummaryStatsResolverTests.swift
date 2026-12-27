import Foundation
import Testing
@testable import Piru

/// The per-dose resolve behind the Patterns report and the clinician PDF, and the
/// rule by which doses resolved for one end date answer for another.
@Suite("SummaryStatsResolver")
struct SummaryStatsResolverTests {
    /// Noon UTC on 2023-11-14.
    private let anchor = Date(timeIntervalSince1970: 1_699_963_200)

    private func day(_ offset: Double) -> Date {
        anchor.addingTimeInterval(offset * 86_400)
    }

    /// Doses on both sides of `anchor`, newest first, as the dose log hands them out.
    private func log() -> [DoseEntry] {
        [
            DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: day(2)),
            DoseEntry(substance: "Oxycodone", amount: 10, unit: "mg", route: .oral, timestamp: day(-1)),
            DoseEntry(substance: "caffeine", amount: 200, unit: "mg", route: .oral, timestamp: day(-3)),
            DoseEntry(substance: "Caffeine", amount: 80, unit: "mg", route: .oral, timestamp: day(-10)),
        ]
    }

    @Test
    func `Resolved doses hold for the end dates that let in the same doses`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let resolved = SummaryStatsResolver.resolveDoses(entries: log(), end: anchor)

        #expect(resolved.doses.count == 3)
        #expect(resolved.earliest == day(-10))
        // The newest dose let in is still in when the end date is its own timestamp.
        #expect(resolved.holds(at: day(-1)))
        #expect(!resolved.holds(at: day(-1).addingTimeInterval(-1)))
        // The future-dated dose comes in when the end date reaches its timestamp.
        #expect(resolved.holds(at: day(2).addingTimeInterval(-1)))
        #expect(!resolved.holds(at: day(2)))
    }

    @Test(arguments: [-1, -0.5, 0, 1, 1.99])
    func `Held doses give the report a resolve at that end date gives`(offset: Double) async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = log()
        let held = SummaryStatsResolver.resolveDoses(entries: entries, end: anchor)
        let end = day(offset)
        #expect(held.holds(at: end))

        let start = day(-30)
        let fresh = SummaryStatsResolver.report(
            entries: entries, tintMap: [:], start: start, end: end, journalStart: day(-10),
        )
        let reused = SummaryStats.report(
            substances: SummaryStatsResolver.substances(of: held, tintMap: [:]), doses: held.doses,
            start: start, end: end, journalStart: held.earliest, calendar: .current,
        )
        #expect(!fresh.isEmpty)
        #expect(String(describing: reused) == String(describing: fresh))
    }

    @Test
    func `A dose the end date newly lets in ends the hold, and its spelling of an unlisted name is read`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = [
            DoseEntry(substance: "QA UNLISTED compound", amount: 5, unit: "mg", route: .oral, timestamp: day(2)),
            DoseEntry(substance: "Qa Unlisted Compound", amount: 5, unit: "mg", route: .oral, timestamp: day(-2)),
        ]
        let held = SummaryStatsResolver.resolveDoses(entries: entries, end: anchor)
        #expect(SummaryStatsResolver.substances(of: held, tintMap: [:]).map(\.name) == ["Qa Unlisted Compound"])
        #expect(!held.holds(at: day(3)))

        let later = SummaryStatsResolver.resolveDoses(entries: entries, end: day(3))
        #expect(later.doses.count == 2)
        #expect(SummaryStatsResolver.substances(of: later, tintMap: [:]).map(\.name) == ["QA UNLISTED compound"])
    }
}
