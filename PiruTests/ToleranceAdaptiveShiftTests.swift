import Foundation
import Testing
@testable import Piru

/// The shared **adaptive layer**: how fast it recovers once dosing stops, how much of it a given
/// receptor drive builds, and how the response gauge reads it back.
@Suite("Tolerance adaptive shift")
@MainActor
struct ToleranceAdaptiveShiftTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Opioid recovery ≈ 14-day half-life

    @Test
    func `Opioid adaptive shift halves over roughly two weeks of abstinence`() throws {
        let params = ["TestOpioid": Cal.opioid(referenceDoseMg: 30)]
        // Heavy opioid daily for 20 d, then stop. Compare the adaptive shift at cessation vs 14 d later.
        let dosesAtCessation = Cal.dailyDoses("TestOpioid", mg: 150, days: 20, relativeTo: Self.now)
        let atCessation = ToleranceReplay.simulate(
            doses: dosesAtCessation, params: params, now: Self.now, weightKg: 70,
        )
        // Same dose history, but read 14 d later with no further doses — a pure idle decay span.
        let twoWeeksLater = Self.now.addingTimeInterval(14 * 86_400)
        let afterBreak = ToleranceReplay.simulate(
            doses: dosesAtCessation, params: params, now: twoWeeksLater, weightKg: 70,
        )
        let cessation = try #require(atCessation[.muOpioid])
        let recovered = try #require(afterBreak[.muOpioid])

        #expect(cessation.sAdaptive > 0)
        let ratio = recovered.sAdaptive / cessation.sAdaptive
        // τ≈20 d ⇒ exp(−14/20) ≈ 0.497; assert the order of magnitude, not false precision.
        #expect(ratio > 0.4 && ratio < 0.6)
    }

    // MARK: - Intrinsic efficacy: a partial agonist entrenches less per unit occupancy

    @Test
    func `A partial agonist builds a smaller adaptive shift than a full agonist at the same occupancy`() throws {
        // Identical opioids save for intrinsic efficacy — the partial (mitragynine-like) drives less.
        let params = [
            "TestOpioid": Cal.opioid(referenceDoseMg: 30, intrinsicEfficacy: 1),
            "PartialOpioid": Cal.opioid(referenceDoseMg: 30, intrinsicEfficacy: 0.4),
        ]
        // Rename the second so it routes as its own contributor set.
        var partialParams = params
        partialParams["PartialOpioid"] = PharmacologyParameters(
            molarMassGramsPerMole: 285, vdLPerKg: 3,
            bioavailabilityFraction: 1, bioavailabilityConfidence: .high, doseScale: 1,
            doseScaleConfidence: .high, halfLifeMinutes: 180, vdConfidence: .high, referenceDoseMg: 30,
            suppressesSerotoninSynthesis: false,
            targets: [.init(target: "MOR", action: .agonist, halfMaxNanomolar: 50, kind: .ki, confidence: .high)],
            intrinsicEfficacy: 0.4,
        )
        let full = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestOpioid", mg: 60, days: 14), params: partialParams, now: Self.now, weightKg: 70,
        )
        let partial = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("PartialOpioid", mg: 60, days: 14), params: partialParams, now: Self.now, weightKg: 70,
        )
        let fullAdaptive = try #require(full[.muOpioid]).sAdaptive
        let partialAdaptive = try #require(partial[.muOpioid]).sAdaptive
        #expect(fullAdaptive > 0)
        #expect(partialAdaptive < fullAdaptive) // partial agonist entrenches less per unit occupancy
        #expect(partialAdaptive > 0) // but still builds some tolerance
    }

    // MARK: - responseFraction monotonic in the shift

    @Test
    func `Response fraction decreases monotonically as the right-shift grows`() {
        let occupancy = 0.5
        var previous = PDModel.responseFraction(shiftFactor: 1, representativeOccupancy: occupancy)
        #expect(abs(previous - 1) < 1e-12) // naïve → full response
        for shift in stride(from: 1.5, through: 8, by: 0.5) {
            let current = PDModel.responseFraction(shiftFactor: shift, representativeOccupancy: occupancy)
            #expect(current < previous)
            previous = current
        }
    }
}
