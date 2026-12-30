import Foundation
import Testing
@testable import Piru

/// Calibration gate for the **dose-relative deep tolerance layer**: what opens it and what keeps it shut.
///
/// The central claim: transporter occupancy saturates, so therapeutic and heavy dosing look
/// identical at the receptor — only **dose ÷ the substance's heavy ceiling**, sustained over time,
/// distinguishes "significant escalation". The deep layer must therefore stay off for therapeutic
/// dosing, off without a heavy ceiling to measure against, and off for a one-off binge, engaging
/// only on sustained escalation above the ceiling.
@Suite("Tolerance deep-layer gate")
@MainActor
struct ToleranceDeepGateTests {
    typealias Cal = ToleranceCalibrationFixtures
    static let now = Cal.now

    // MARK: - ADHD therapeutic → no deep

    @Test
    func `Therapeutic stimulant dosing (a third of the heavy ceiling) never engages the deep layer`() throws {
        // 20 mg daily for 30 d against a 60 mg heavy ceiling → escalation 0.33, far below the 2× gate.
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60)]
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 20, days: 30),
            params: params, now: Self.now, weightKg: 70,
        )
        let stim = try #require(states[.catecholamineStimulant])
        #expect(stim.sDeep < 1e-6) // the gate is closed → the deep layer stays at naïve
    }

    // MARK: - Heavy escalation → deep engages

    @Test
    func `Heavy escalation above the heavy ceiling engages the deep layer`() throws {
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60)]
        // 300 mg daily for 30 d → escalation 5×, past the full gate band → the deep layer accrues.
        let heavy = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 300, days: 30),
            params: params, now: Self.now, weightKg: 70,
        )
        let therapeutic = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 20, days: 30),
            params: params, now: Self.now, weightKg: 70,
        )
        let heavyStim = try #require(heavy[.catecholamineStimulant])
        let therapeuticStim = try #require(therapeutic[.catecholamineStimulant])

        #expect(heavyStim.sDeep > 0) // escalation crosses the gate → deep entrenches
        #expect(heavyStim.sDeep > therapeuticStim.sDeep) // and far more than the therapeutic case
        #expect(heavyStim.shiftFactor > therapeuticStim.shiftFactor) // total right-shift is larger too
    }

    // MARK: - No reference dose ⇒ no deep (conservative fallback)

    @Test
    func `Without a reference dose the deep layer stays closed even at an enormous dose`() throws {
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: nil)]
        // 10 g daily for 30 d — but with no heavy ceiling the escalation factor is 0, so the gate
        // never opens. The conservative fallback: no deep tolerance without evidence of "heavy".
        let states = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 10_000, days: 30),
            params: params, now: Self.now, weightKg: 70,
        )
        let stim = try #require(states[.catecholamineStimulant])
        #expect(stim.sDeep < 1e-6)
    }

    // MARK: - Chronicity gate: heavy and sustained engages deep; a one-off binge does not

    @Test
    func `A heavy one-off binge stays out of the deep layer while sustained heavy use engages it`() throws {
        let params = ["TestStimulant": Cal.stimulant(referenceDoseMg: 60)]
        // Both dose 5× the heavy ceiling, so magnitude is fully open for both — only chronicity differs.
        let sustained = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 300, days: 45),
            params: params, now: Self.now, weightKg: 70,
        )
        let binge = ToleranceReplay.simulate(
            doses: Cal.dailyDoses("TestStimulant", mg: 300, days: 1), // a single heavy dose
            params: params, now: Self.now, weightKg: 70,
        )
        let sustainedDeep = try #require(sustained[.catecholamineStimulant]).sDeep
        let bingeDeep = try #require(binge[.catecholamineStimulant]).sDeep
        #expect(sustainedDeep > 0) // sustained heavy use crosses the chronicity knee → deep entrenches
        #expect(bingeDeep < 1e-4) // one binge (chronicity ≈ 0) never lights deep, despite full magnitude
        #expect(sustainedDeep > bingeDeep * 100)
    }
}
