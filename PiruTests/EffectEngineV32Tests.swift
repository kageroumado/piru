import Foundation
import Testing
@testable import Piru

/// Comprehensive Effect Engine v3.2 numerical parity and stress suite against
/// `piru-effect-model/v3/` (commit `2b75434`). Covers all 63 CNS substances, 3-axis
/// Mood/Focus/Body splits, amphetamine+kratom rescue, fast-route rush, Arnsten rollover,
/// chronic Body habituation, megadose soft-cap, redose crash suppression, new v3.2
/// receptor interactions, 8-channel tolerance replay, multi-day Insights, and EB-MAP offsets.
@Suite("EffectEngine v3.2 parity & stress")
nonisolated struct EffectEngineV32Tests {
    private func isClose(_ a: Double, _ b: Double, _ tol: Double = 0.012) -> Bool {
        abs(a - b) <= tol
    }

    private func resolveCatalog(_ name: String, product: String? = nil, isomer: String? = nil) throws -> EffectSubstanceCatalog.Resolved {
        try #require(
            EffectSubstanceCatalog.resolve(name: name, product: product, isomer: isomer),
            "Expected catalog entry for \(name)",
        )
    }

    private func valueAt(_ tl: EffectTimeline, _ kp: KeyPath<EffectTimeline, [Double]>, hour: Double) -> Double {
        guard let idx = tl.t.indices.min(by: { abs(tl.t[$0] - hour) < abs(tl.t[$1] - hour) }) else { return 0 }
        return tl[keyPath: kp][idx]
    }

    @Test
    func `Catalog exposes all 63 v3.2 CNS substances and every single one simulates finitely with bounded Body`() throws {
        let keys = EffectSubstanceCatalog.allCanonicalKeys
        #expect(keys.count == 63)

        for key in keys {
            let resolved = try resolveCatalog(key)
            let agent = EffectAgent(params: resolved.params, doseMg: resolved.params.refDoseMg, releaseInputs: resolved.releaseInputs)
            let tl = EffectEngine.simulate(agents: [agent], options: .init(tMax: 24))
            #expect(!tl.t.isEmpty, "\(key)")
            let moodFinite = tl.eu.allSatisfy(\.isFinite)
            let focusFinite = tl.drive.allSatisfy(\.isFinite)
            #expect(moodFinite, "\(key) mood finite")
            #expect(focusFinite, "\(key) focus finite")
            #expect(tl.body.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 100.001 }, "\(key) body bounded")
            #expect((tl.store.min() ?? 0) >= 0.049, "\(key) store floor")
            #expect(tl.deltaHR.allSatisfy { $0.isFinite && $0 >= -25 && $0 <= 90 }, "\(key) HR bounded")
        }
    }

    @Test
    func `F131 Amphetamine + Kratom crash rescue separates Mood, Focus, and Body at 15 h`() throws {
        let amp = try resolveCatalog("amphetamine").params
        let kratom = try resolveCatalog("kratom").params

        let solo = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60, at: [0])], options: .init(tMax: 24))
        let rescue = EffectEngine.simulate(
            agents: [
                EffectAgent(params: amp, doseMg: 60, at: [0]),
                EffectAgent(params: kratom, doseMg: 4000, at: [12]),
            ],
            options: .init(tMax: 24),
        )

        #expect(isClose(valueAt(solo, \.eu, hour: 15), -0.2711, 0.015))
        #expect(isClose(valueAt(solo, \.drive, hour: 15), -0.3318, 0.02))
        #expect(isClose(valueAt(rescue, \.eu, hour: 15), 0.4239, 0.02))
        #expect(isClose(valueAt(rescue, \.drive, hour: 15), 0.8632, 0.03))
        #expect(isClose(valueAt(rescue, \.body, hour: 15), 52.94, 1.0))
        // Body stays clearly elevated/active while Mood and Focus recover from comedown.
        #expect(EffectEngine.bodyWord(valueAt(rescue, \.body, hour: 15)) == "Elevated")
    }

    @Test
    func `Fast-route inhalation produces 3-stage rush, plateau, and deep comedown`() throws {
        let meth = try resolveCatalog("methamphetamine").params
        let tl = EffectEngine.simulate(
            agents: [EffectAgent(params: meth, doseMg: 30, route: .inhalation)],
            options: .init(tMax: 24),
        )
        #expect(isClose(tl.eu.max() ?? 0, 1.1606, 0.02))
        #expect(isClose(valueAt(tl, \.eu, hour: 3.0), 0.0389, 0.02))
        #expect(isClose(valueAt(tl, \.eu, hour: 10.0), -0.3818, 0.02))
        #expect(isClose(tl.drive.min() ?? 0, -0.2189, 0.025))
    }

    @Test
    func `Suprathreshold binge causes Focus scatter and chronic autonomic tolerance habituates Body`() throws {
        let amp = try resolveCatalog("amphetamine").params
        let therapeutic = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 30)], options: .init(tMax: 20))
        let excessive = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 120)], options: .init(tMax: 20))

        // At 120 mg, suprathreshold overstimulation pulls peak Focus below optimal or deepens crash.
        #expect((excessive.drive.min() ?? 0) < (therapeutic.drive.min() ?? 0) - 0.5)

        // Chronic interoceptive habituation: tolerant sAutonomic = 1.6 reports lower Body% than naive.
        let naive = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40)], options: .init(tMax: 20))
        let tolerant = EffectEngine.simulate(
            agents: [EffectAgent(params: amp, doseMg: 40)],
            options: .init(tMax: 20, tolerance: EffectToleranceInput(sDAT: 1.0, sNET: 1.0, sSERT: 1.0, sAutonomic: 1.6)),
        )
        #expect((tolerant.body.max() ?? 100) < (naive.body.max() ?? 0) - 8.0)
    }

    @Test
    func `Extreme megadose Mood soft-cap saturates above 0.95 and active redose suppresses premature crash`() throws {
        let mdma = try resolveCatalog("mdma").params
        let amp = try resolveCatalog("amphetamine").params

        let soloMdma = EffectEngine.simulate(agents: [EffectAgent(params: mdma, doseMg: 250)], options: .init(tMax: 24))
        let soloAmp = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 100)], options: .init(tMax: 24))
        let mega = EffectEngine.simulate(
            agents: [
                EffectAgent(params: mdma, doseMg: 250),
                EffectAgent(params: amp, doseMg: 100),
            ],
            options: .init(tMax: 24),
        )
        #expect(isClose(mega.eu.max() ?? 0, 1.7750, 0.03))
        #expect((mega.eu.max() ?? 10) < (soloMdma.eu.max() ?? 0) + (soloAmp.eu.max() ?? 0))

        // Active-redose crash suppression: redosing 30 mg at hour 4 holds Mood higher at hour 6 than solo 40 mg.
        let solo40 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40, at: [0])], options: .init(tMax: 20))
        let redose = EffectEngine.simulate(
            agents: [
                EffectAgent(params: amp, doseMg: 40, at: [0]),
                EffectAgent(params: amp, doseMg: 30, at: [4]),
            ],
            options: .init(tMax: 20),
        )
        #expect(isClose(valueAt(solo40, \.eu, hour: 6.0), 0.2387, 0.015))
        #expect(isClose(valueAt(redose, \.eu, hour: 6.0), 0.3702, 0.015))
        #expect(valueAt(redose, \.eu, hour: 6.0) > valueAt(solo40, \.eu, hour: 6.0) + 0.10)
    }

    @Test
    func `New v3.2 CNS receptor interactions: depressant synergy, aripiprazole D2 blunting, L-theanine, dissociatives, 5-HT2A, and kanna`() throws {
        // 1. Respiratory depression synergy: Gabapentin + Morphine and GHB + Alcohol flag >= 1.25; solo alprazolam / gabapentin stay low.
        let gabapentin = try resolveCatalog("gabapentin").params
        let morphine = try resolveCatalog("morphine").params
        let ghb = try resolveCatalog("ghb").params
        let alcohol = try resolveCatalog("alcohol").params
        let alprazolam = try resolveCatalog("alprazolam").params

        let gabaMorph = EffectEngine.simulate(
            agents: [EffectAgent(params: gabapentin, doseMg: 1200), EffectAgent(params: morphine, doseMg: 60)],
            options: .init(tMax: 16),
        )
        let ghbAlc = EffectEngine.simulate(
            agents: [EffectAgent(params: ghb, doseMg: 3000), EffectAgent(params: alcohol, doseMg: 56_000)],
            options: .init(tMax: 12),
        )
        let soloBenzo = EffectEngine.simulate(agents: [EffectAgent(params: alprazolam, doseMg: 1.0)], options: .init(tMax: 16))
        let soloGaba = EffectEngine.simulate(agents: [EffectAgent(params: gabapentin, doseMg: 600)], options: .init(tMax: 16))
        #expect((gabaMorph.dangerResp.max() ?? 0) >= 1.25)
        #expect((ghbAlc.dangerResp.max() ?? 0) >= 1.25)
        #expect((soloBenzo.dangerResp.max() ?? 10) < 0.50)
        #expect((soloGaba.dangerResp.max() ?? 10) < 0.50)

        // 2. Aripiprazole D2 partial agonism blunts amphetamine Mood.
        let amp = try resolveCatalog("amphetamine").params
        let aripiprazole = try resolveCatalog("aripiprazole").params
        let ampSolo = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40)], options: .init(tMax: 20))
        let ampAri = EffectEngine.simulate(
            agents: [
                EffectAgent(params: aripiprazole, doseMg: 10, at: [-12]),
                EffectAgent(params: amp, doseMg: 40, at: [0]),
            ],
            options: .init(tMax: 20),
        )
        #expect((ampAri.eu.max() ?? 1) < (ampSolo.eu.max() ?? 0) * 0.70)

        // 3. L-Theanine softens caffeine jitter/Body by >50% (2.49% -> 1.09%) without crashing Focus.
        let caffeine = try resolveCatalog("caffeine").params
        let theanine = try resolveCatalog("l_theanine").params
        let cafSolo = EffectEngine.simulate(agents: [EffectAgent(params: caffeine, doseMg: 200)], options: .init(tMax: 12))
        let cafThea = EffectEngine.simulate(
            agents: [EffectAgent(params: caffeine, doseMg: 200), EffectAgent(params: theanine, doseMg: 200)],
            options: .init(tMax: 12),
        )
        #expect(isClose(cafSolo.body.max() ?? 0, 2.485, 0.15))
        #expect(isClose(cafThea.body.max() ?? 0, 1.087, 0.15))
        #expect((cafThea.body.max() ?? 100) < (cafSolo.body.max() ?? 0) * 0.55)

        // 4. Ketamine dissociative scatter (-0.924) vs Memantine low-dissoc preservation (-0.223).
        let ketamine = try resolveCatalog("ketamine").params
        let memantine = try resolveCatalog("memantine").params
        let ketTl = EffectEngine.simulate(agents: [EffectAgent(params: ketamine, doseMg: 80, route: .insufflation)], options: .init(tMax: 8))
        let memTl = EffectEngine.simulate(agents: [EffectAgent(params: memantine, doseMg: 20)], options: .init(tMax: 16))
        #expect(isClose(ketTl.drive.min() ?? 0, -0.9238, 0.02))
        #expect(isClose(memTl.drive.min() ?? 0, -0.2234, 0.02))
        #expect((ketTl.drive.min() ?? 0) < (memTl.drive.min() ?? 0) - 0.50)

        // 5. 5-HT2A tryptamine blunted by Trazodone 5-HT2A antagonism.
        let met = try resolveCatalog("4-ho-met").params
        let trazodone = try resolveCatalog("trazodone").params
        let metSolo = EffectEngine.simulate(agents: [EffectAgent(params: met, doseMg: 20)], options: .init(tMax: 12))
        let metBlocked = EffectEngine.simulate(
            agents: [
                EffectAgent(params: trazodone, doseMg: 50, at: [-1]),
                EffectAgent(params: met, doseMg: 20, at: [0]),
            ],
            options: .init(tMax: 12),
        )
        #expect((metBlocked.eu.max() ?? 1) < (metSolo.eu.max() ?? 0) * 0.45)

        // 6. Kanna engages SERT blockade.
        let kanna = try resolveCatalog("kanna").params
        let kannaTl = EffectEngine.simulate(agents: [EffectAgent(params: kanna, doseMg: 50, route: .insufflation)], options: .init(tMax: 8))
        #expect((kannaTl.oSertBlock.max() ?? 0) > 0.25)
    }

    @Test
    func `8-channel tolerance replay: 5-HT2A rapid tachyphylaxis, NMDA 7d tolerance, causality, and body-weight scaling`() throws {
        // 5-HT2A: 4-PrO-MET 25 mg → s5HT2A @ 24 h ≈ 2.55 → @ 12 d ≈ 1.04
        let psychHistory = [EffectToleranceEngine.HistoricalDose(substance: "4-pro-met", mg: 25, hours: 0)]
        let at24h = EffectToleranceEngine.replayTolerance(history: psychHistory, evalAtHours: 24.0)
        let at12d = EffectToleranceEngine.replayTolerance(history: psychHistory, evalAtHours: 12.0 * 24.0)
        #expect(isClose(at24h.tolerance.s5HT2A, 2.55, 0.12))
        #expect(isClose(at12d.tolerance.s5HT2A, 1.04, 0.08))

        // Cross-tolerance: LSD 24 h after 4-PrO-MET is heavily attenuated.
        let lsd = try resolveCatalog("lsd").params
        let lsdNaive = EffectEngine.simulate(agents: [EffectAgent(params: lsd, doseMg: 0.10)], options: .init(tMax: 16))
        let lsdCross = EffectEngine.simulate(
            agents: [EffectAgent(params: lsd, doseMg: 0.10)],
            options: .init(tMax: 16, tolerance: at24h.tolerance),
        )
        #expect((lsdCross.eu.max() ?? 1) < (lsdNaive.eu.max() ?? 0) * 0.65)

        // NMDA: Ketamine 80 mg insufflated daily × 7 days → sNMDA ≈ 1.26
        let ketHistory = (0 ..< 7).map { day in
            EffectToleranceEngine.HistoricalDose(substance: "ketamine", mg: 80, hours: Double(day) * 24.0, route: .insufflation)
        }
        let ketTol = EffectToleranceEngine.replayTolerance(history: ketHistory, evalAtHours: 7.0 * 24.0)
        #expect(isClose(ketTol.tolerance.sNMDA, 1.26, 0.08))

        // Negative-time invariance & future-dose causality.
        let shifted = [EffectToleranceEngine.HistoricalDose(substance: "4-pro-met", mg: 25, hours: -24.0)]
        let atZero = EffectToleranceEngine.replayTolerance(history: shifted, evalAtHours: 0.0)
        #expect(isClose(atZero.tolerance.s5HT2A, at24h.tolerance.s5HT2A, 1e-4))

        let withFuture = shifted + [EffectToleranceEngine.HistoricalDose(substance: "amphetamine", mg: 60, hours: 12.0)]
        let causal = EffectToleranceEngine.replayTolerance(history: withFuture, evalAtHours: 0.0)
        #expect(isClose(causal.tolerance.sDAT, 1.0, 1e-6))

        // Body-weight scaling: 50 kg > 70 kg > 100 kg plasma Cmax and Mood peak.
        let amp = try resolveCatalog("amphetamine").params
        let w50 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 30)], options: .init(tMax: 16, bodyWeightKg: 50))
        let w70 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 30)], options: .init(tMax: 16, bodyWeightKg: 70))
        let w100 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 30)], options: .init(tMax: 16, bodyWeightKg: 100))
        #expect((w50.cPlasmaNgMl.max() ?? 0) > (w70.cPlasmaNgMl.max() ?? 0))
        #expect((w70.cPlasmaNgMl.max() ?? 0) > (w100.cPlasmaNgMl.max() ?? 0))
        #expect((w50.eu.max() ?? 0) > (w70.eu.max() ?? 0))
        #expect((w70.eu.max() ?? 0) > (w100.eu.max() ?? 0))
    }

    @Test
    func `Window cropping invariance: splitting at hour 12 matches continuous run`() throws {
        let amp = try resolveCatalog("amphetamine").params
        let full = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40, at: [0])], options: .init(tMax: 24))
        let cropped = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40, at: [-12])], options: .init(tMax: 12))
        // At cropped t = 3 h (full t = 15 h), Mood, Focus, and Body must agree tightly.
        #expect(isClose(valueAt(cropped, \.eu, hour: 3.0), valueAt(full, \.eu, hour: 15.0), 0.015))
        #expect(isClose(valueAt(cropped, \.drive, hour: 3.0), valueAt(full, \.drive, hour: 15.0), 0.02))
        #expect(isClose(valueAt(cropped, \.body, hour: 3.0), valueAt(full, \.body, hour: 15.0), 0.6))
    }

    @Test
    func `7-day simulateMultiDay tracks causal rising tolerance and daily summaries`() {
        let history = (0 ..< 7).map { day in
            EffectToleranceEngine.HistoricalDose(substance: "amphetamine", mg: 40, hours: Double(day) * 24.0 + 8.0)
        }
        let multi = EffectToleranceEngine.simulateMultiDay(history: history, windowDays: 7, sampleStride: 15)
        #expect(multi.days.count == 7)
        #expect(!multi.timeline.t.isEmpty)
        #expect(multi.days[0].sDAT < multi.days[6].sDAT)
        #expect(multi.days[6].sDAT > 1.25)
        // Tolerance across 7 daily 40 mg doses trims later-day Mood peaks.
        #expect(multi.days[6].moodMax < multi.days[0].moodMax)
        #expect(multi.days.allSatisfy { $0.bodyMax > 25 && $0.sleepDelayHours > 1.0 })
    }

    @Test
    func `EB-MAP v3.2 recovers personal Mood and Focus baseline offsets and rejects non-finite observations`() throws {
        let amp = try resolveCatalog("amphetamine").params
        let agent = [EffectAgent(params: amp, doseMg: 20)]
        let truth = EffectEngine.simulate(agents: agent, options: .init(tMax: 16))
        let trueMoodBase = -0.18
        let trueFocusBase = -0.50

        let sessions = (0 ..< 5).map { _ in
            PersonalPKUpdater.SessionRecord(
                agents: agent,
                checkIns: [2.0, 5.0].map { h in
                    PersonalPKUpdater.CheckInPoint(
                        hoursSinceStart: h,
                        mood: valueAt(truth, \.eu, hour: h) + trueMoodBase,
                        focus: valueAt(truth, \.drive, hour: h) + trueFocusBase,
                        prompted: true,
                    )
                },
            )
        }

        let fit = PersonalPKUpdater.fit(sessions: sessions)
        #expect(fit.converged)
        #expect(fit.status == .converged)
        #expect(fit.observationsUsed == 20)
        #expect(isClose(fit.individual.etaMoodBase, -0.1093, 0.02))
        #expect(isClose(fit.individual.etaFocusBase, -0.1962, 0.02))

        // Non-finite guard filters NaN / Inf observations safely without crashing or corrupting state.
        let bad = PersonalPKUpdater.fit(sessions: [
            PersonalPKUpdater.SessionRecord(
                agents: agent,
                deltaHR: [.init(hoursSinceStart: 2.0, deltaBpm: .nan)],
            ),
        ])
        #expect(bad.status == .noObservations)
        #expect(!bad.converged)
        #expect(bad.individual == .population)
    }

    @Test
    func `7-day simulateMultiDay marks zero-dose days as baseline-only even with calibrated mood and focus offsets`() {
        // Doses only on day 4 (Wed) and day 7 (Sat), leaving days 1-3 (Sun-Tue) sober.
        let history = [
            EffectToleranceEngine.HistoricalDose(substance: "amphetamine", mg: 20, hours: 3.0 * 24.0 + 9.0),
            EffectToleranceEngine.HistoricalDose(substance: "amphetamine", mg: 20, hours: 6.0 * 24.0 + 9.0),
        ]
        let calibrated = EffectIndividualParams(etaMoodBase: 0.22, etaFocusBase: 0.35)
        let multi = EffectToleranceEngine.simulateMultiDay(
            history: history,
            windowDays: 7,
            sampleStride: 15,
            individual: calibrated,
        )
        #expect(multi.days.count == 7)
        // Sober days 1-3 have no active modeled substance despite positive personal baseline offsets.
        for dayIndex in 0 ..< 3 {
            #expect(!multi.days[dayIndex].hasActiveEffect, "Day \(dayIndex + 1) should be baseline-only")
            #expect(multi.days[dayIndex].bodyMax == 0)
        }
        // Dosed days 4 and 7 are active.
        #expect(multi.days[3].hasActiveEffect)
        #expect(multi.days[6].hasActiveEffect)
    }

    @Test
    func `EB-MAP Posterior counts distinct check-in notes separately from dual-slider observation count`() throws {
        let amp = try resolveCatalog("amphetamine").params
        let agent = [EffectAgent(params: amp, doseMg: 20)]
        let truth = EffectEngine.simulate(agents: agent, options: .init(tMax: 16))
        // 3 check-in notes each supplying both Mood and Energy => 6 observations, 3 distinct check-ins.
        let sessions = [
            PersonalPKUpdater.SessionRecord(
                agents: agent,
                checkIns: [1.5, 3.0, 5.0].map { h in
                    PersonalPKUpdater.CheckInPoint(
                        hoursSinceStart: h,
                        mood: valueAt(truth, \.eu, hour: h) + 0.15,
                        focus: valueAt(truth, \.drive, hour: h) + 0.25,
                        prompted: true,
                    )
                },
            ),
        ]

        let fit = PersonalPKUpdater.fit(sessions: sessions)
        #expect(fit.converged)
        #expect(fit.observationsUsed == 6)
        #expect(fit.checkInObservations == 6)
        #expect(fit.checkInsUsed == 3)
        #expect(fit.displayCheckInCount == 3)
    }
}
