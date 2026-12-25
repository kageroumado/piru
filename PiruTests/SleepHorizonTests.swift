import Foundation
import Testing
@testable import Piru

/// Parity and edge-case test suite for `SleepHorizon` v3.2 (`piru-effect-model/v3/sleep.js` @ `2b75434`).
@Suite("SleepHorizon v3.2")
nonisolated struct SleepHorizonTests {
    private func isClose(_ a: Double, _ b: Double, _ tol: Double = 0.12) -> Bool {
        abs(a - b) <= tol
    }

    private func resolve(_ name: String, product: String? = nil) throws -> EffectSubstanceCatalog.Resolved {
        try #require(EffectSubstanceCatalog.resolve(name: name, product: product))
    }

    @Test
    func `Zero-dose circadian alignment holds across day, night-shift, early-wake, and late-night schedules`() {
        let empty = EffectEngine.simulate(agents: [], options: .init(tMax: 30))

        // Standard day schedule (07:00 wake / 23:00 bed, session 08:00)
        let standard = SleepHorizon.compute(
            timeline: empty,
            profile: .init(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0),
        )
        #expect(!standard.censored)
        #expect(abs(standard.delayHours) <= 0.10)

        // Night-shift schedule (15:00 wake / 07:00 bed, session 16:00)
        let nightShift = SleepHorizon.compute(
            timeline: empty,
            profile: .init(wakeClockHour: 15.0, habitualBedClockHour: 7.0, sessionStartClockHour: 16.0),
        )
        #expect(!nightShift.censored)
        #expect(abs(nightShift.delayHours) <= 0.12)

        // Early wake (06:00 session start on 07:00/23:00 schedule → rawSinceWake = 23h >= 21.5h)
        let earlyWake = SleepHorizon.compute(
            timeline: empty,
            profile: .init(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 6.0),
        )
        #expect(!earlyWake.censored)
        #expect(isClose(earlyWake.delayHours, -0.31, 0.12))

        // 4 schedules clock wrap-around invariance: no schedule yields NaN or > 24 h spurious jump.
        let schedules: [(Double, Double, Double)] = [
            (7.0, 23.0, 8.0),
            (15.0, 7.0, 16.0),
            (10.0, 2.0, 12.0),
            (6.0, 22.0, 5.5),
        ]
        for (wake, bed, start) in schedules {
            let est = SleepHorizon.compute(
                timeline: empty,
                profile: .init(wakeClockHour: wake, habitualBedClockHour: bed, sessionStartClockHour: start),
            )
            #expect(est.delayHours.isFinite)
            #expect(abs(est.delayHours) < 1.5, "wake=\(wake) bed=\(bed) start=\(start)")
        }
    }

    @Test
    func `Melatonin 20 mg is attenuated under active stimulant wakefulness (Concerta 36+36 @ 10:00/11:05)`() throws {
        let concerta = try resolve("methylphenidate", product: "Concerta")
        let melatonin = try resolve("melatonin")
        let tol = EffectToleranceInput(sDAT: 1.57, sNET: 1.28, sSERT: 1.0, sAutonomic: 1.26)
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 10.0)

        let tl = EffectEngine.simulate(
            agents: [
                EffectAgent(params: concerta.params, doseMg: 36, at: [0.0, 1.0833], releaseInputs: concerta.releaseInputs),
                EffectAgent(params: melatonin.params, doseMg: 20, at: [11.9]),
            ],
            options: .init(tMax: 30, tolerance: tol, bodyWeightKg: 60),
        )
        let sh = SleepHorizon.compute(timeline: tl, profile: profile)
        #expect(!sh.censored)
        #expect(isClose(sh.delayHours, 1.07, 0.18))
        #expect(sh.delayHours >= 0.85 && sh.delayHours <= 2.6)
    }

    @Test
    func `Post-bedtime rising-wake guard prevents false t=0 sleep exit (MPH 10 mg @ 23:15)`() throws {
        let mph = try resolve("methylphenidate")
        let tl = EffectEngine.simulate(
            agents: [EffectAgent(params: mph.params, doseMg: 10)],
            options: .init(tMax: 16, bodyWeightKg: 55),
        )
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 23.25)
        let sh = SleepHorizon.compute(timeline: tl, profile: profile)
        #expect(!sh.censored)
        #expect(sh.onsetSessionHour >= 1.2)
        #expect(isClose(sh.delayHours, 1.95, 0.22))
    }

    @Test
    func `Central LC-NE wakefulness captures Vyvanse 30 mg therapeutic evening tail without penalizing Concerta 18 mg`() throws {
        let vyv = try resolve("vyvanse")
        let concerta = try resolve("methylphenidate", product: "Concerta")

        let vyvTl = EffectEngine.simulate(agents: [EffectAgent(params: vyv.params, doseMg: 30)], options: .init(tMax: 30))
        let vyvSh = SleepHorizon.compute(
            timeline: vyvTl,
            profile: .init(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 9.25),
        )
        #expect(isClose(vyvSh.delayHours, 1.84, 0.18))

        let conc18Tl = EffectEngine.simulate(
            agents: [EffectAgent(params: concerta.params, doseMg: 18, releaseInputs: concerta.releaseInputs)],
            options: .init(tMax: 30),
        )
        let conc18Sh = SleepHorizon.compute(
            timeline: conc18Tl,
            profile: .init(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0),
        )
        #expect(conc18Sh.delayHours <= 0.75)
    }

    @Test
    func `Depressant respiratory safety flag triggers on opioid+benzo and GHB+alcohol but not solo therapeutic benzo`() throws {
        let morphine = try resolve("morphine").params
        let alprazolam = try resolve("alprazolam").params
        let ghb = try resolve("ghb").params
        let alcohol = try resolve("alcohol").params
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 20.0)

        let opBenzo = SleepHorizon.compute(
            timeline: EffectEngine.simulate(
                agents: [EffectAgent(params: morphine, doseMg: 40), EffectAgent(params: alprazolam, doseMg: 2)],
                options: .init(tMax: 16),
            ),
            profile: profile,
        )
        let ghbAlc = SleepHorizon.compute(
            timeline: EffectEngine.simulate(
                agents: [EffectAgent(params: ghb, doseMg: 3000), EffectAgent(params: alcohol, doseMg: 56_000)],
                options: .init(tMax: 16),
            ),
            profile: profile,
        )
        let soloBenzo = SleepHorizon.compute(
            timeline: EffectEngine.simulate(
                agents: [EffectAgent(params: alprazolam, doseMg: 1.0)],
                options: .init(tMax: 16),
            ),
            profile: profile,
        )

        #expect(opBenzo.depressantSafetyFlag)
        #expect(ghbAlc.depressantSafetyFlag)
        #expect(!soloBenzo.depressantSafetyFlag)
    }
}
