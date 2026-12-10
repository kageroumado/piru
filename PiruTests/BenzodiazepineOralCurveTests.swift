import Foundation
import Testing
@testable import Piru

/// The oral effect curves of the benzodiazepines whose come-up, peak and
/// offset are curated from placebo-controlled time-course studies. Each case
/// pins where the bundled database puts the crest and the end, read through
/// the same path a logged dose takes, so a source change that drops the
/// curated phases, and with them the come-up, fails here: without a come-up
/// the model synthesizes one from the onset and the curve reaches full effect
/// within minutes.
@Suite("Benzodiazepine oral curves")
@MainActor
struct BenzodiazepineOralCurveTests {
    nonisolated struct Case: CustomTestStringConvertible, Sendable {
        let substance: String
        let amountMg: Double
        /// Hours after the dose the crest may fall between.
        let crest: ClosedRange<Double>
        /// Hours after the dose the falling curve may reach 3% between.
        let end: ClosedRange<Double>
        /// An hour after the dose at which the curve is still at most
        /// `earlyCeiling` of its crest.
        let earlyHour: Double
        let earlyCeiling: Double

        var testDescription: String { "\(substance) \(amountMg.formatted()) mg oral" }
    }

    nonisolated static let cases: [Case] = [
        // Sedation after 2 mg is maximal at 2-3 h; at 8 h observer-rated
        // sedation is still significant (pmid:8098277, pmid:3138056).
        Case(substance: "Lorazepam", amountMg: 1, crest: 2.0 ... 3.25, end: 8.75 ... 10.25, earlyHour: 0.5, earlyCeiling: 0.15),
        // After 10 mg, sedation peaks at 2 h; DSST impairment and sedation are
        // near baseline by 6 h, the EEG effect lasts 8-12 h (pmid:1505149).
        Case(substance: "Diazepam", amountMg: 10, crest: 1.25 ... 2.25, end: 10 ... 12, earlyHour: 0.5, earlyCeiling: 0.15),
    ]

    private func state(_ c: Case) async throws -> ActiveSubstanceState {
        await SubstanceStore.shared.ensureAllLoaded()
        let entry = DoseEntry(substance: c.substance, amount: c.amountMg, unit: "mg", route: .oral)
        return try #require(ActiveSubstanceState.from(entry: entry, tint: P3Color(red: 0.5, green: 0.5, blue: 0.9)))
    }

    @Test(arguments: cases)
    func `The curve crests where the studies put peak effect`(_ c: Case) async throws {
        let s = try await state(c)
        let crestHours = TimelineCurveModel.fallMinutes(for: s, toFraction: 1) / 60
        #expect(c.crest.contains(crestHours), "crest at \(crestHours) h")
    }

    @Test(arguments: cases)
    func `The curve ends where the studies return to placebo`(_ c: Case) async throws {
        let s = try await state(c)
        let endHours = TimelineCurveModel.fallMinutes(for: s, toFraction: 0.03) / 60
        #expect(c.end.contains(endHours), "3% at \(endHours) h")
    }

    @Test(arguments: cases)
    func `The curve climbs over the absorption, not in minutes`(_ c: Case) async throws {
        let s = try await state(c)
        let early = TimelineCurveModel.effectShape(at: c.earlyHour * 60, for: s)
        #expect(early <= c.earlyCeiling, "\(early) of the crest at \(c.earlyHour) h")
    }
}
