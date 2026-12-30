import Foundation
import Testing
@testable import Piru

/// How input confidence reaches the prediction: a guessed onset caps the class confidence, an absent
/// one does not, and the reported uncertainty band widens as confidence falls.
@Suite("Tolerance confidence bands")
@MainActor
struct ToleranceConfidenceBandTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Onset confidence: a guessed Tmax badges the prediction down, an absent one doesn't

    @Test
    func `A low-confidence onset caps the class confidence; an absent onset does not`() throws {
        // Uses the psychedelic class (kinetics confidence .medium) so the onset input is the deciding
        // factor. A graded-low Tmax is a guessed input → it caps the class confidence at .low.
        let guessed = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestPsychedelic", mg: 1, days: 3),
            params: ["TestPsychedelic": Cal.psychedelic(referenceDoseMg: 0.2, tmaxMinutes: 30, tmaxConfidence: .low)],
            now: Self.now, weightKg: 70,
        )
        #expect(try #require(guessed[.psychedelic5HT2A]).confidence == .low)

        // With no Tmax at all we fall back to 4·ke, so the onset adds no
        // uncertainty and the class keeps its otherwise-higher confidence (the .medium class kinetics).
        let absent = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestPsychedelic", mg: 1, days: 3),
            params: ["TestPsychedelic": Cal.psychedelic(referenceDoseMg: 0.2)],
            now: Self.now, weightKg: 70,
        )
        #expect(try #require(absent[.psychedelic5HT2A]).confidence > .low)
    }

    // MARK: - Uncertainty bands scale with confidence

    @Test
    func `Uncertainty bands widen with lower confidence`() throws {
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 40, days: 14),
            params: params, now: Self.now, weightKg: 70,
        )
        let stim = try #require(states[.catecholamineStimulant])
        #expect(stim.shiftFactorLow < stim.shiftFactor)
        #expect(stim.shiftFactorHigh > stim.shiftFactor)
        #expect(stim.responseFractionLow < stim.responseFraction)
        #expect(stim.responseFractionHigh > stim.responseFraction)
        let bandWidth = stim.shiftFactorHigh - stim.shiftFactorLow
        #expect(bandWidth > 0)
        #expect(stim.uncertaintyFraction == 0.40) // .low confidence class
    }
}
