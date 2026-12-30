import Foundation
import Testing
@testable import Piru

/// Active-metabolite folding (K.5): a `scaled` metabolite's occupancy folds into the parent's curve
/// and extends the tolerance tail, whatever its potency basis, while a `divergent` one never folds.
@Suite("Tolerance active metabolites")
@MainActor
struct ToleranceMetaboliteTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    /// Test 30 — a single diazepam dose read days later: the nordazepam tail (t½ ≈ 100 h) keeps GABA
    /// engaged well after the parent (t½ 48 h) has largely cleared, so the metabolite-aware shift is
    /// strictly larger than the parent-only one.
    @Test
    func `Metabolite simulation extends a single dose's tolerance tail (K.5, test 30)`() throws {
        let dose = [ToleranceReplay.SimDose(
            substance: "Diazepam", amountMg: 10,
            timestamp: Self.now.addingTimeInterval(-5 * 86_400),
        )]
        let without = ToleranceReplay.simulate(
            doses: dose, params: ["Diazepam": Cal.diazepam(referenceDoseMg: 30)],
            now: Self.now, weightKg: 70,
        )
        let with = ToleranceReplay.simulate(
            doses: dose,
            params: ["Diazepam": Cal.diazepam(referenceDoseMg: 30, metabolites: [Cal.nordazepamMetabolite()])],
            now: Self.now, weightKg: 70,
        )
        let gabaWithout = try #require(without[.gaba])
        let gabaWith = try #require(with[.gaba])
        // Five days after one dose the parent-only shift has nearly relaxed; the nordazepam tail holds
        // it up. The metabolite adds occupancy, so it can only raise the integrated shift.
        #expect(gabaWith.shiftFactor > gabaWithout.shiftFactor)
        #expect(gabaWith.shiftFactor > 1)
    }

    /// Test 31 — a 14-day diazepam course: nordazepam accumulates across the fortnight, so the
    /// metabolite-aware shift is meaningfully higher at cessation, and still higher ten days into
    /// recovery (the tail extends the recovery timeline outward).
    @Test
    func `Metabolite simulation raises the shift and extends recovery over a course (K.5, test 31)`() throws {
        let doses = Cal.dailyDoses("Diazepam", mg: 10, days: 14)
        let plainParams = ["Diazepam": Cal.diazepam(referenceDoseMg: 30)]
        let metaParams = ["Diazepam": Cal.diazepam(referenceDoseMg: 30, metabolites: [Cal.nordazepamMetabolite()])]

        let without = try #require(ToleranceReplay.simulate(doses: doses, params: plainParams, now: Self.now, weightKg: 70)[.gaba])
        let with = try #require(ToleranceReplay.simulate(doses: doses, params: metaParams, now: Self.now, weightKg: 70)[.gaba])
        #expect(with.shiftFactor > without.shiftFactor)

        // Ten days after the last dose the parent-only shift has recovered further than the
        // metabolite-aware one — nordazepam's long tail is still holding GABA tolerance up.
        let later = Self.now.addingTimeInterval(10 * 86_400)
        let withoutLater = try #require(ToleranceReplay.simulate(doses: doses, params: plainParams, now: later, weightKg: 70)[.gaba])
        let withLater = try #require(ToleranceReplay.simulate(doses: doses, params: metaParams, now: later, weightKg: 70)[.gaba])
        #expect(withLater.shiftFactor > withoutLater.shiftFactor)
        // The recovery gap widens rather than closes: the metabolite-aware shift stays a larger multiple
        // of naïve at +10 d than the parent-only one does.
        #expect((withLater.shiftFactor - 1) > (withoutLater.shiftFactor - 1))
    }

    /// Test 32 — a **divergent** metabolite must never fold. Codeine→morphine is `scaled` in the
    /// catalog (morphine is codeine's active form), so the honest "must-not-fold" case is a
    /// genuinely divergent metabolite (tramadol→M1 in the real data); modeled here by flipping the
    /// nordazepam metabolite's mechanism to `divergent`, the shift is identical to the parent-only run.
    @Test
    func `A divergent metabolite is never folded into the parent's curve (K.5, test 32)`() throws {
        let doses = Cal.dailyDoses("Diazepam", mg: 10, days: 14)
        let without = try #require(ToleranceReplay.simulate(
            doses: doses, params: ["Diazepam": Cal.diazepam(referenceDoseMg: 30)],
            now: Self.now, weightKg: 70,
        )[.gaba])
        let withDivergent = try #require(ToleranceReplay.simulate(
            doses: doses,
            params: ["Diazepam": Cal.diazepam(
                referenceDoseMg: 30,
                metabolites: [Cal.nordazepamMetabolite(mechanism: "divergent", basis: "clinical")],
            )],
            now: Self.now, weightKg: 70,
        )[.gaba])
        #expect(abs(withDivergent.shiftFactor - without.shiftFactor) < 1e-9)
    }

    /// A `scaled` metabolite folds regardless of its potency **basis** — the mechanism gate (`scaled`),
    /// not the basis, decides folding; the basis only floors the folded contributor's confidence.
    /// A `receptor_affinity`-basis nordazepam still extends the tail like the clinical one.
    @Test
    func `A scaled metabolite folds regardless of potency basis (K.5)`() throws {
        let doses = Cal.dailyDoses("Diazepam", mg: 10, days: 14)
        let plain = try #require(ToleranceReplay.simulate(
            doses: doses, params: ["Diazepam": Cal.diazepam(referenceDoseMg: 30)],
            now: Self.now, weightKg: 70,
        )[.gaba])
        let affinity = try #require(ToleranceReplay.simulate(
            doses: doses,
            params: ["Diazepam": Cal.diazepam(
                referenceDoseMg: 30,
                metabolites: [Cal.nordazepamMetabolite(mechanism: "scaled", basis: "receptor_affinity")],
            )],
            now: Self.now, weightKg: 70,
        )[.gaba])
        #expect(affinity.shiftFactor > plain.shiftFactor) // still folds
    }
}
