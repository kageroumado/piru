import Foundation
import Testing
@testable import Piru

/// The arithmetic each surrogate path uses to pick the representative's dose: the dose-fraction
/// ratio, the CDC morphine-milligram-equivalent and the validated diazepam-equivalence factor. Each
/// is pinned against logging the representative at the equivalent dose directly.
@Suite("Tolerance dose equivalence")
@MainActor
struct ToleranceDoseEquivalenceTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Dose-fraction sanity: surrogate at the heavy ceiling ≈ the representative at its own

    @Test
    func `A PK-less benzo at its own heavy ceiling matches Diazepam dosed at the representative ceiling`() throws {
        let params = [
            "RC-Benzo": Cal.pkLessBenzo(referenceDoseMg: 5),
            "Diazepam": Cal.diazepam(referenceDoseMg: 30),
        ]
        // RC-Benzo at 5 mg (= its heavy ceiling) ⇒ equiv (5/5)·30 = 30 mg diazepam.
        let surrogate = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("RC-Benzo", mg: 5, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        // Diazepam logged directly at 30 mg (= the representative's heavy ceiling).
        let direct = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("Diazepam", mg: 30, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let surrogateGaba = try #require(surrogate[.gaba])
        let directGaba = try #require(direct[.gaba])
        // Same PK, same dose, same schedule ⇒ the right-shift matches (it is literally the
        // representative's contribution, only the logged name and confidence floor differ).
        #expect(abs(surrogateGaba.shiftFactor - directGaba.shiftFactor) < 1e-6)
    }

    // MARK: - MME path: a named opioid uses its CDC morphine-equivalent at the .low floor

    @Test
    func `A named PK-less opioid is modeled at its CDC morphine-milligram-equivalent`() throws {
        let params = [
            "oxycodone": Cal.pkLessOpioid(name: "oxycodone", referenceDoseMg: 20, opioidMMEPerMg: 1.5),
            "Morphine": Cal.morphine(referenceDoseMg: 60),
        ]
        // oxycodone MME = 1.5 ⇒ a 30 mg dose is modeled as Morphine at 45 mg. The named-opioid path
        // carries the .low floor (a principled equivalence), not the .unverified dose-fraction floor.
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("oxycodone", mg: 30, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let opioid = try #require(states[.muOpioid])
        #expect(opioid.shiftFactor > 1)
        #expect(opioid.confidence == .low) // MME equivalence floor, above dose-fraction's unverified
        #expect(opioid.contributors == ["oxycodone"])

        // Cross-check the morphine-equivalent magnitude: the same exposure as logging Morphine at the
        // 1.5× dose directly (45 mg) — the MME path is exactly "model as Morphine at dose × factor".
        let viaMorphine = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("Morphine", mg: 45, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let morphineGaba = try #require(viaMorphine[.muOpioid])
        #expect(abs(opioid.shiftFactor - morphineGaba.shiftFactor) < 1e-6)
    }

    // MARK: - Diazepam-equivalence path: a named benzo uses its validated ratio

    @Test
    func `A named PK-less benzo uses its diazepam-equivalence at the low confidence floor`() throws {
        // Temazepam: diazepam factor 0.5 → 20 mg temazepam ≡ 10 mg diazepam. The equivalence path
        // carries .low (validated clinical ratio), not .unverified (dose-fraction guess).
        let params = [
            "temazepam": Cal.pkLessBenzo(name: "temazepam", referenceDoseMg: 30, diazepamPerMg: 0.5),
            "Diazepam": Cal.diazepam(referenceDoseMg: 30),
        ]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("temazepam", mg: 20, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let gaba = try #require(states[.gaba])
        #expect(gaba.shiftFactor > 1)
        #expect(gaba.confidence == .low)
        #expect(gaba.contributors == ["temazepam"])

        // Cross-check: 20 mg temazepam × 0.5 = 10 mg diazepam — same as logging Diazepam directly.
        let viaDiazepam = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("Diazepam", mg: 10, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let directGaba = try #require(viaDiazepam[.gaba])
        #expect(abs(gaba.shiftFactor - directGaba.shiftFactor) < 1e-6)
    }
}
