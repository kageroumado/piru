import Foundation
import Testing
@testable import Piru

/// The **differential safety endpoint** carried alongside the desired effect: its own right-shift,
/// the gap between the two, its faster recovery after a break, and the classes that have no such
/// endpoint to report.
@Suite("Tolerance safety endpoints")
@MainActor
struct ToleranceSafetyEndpointTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - Opioid analgesia tolerizes more than respiratory (the safety gap)

    @Test
    func `Opioid analgesia tolerizes more than the respiratory safety endpoint`() throws {
        let params = ["TestOpioid": Cal.opioid(referenceDoseMg: 30)]
        // Heavy opioid (5× the heavy ceiling) daily for 20 d → analgesia's deeper, slower-recovering
        // shift outruns the shallower respiratory endpoint (ceiling 1.0 vs 2.0, no deep layer).
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestOpioid", mg: 150, days: 20),
            params: params, now: Self.now, weightKg: 70,
        )
        let opioid = try #require(states[.muOpioid])

        let safetyShiftFactor = try #require(opioid.safetyShiftFactor)
        #expect(opioid.safetyEndpointKind == .respiratory)
        // The desired (analgesic) right-shift is clearly ahead of the respiratory endpoint's.
        #expect(opioid.shiftFactor > safetyShiftFactor * 1.1)
        let safetyGap = try #require(opioid.safetyGap)
        #expect(safetyGap > 1) // analgesia more toleranced than respiratory protection
    }

    // MARK: - Respiratory recovers faster than analgesia after a break

    @Test
    func `Opioid respiratory endpoint recovers faster than the analgesic adaptive shift`() throws {
        let params = ["TestOpioid": Cal.opioid(referenceDoseMg: 30)]
        // Last dose 24 h before the cessation reading, so both acute layers are already negligible and
        // the readings compare the days-scale adaptive shifts cleanly.
        let doses = Cal.dailyDoses("TestOpioid", mg: 150, days: 20, endingHoursBeforeNow: 24)
        let atCessation = ToleranceReplay.simulate(doses: doses, params: params, now: Self.now, weightKg: 70)
        // Same history, read 12 d later with no further doses — a pure idle decay span.
        let twelveDaysLater = Self.now.addingTimeInterval(12 * 86_400)
        let afterBreak = ToleranceReplay.simulate(doses: doses, params: params, now: twelveDaysLater, weightKg: 70)

        let cessation = try #require(atCessation[.muOpioid])
        let recovered = try #require(afterBreak[.muOpioid])

        // Respiratory ln-shift = log(safetyShiftFactor); analgesic ln-shift = the adaptive layer (its
        // τ-20 d partner of the τ-10 d respiratory adaptive).
        let respiratoryCessation = try Foundation.log(#require(cessation.safetyShiftFactor))
        let respiratoryAfter = try Foundation.log(#require(recovered.safetyShiftFactor))
        #expect(cessation.sAdaptive > 0)
        #expect(respiratoryCessation > 0)

        let respiratoryDecayRatio = respiratoryAfter / respiratoryCessation
        let analgesicDecayRatio = recovered.sAdaptive / cessation.sAdaptive
        // τ 10 d ⇒ exp(−12/10) ≈ 0.30 vs τ 20 d ⇒ exp(−12/20) ≈ 0.55 — respiratory has decayed to a
        // smaller fraction of its cessation value (the reset-after-break overdose raw material).
        #expect(respiratoryDecayRatio < analgesicDecayRatio)
    }

    // MARK: - Stimulant CV = two mechanisms: chronic resting adapts, the acute pressor does not

    @Test
    func `Stimulant high tolerizes; the chronic cardiovascular endpoint adapts but the acute pressor does not`() throws {
        // A looser Kᵢ gives a moderate representative occupancy, so responseFraction is a sensitive
        // gauge of the right-shift (the tight-Kᵢ default saturates the gauge ≈1 regardless of S).
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60, halfMaxNanomolar: 2_500)]
        // Heavy escalated dosing (5× the heavy ceiling) daily 90 d → the high tolerizes (deep engages),
        // and the CHRONIC resting cardiovascular endpoint adapts over weeks — but less than the high.
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 300, days: 90),
            params: params, now: Self.now, weightKg: 70,
        )
        let stim = try #require(states[.catecholamineStimulant])

        #expect(stim.responseFraction < 0.9) // the subjective high is meaningfully toleranced
        let safetyShiftFactor = try #require(stim.safetyShiftFactor)
        #expect(stim.safetyEndpointKind == .cardiovascular)
        #expect(safetyShiftFactor > 1) // chronic resting response adapts over weeks
        #expect(stim.shiftFactor > safetyShiftFactor) // but the high pulls ahead — the redose-toxicity gap
        let safetyGap = try #require(stim.safetyGap)
        #expect(safetyGap > 1)

        // The ACUTE within-session pressor has no pool (acuteShiftMax 0): a single recent dose leaves the
        // endpoint ≈ 1 (no chronic buildup yet), so a user redosing in-session still hits a fresh spike.
        let acute = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 300, days: 1),
            params: params, now: Self.now, weightKg: 70,
        )
        let acuteStim = try #require(acute[.catecholamineStimulant])
        let acuteEndpoint = try #require(acuteStim.safetyShiftFactor)
        #expect(abs(acuteEndpoint - 1) < 0.02) // within-session pressor un-toleranced
    }

    // MARK: - Endpoint-less classes report nil

    @Test
    func `A class without a safety endpoint reports nil`() throws {
        let params = ["TestPsychedelic": Cal.psychedelic(referenceDoseMg: 0.2)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestPsychedelic", mg: 1, days: 5),
            params: params, now: Self.now, weightKg: 70,
        )
        let psychedelic = try #require(states[.psychedelic5HT2A])
        #expect(psychedelic.safetyShiftFactor == nil)
        #expect(psychedelic.safetyEndpointKind == nil)
        #expect(psychedelic.safetyGap == nil)
    }
}
