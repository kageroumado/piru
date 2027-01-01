import Foundation
import Testing
@testable import Piru

/// Pinned numbers for the two PK-complete benzodiazepine representatives: the alprazolam and
/// diazepam courses a user actually logs, plus the occupancy gap diazepam's 98% protein binding
/// opens. These are the few assertions that fix *digits* rather than relationships.
@Suite("Tolerance GABA goldens")
@MainActor
struct ToleranceGabaGoldenTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Therapeutic alprazolam → gauge close to full

    @Test
    func `Therapeutic alprazolam builds substantial sedative GABA tolerance`() throws {
        // 1 mg daily for 30 d against a 6 mg heavy ceiling → dose ratio 0.17, below the deep gate.
        // The primary gauge tracks the sedative endpoint alone (VINK12).
        let params = ["Alprazolam": Cal.alprazolam(referenceDoseMg: 6)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("Alprazolam", mg: 1, days: 30),
            params: params, now: Self.now, weightKg: 70,
        )
        let gaba = try #require(states[.gaba])
        #expect(gaba.responseFraction > 0.40 && gaba.responseFraction < 0.58)
        #expect(gaba.shiftFactor > 3 && gaba.shiftFactor < 5) // sedative-alone right-shift
        #expect(gaba.sDeep == 0) // GABA deepShiftMax is 0
    }

    // MARK: - Diazepam 14-day course → measurable shift

    @Test
    func `Diazepam fourteen-day course produces measurable GABA tolerance`() throws {
        // 10 mg daily for 14 d (1/3 of the heavy ceiling; one adaptive time-constant τ = 14 d).
        let params = ["Diazepam": Cal.diazepam(referenceDoseMg: 30)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("Diazepam", mg: 10, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let gaba = try #require(states[.gaba])
        #expect(gaba.shiftFactor > 1) // some tolerance has built
        #expect(gaba.sAdaptive > 0) // the adaptive layer has accrued
        #expect(gaba.sDeep == 0) // GABA deepShiftMax is 0
        #expect(gaba.responseFraction < 1) // not fully naïve
        // The cognitive impairment endpoint does not tolerize (both shiftMax = 0) → its
        // shift factor is always 1 and safetyGap equals the primary shiftFactor.
        #expect(gaba.safetyEndpointKind == .cognitiveImpairment)
        let safetyShift = try #require(gaba.safetyShiftFactor)
        #expect(abs(safetyShift - 1) < 1e-6) // cognitive shift ≡ 1 (no tolerance)
        let gap = try #require(gaba.safetyGap)
        #expect(abs(gap - gaba.shiftFactor) < 1e-6) // gap = primary / 1
    }

    // MARK: - Protein-binding 50× gap visible in occupancy

    @Test
    func `Protein binding produces a dramatic occupancy difference for diazepam`() throws {
        // Diazepam is 98% protein-bound (fu = 0.02); verify peakPrimaryOccupancy reflects the gap.
        let params = Cal.diazepam(referenceDoseMg: 30)
        let atFuOne = try #require(
            params.peakPrimaryOccupancy(doseMg: 10, weightKg: 70, unboundFraction: 1),
        )
        let atFuReal = try #require(
            params.peakPrimaryOccupancy(doseMg: 10, weightKg: 70, unboundFraction: 0.02),
        )
        // fu=1 saturates occupancy; fu=0.02 sits well below the Hill half-maximum.
        #expect(atFuOne > 0.7)
        #expect(atFuReal < 0.25)
        // The sigmoidal compression narrows the 50× concentration gap, but the absolute
        // occupancy drop is still large.
        #expect(atFuOne - atFuReal > 0.4)
    }
}
