import Foundation
import Testing
@testable import Piru

/// The slow **serotonin-synthesis pool**: gated by the per-substance
/// ``PharmacologyParameters/suppressesSerotoninSynthesis`` flag and by the class's own
/// `synthesisShiftMax`, and running on a weeks-scale clock that outlives the fast adaptive pool.
@Suite("Tolerance synthesis pool")
@MainActor
struct ToleranceSynthesisPoolTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Serotonin-synthesis split: MDMA-type recovers over weeks, 4-MMC-type over days (Stage E)

    @Test
    func `A synthesis-suppressing entactogen retains a far larger right-shift than a cathinone releaser after ten days`() throws {
        // Two SERT releasers, identical PK, differing only in the synthesis flag — same class, two clocks.
        let params = [
            "TestMDMA": Cal.serotoninReleaser(name: "TestMDMA", referenceDoseMg: 120, suppressesSynthesis: true),
            "TestMephedrone": Cal.serotoninReleaser(name: "TestMephedrone", referenceDoseMg: 150, suppressesSynthesis: false),
        ]
        // A single dose of each, one hour before the reference instant; the SAME history is read 1 d and
        // 10 d later (pure idle decay), so the only thing that diverges is the slow synthesis pool.
        let mdmaDose = Cal.dailyDoses("TestMDMA", mg: 100, days: 1)
        let mephedroneDose = Cal.dailyDoses("TestMephedrone", mg: 100, days: 1)
        func shift(_ doses: [ToleranceReplay.SimDose], at now: Date) throws -> Double {
            let states = ToleranceReplay.simulate(doses: doses, params: params, now: now, weightKg: 70)
            return try #require(states[.serotonergicReleaser]).shiftFactor
        }
        let oneDay = Self.now.addingTimeInterval(86_400)
        let tenDays = Self.now.addingTimeInterval(10 * 86_400)
        let mdma1d = try shift(mdmaDose, at: oneDay)
        let mmc1d = try shift(mephedroneDose, at: oneDay)
        let mdma10d = try shift(mdmaDose, at: tenDays)
        let mmc10d = try shift(mephedroneDose, at: tenDays)

        #expect(mdma1d > 1 && mmc1d > 1 && mdma10d > 1 && mmc10d > 1) // residual shift remains throughout

        // Comparable when fresh: at +1 d both are dominated by the shared fast acute/adaptive pools.
        let ratioFresh = (mdma1d - 1) / (mmc1d - 1)
        #expect(ratioFresh < 2)

        // The slow synthesis pool (τ≈14 d) outlives the fast adaptive pool (τ≈4 d), so the MDMA-type
        // substance pulls proportionally further ahead as the days pass — and is absolutely larger at +10 d.
        let ratioAfterTenDays = (mdma10d - 1) / (mmc10d - 1)
        #expect(ratioAfterTenDays > ratioFresh)
        #expect(mdma10d > mmc10d)
    }

    // MARK: - The synthesis pool is gated by the per-substance flag

    @Test
    func `The synthesis pool accrues only for a synthesis-suppressing substance`() throws {
        let params = [
            "TestMDMA": Cal.serotoninReleaser(name: "TestMDMA", referenceDoseMg: 120, suppressesSynthesis: true),
            "TestMephedrone": Cal.serotoninReleaser(name: "TestMephedrone", referenceDoseMg: 150, suppressesSynthesis: false),
        ]
        let mdma = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestMDMA", mg: 100, days: 3), params: params, now: Self.now, weightKg: 70,
        )
        let mephedrone = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestMephedrone", mg: 100, days: 3), params: params, now: Self.now, weightKg: 70,
        )
        let mdmaState = try #require(mdma[.serotonergicReleaser])
        let mephedroneState = try #require(mephedrone[.serotonergicReleaser])

        #expect(mdmaState.sSynthesis > 0) // the suppressor drives the slow synthesis pool
        #expect(mephedroneState.sSynthesis == 0) // the cathinone releaser spares synthesis → no slow pool
        // The fast pools build the same for both (same PK + occupancy) — only the synthesis layer differs.
        #expect(abs(mdmaState.sAdaptive - mephedroneState.sAdaptive) < 1e-9)
    }

    // MARK: - A non-SERT class never accrues the synthesis pool

    @Test
    func `A non-SERT class never accrues the synthesis pool`() throws {
        // The stimulant class has `synthesisShiftMax == 0`, so its synthesis layer is inert regardless.
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 40, days: 10), params: params, now: Self.now, weightKg: 70,
        )
        let stim = try #require(states[.catecholamineStimulant])
        #expect(stim.sSynthesis == 0)
    }
}
