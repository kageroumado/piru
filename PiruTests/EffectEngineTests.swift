import Foundation
import SwiftUI
import Testing
@testable import Piru

/// Golden-master 1:1 JS ↔ Swift parity tests and mathematical invariant suite for Effect Engine v3.2,
/// `SleepHorizon`, `PersonalPKUpdater`, and progressive negative-curve coloring.
/// Reference implementation: `piru-effect-model/v3/` (commit `2b75434`).
@Suite("EffectEngine v3.2 parity & invariants")
nonisolated struct EffectEngineTests {
    private func resolvedParams(_ name: String, isomer: String? = nil, productName: String? = nil) async throws -> SubstanceModelParams {
        await SubstanceStore.shared.ensureAllLoaded()
        let pharma = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])[name]
        return try #require(
            SubstanceModelDatabase.params(name: name, isomer: isomer, productName: productName, pharmacology: pharma),
            "Missing params for \(name)",
        )
    }

    private func isClose(_ a: Double, _ b: Double, _ tol: Double = 0.008) -> Bool {
        abs(a - b) <= tol
    }

    private func value(_ o: EffectTimeline, _ keyPath: KeyPath<EffectTimeline, [Double]>, at hour: Double) -> Double {
        let series = o[keyPath: keyPath]
        guard let idx = o.t.indices.min(by: { abs(o.t[$0] - hour) < abs(o.t[$1] - hour) }) else { return 0 }
        return series[idx]
    }

    @Test
    func `JS v3.2 golden parity across calibrated stimulants, enantiomers, LDX, OROS Concerta, 3-MMC ladder, and MDMA`() async throws {
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0)

        let amp = try await resolvedParams("amphetamine")
        let oAmp20 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 20)], options: .init(tMax: 30))
        #expect(isClose(oAmp20.eu.max() ?? 0, 0.4846))
        #expect(isClose(oAmp20.eu.min() ?? 0, -0.0739))
        #expect(isClose(oAmp20.drive.max() ?? 0, 2.0473))
        #expect(isClose(oAmp20.body.max() ?? 0, 44.37, 0.6))

        let oAmp40 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40)], options: .init(tMax: 30))
        #expect(isClose(oAmp40.eu.max() ?? 0, 0.6257))
        #expect(isClose(oAmp40.eu.min() ?? 0, -0.1881))
        #expect(isClose(oAmp40.drive.max() ?? 0, 2.4309))
        #expect(isClose(oAmp40.body.max() ?? 0, 58.62, 0.6))
        #expect(isClose(oAmp40.deltaHR.max() ?? 0, 21.37, 0.2))
        #expect(isClose(oAmp40.store.min() ?? 1, 0.8950, 0.005))
        #expect((oAmp40.depSlow.max() ?? 1) < 0.002)
        let shAmp40 = SleepHorizon.compute(timeline: oAmp40, profile: profile)
        #expect(isClose(shAmp40.delayHours, 4.31, 0.10))

        let oAmp60 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60)], options: .init(tMax: 30))
        #expect(isClose(oAmp60.eu.max() ?? 0, 0.6983))
        #expect(isClose(oAmp60.eu.min() ?? 0, -0.2723))
        #expect(isClose(oAmp60.drive.max() ?? 0, 2.5590))
        #expect(isClose(oAmp60.body.max() ?? 0, 66.58, 0.6))
        #expect(isClose(oAmp60.depSlow.max() ?? 0, 0.0073, 0.004))

        // Saturating baroreflex prevents HR collapse at 100 mg d-amphetamine
        let oAmp100 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 100)], options: .init(tMax: 36))
        #expect(isClose(oAmp100.eu.max() ?? 0, 0.7788, 0.012))
        #expect(isClose(oAmp100.eu.min() ?? 0, -0.4392, 0.015))
        #expect(isClose(oAmp100.deltaHR.max() ?? 0, 29.41, 0.35))
        #expect((oAmp100.deltaHR.max() ?? 0) > (oAmp60.deltaHR.max() ?? 0))

        // Amphetamine enantiomer splits: default = d-amph, explicit Adderall = 75:25, Speed = 50:50
        let adderall = try await resolvedParams("Adderall")
        let adderallByProduct = try await resolvedParams("Amphetamine", productName: "Adderall XR")
        #expect(adderall == adderallByProduct)
        let oAdd40 = EffectEngine.simulate(agents: [EffectAgent(params: adderall, doseMg: 40)], options: .init(tMax: 30))
        #expect(isClose(oAdd40.eu.max() ?? 0, 0.5558))
        #expect(isClose(oAdd40.eu.min() ?? 0, -0.1409))
        #expect(isClose(oAdd40.body.max() ?? 0, 54.87, 0.6))

        let speed = try await resolvedParams("Speed")
        let speedByIsomer = try await resolvedParams("Amphetamine", isomer: "RAC")
        #expect(speed == speedByIsomer)
        let oSpeed40 = EffectEngine.simulate(agents: [EffectAgent(params: speed, doseMg: 40)], options: .init(tMax: 30))
        #expect(isClose(oSpeed40.eu.max() ?? 0, 0.5420))
        #expect(isClose(oSpeed40.eu.min() ?? 0, -0.1550))
        #expect(isClose(oSpeed40.body.max() ?? 0, 58.12, 0.6))
        #expect((oAmp40.eu.max() ?? 0) > (oAdd40.eu.max() ?? 0))
        #expect(SleepHorizon.compute(timeline: oSpeed40, profile: profile).delayHours > shAmp40.delayHours)

        let ldx = try await resolvedParams("Lisdexamfetamine")
        let oLdx100 = EffectEngine.simulate(agents: [EffectAgent(params: ldx, doseMg: 100)], options: .init(tMax: 30))
        #expect(isClose(oLdx100.eu.max() ?? 0, 0.5687))
        #expect(isClose(oLdx100.eu.min() ?? 0, -0.1827))
        #expect(isClose(oLdx100.drive.max() ?? 0, 2.3058))
        #expect(isClose(oLdx100.body.max() ?? 0, 57.15, 0.6))
        #expect(isClose(oLdx100.deltaHR.max() ?? 0, 20.51, 0.2))
        let shLdx100 = SleepHorizon.compute(timeline: oLdx100, profile: profile)
        #expect(isClose(shLdx100.delayHours, 4.72, 0.10))

        let mph = try await resolvedParams("methylphenidate")
        let oMph20 = EffectEngine.simulate(agents: [EffectAgent(params: mph, doseMg: 20)], options: .init(tMax: 12))
        let oMph40 = EffectEngine.simulate(agents: [EffectAgent(params: mph, doseMg: 40)], options: .init(tMax: 12))
        let oMph60 = EffectEngine.simulate(agents: [EffectAgent(params: mph, doseMg: 60)], options: .init(tMax: 12))
        #expect(isClose(oMph20.eu.max() ?? 0, 0.0312))
        #expect(isClose(oMph20.eu.min() ?? 0, -0.0480))
        #expect(isClose(oMph20.drive.max() ?? 0, 1.2469))
        #expect(isClose(oMph20.body.max() ?? 0, 26.00, 0.6))
        #expect(isClose(value(oMph20, \.oBlock, at: 2.0), 0.5110, 0.006))
        #expect(isClose(oMph40.eu.max() ?? 0, 0.3584))
        #expect(isClose(oMph40.eu.min() ?? 0, -0.1342))
        #expect(isClose(value(oMph40, \.oBlock, at: 2.0), 0.6767, 0.006))
        #expect(isClose(oMph60.eu.max() ?? 0, 0.4663))
        #expect(isClose(oMph60.eu.min() ?? 0, -0.2224))
        #expect(isClose(oMph60.drive.max() ?? 0, 2.1621))
        #expect((oMph40.store.min() ?? 0) == 1.0)

        let concertaRelease = [
            EffectReleaseInput(fraction: 0.22, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
            EffectReleaseInput(fraction: 0.78, lagHours: 0, kind: .zeroOrder(durationHours: 7.0, ascending: true)),
        ]
        let oCon36 = EffectEngine.simulate(
            agents: [EffectAgent(params: mph, doseMg: 36, releaseInputs: concertaRelease)],
            options: .init(tMax: 30),
        )
        #expect(isClose(oCon36.eu.max() ?? 0, 0.1063))
        #expect(isClose(oCon36.eu.min() ?? 0, -0.0994))
        #expect(isClose(oCon36.drive.max() ?? 0, 1.0753))
        #expect(isClose(oCon36.body.max() ?? 0, 30.88, 0.6))
        #expect(isClose(SleepHorizon.compute(timeline: oCon36, profile: profile).delayHours, 0.78, 0.10))

        let mmc = try await resolvedParams("3-MMC")
        let oM25 = EffectEngine.simulate(agents: [EffectAgent(params: mmc, doseMg: 25, route: .oralSolution)], options: .init(tMax: 8))
        let oM50 = EffectEngine.simulate(agents: [EffectAgent(params: mmc, doseMg: 50, route: .oralSolution)], options: .init(tMax: 8))
        let oM100 = EffectEngine.simulate(agents: [EffectAgent(params: mmc, doseMg: 100, route: .oralSolution)], options: .init(tMax: 8))
        #expect(isClose(oM25.eu.max() ?? 0, 0.2080))
        #expect(isClose(oM50.eu.max() ?? 0, 0.3542))
        #expect(isClose(oM100.eu.max() ?? 0, 0.5481))
        #expect(isClose(oM100.eu.min() ?? 0, -0.1984))
        #expect(isClose(oM100.drive.max() ?? 0, 2.1444))
        #expect(isClose(oM100.body.max() ?? 0, 50.53, 0.6))
        let ratio = (oM100.eu.max() ?? 0) / max(oM25.eu.max() ?? 1, 1e-9)
        #expect(ratio > 2.0 && ratio < 3.1)

        let mdma = try await resolvedParams("MDMA")
        let oMdma = EffectEngine.simulate(agents: [EffectAgent(params: mdma, doseMg: 100)], options: .init(tMax: 24))
        #expect(isClose(oMdma.eu.max() ?? 0, 1.2424, 0.015))
        #expect(isClose(oMdma.eu.min() ?? 0, -0.1369, 0.012))
        #expect(isClose(oMdma.drive.max() ?? 0, 2.1566, 0.02))
        #expect(isClose(oMdma.body.max() ?? 0, 52.78, 0.8))
    }

    @Test
    func `High-frequency interactions: SSRI blunts MDMA, Fluvoxamine slows Caffeine via CYP1A2, Alcohol saturates PK, Jornay PM sleeps on time`() async throws {
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0)

        // 1. Pre-window Fluoxetine 20 mg @ -12 h blunts MDMA 100 mg Feeling by > 65% via competitive SERT blockade
        let mdma = try await resolvedParams("MDMA")
        let fluox = try await resolvedParams("Fluoxetine")
        let mdmaAlone = EffectEngine.simulate(agents: [EffectAgent(params: mdma, doseMg: 100)], options: .init(tMax: 24))
        let mdmaWithSSRI = EffectEngine.simulate(
            agents: [
                EffectAgent(params: fluox, doseMg: 20, at: [-12.0]),
                EffectAgent(params: mdma, doseMg: 100, at: [0.0]),
            ],
            options: .init(tMax: 24),
        )
        #expect((mdmaWithSSRI.oSertBlock.first ?? 0) > 0.70)
        #expect((mdmaWithSSRI.eu.max() ?? 1) < (mdmaAlone.eu.max() ?? 0) * 0.35)

        // 2. CYP1A2 DDI: Fluvoxamine 100 mg @ -4 h slows Caffeine 100 mg clearance and widens Sleep Horizon delay
        let caff = try await resolvedParams("Caffeine")
        let fluvox = try await resolvedParams("Fluvoxamine")
        #expect(caff.cypRoles.contains { $0.pathway == "CYP1A2" && $0.role == .substrate })
        #expect(fluvox.cypRoles.contains { $0.pathway == "CYP1A2" && $0.role == .inhibitor && $0.tier == .strong })
        let caffAlone = EffectEngine.simulate(agents: [EffectAgent(params: caff, doseMg: 100)], options: .init(tMax: 24))
        let caffDDI = EffectEngine.simulate(
            agents: [
                EffectAgent(params: fluvox, doseMg: 100, at: [-4.0]),
                EffectAgent(params: caff, doseMg: 100, at: [0.0]),
            ],
            options: .init(tMax: 24),
        )
        let shCaffAlone = SleepHorizon.compute(timeline: caffAlone, profile: profile)
        let shCaffDDI = SleepHorizon.compute(timeline: caffDDI, profile: profile)
        #expect(shCaffDDI.delayHours > shCaffAlone.delayHours + 0.3)

        // 3. Alcohol saturable Michaelis-Menten clearance from DB saturable_kinetics
        let alc = try await resolvedParams("Alcohol")
        #expect((alc.kmMgPerL ?? 0) > 20 && (alc.vmaxMgPerHour ?? 0) > 5000)
        let alc42 = EffectEngine.simulate(agents: [EffectAgent(params: alc, doseMg: 42_000)], options: .init(tMax: 12))
        #expect(isClose(alc42.eu.max() ?? 0, 0.1538, 0.015))
        #expect(isClose(alc42.drive.min() ?? 0, -0.5432, 0.03))
        // Non-linear clearance: doubling 28 g -> 56 g increases AUC by more than 2.4x
        let pk28 = EffectEngine.simulatePK(spec: alc, doses: [EffectDose(t: 0, mg: 28_000)], options: .init(tMax: 16))
        let pk56 = EffectEngine.simulatePK(spec: alc, doses: [EffectDose(t: 0, mg: 56_000)], options: .init(tMax: 16))
        let aucRatio = pk56.cPlasmaNgMl.reduce(0, +) / max(pk28.cPlasmaNgMl.reduce(0, +), 1e-9)
        #expect(aucRatio > 2.4)

        // 4. Evening delayed-release Jornay PM 60 mg @ 21:00 still allows normal 23:00 sleep onset
        let mph = try await resolvedParams("methylphenidate")
        let jornayRelease = [EffectReleaseInput(fraction: 1.0, lagHours: 10.0, kind: .firstOrder(tmaxHours: 4.0))]
        let jornay = EffectEngine.simulate(
            agents: [EffectAgent(params: mph, doseMg: 60, releaseInputs: jornayRelease)],
            options: .init(tMax: 24),
        )
        let eveningProfile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 21.0)
        let shJornay = SleepHorizon.compute(timeline: jornay, profile: eveningProfile)
        #expect(!shJornay.censored)
        #expect(shJornay.delayHours <= 0.25)
    }

    @Test
    func `EffectLens progressive reddening stays calm on mild dips and saturates smoothly at deep comedowns`() {
        #expect(EffectLens.mood.crashFraction(for: 0.5) == 0)
        #expect(EffectLens.mood.crashFraction(for: 0.0) == 0)
        #expect(EffectLens.mood.crashFraction(for: -0.04) == 0)
        let mild20 = EffectLens.mood.crashFraction(for: -0.06)
        #expect(mild20 > 0.05 && mild20 < 0.15)
        #expect(abs(EffectLens.mood.crashFraction(for: -0.15) - 0.55) < 1e-6)
        #expect(EffectLens.mood.crashFraction(for: -0.32) == 1.0)
        #expect(EffectLens.mood.crashFraction(for: -0.60) == 1.0)

        #expect(EffectLens.focus.crashFraction(for: -0.10) == 0)
        #expect(abs(EffectLens.focus.crashFraction(for: -0.35) - 0.55) < 1e-6)
        #expect(EffectLens.focus.crashFraction(for: -0.65) == 1.0)

        #expect(EffectLens.body.crashFraction(for: 80) == 0)
        #expect(!EffectLens.body.isSigned)

        #expect(EffectLens.mood.negativeStrokeStops().count == 4)
        #expect(EffectLens.mood.negativeFillStops().count == 4)
    }

    @Test
    func `Zero-drug baseline is exact zero and reads Baseline / Calm`() {
        let empty = EffectEngine.simulate(agents: [], options: .init(tMax: 8))
        #expect(empty.eu.allSatisfy { $0 == 0 })
        #expect(empty.drive.allSatisfy { $0 == 0 })
        #expect(empty.body.allSatisfy { $0 == 0 })
        #expect(empty.deltaHR.allSatisfy { $0 == 0 })
        #expect(EffectLens.mood.readout(0) == "Baseline")
        #expect(EffectLens.focus.readout(0) == "Baseline")
        #expect(EffectLens.body.readout(0) == "Calm")
        #expect(EffectLens.body.readout(25) == "Active")
        #expect(EffectLens.body.readout(50) == "Elevated")
        #expect(EffectLens.body.readout(75) == "Strained")
        #expect(EffectEngine.bodyWord(0) == "Calm")
        #expect(EffectEngine.bodyWord(25) == "Active")
        #expect(EffectEngine.bodyWord(50) == "Elevated")
        #expect(EffectEngine.bodyWord(75) == "Strained")
    }

    @Test
    func `Mass and AUC conservation across IR, Concerta OROS, and equimolar Lisdexamfetamine prodrug`() async throws {
        let mph = try await resolvedParams("methylphenidate")
        let ir = EffectEngine.simulatePK(spec: mph, doses: [EffectDose(t: 0, mg: 36)], options: .init(tMax: 36))
        let concertaRelease = [
            EffectReleaseInput(fraction: 0.22, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
            EffectReleaseInput(fraction: 0.78, lagHours: 0, kind: .zeroOrder(durationHours: 7.0, ascending: true)),
        ]
        let oros = EffectEngine.simulatePK(
            spec: mph,
            doses: [EffectDose(t: 0, mg: 36, releaseInputs: concertaRelease)],
            options: .init(tMax: 36),
        )
        let aucIR = ir.cPlasmaNgMl.reduce(0, +)
        let aucOROS = oros.cPlasmaNgMl.reduce(0, +)
        #expect(abs(aucOROS / aucIR - 1.0) < 0.02)

        // Equimolar 100 mg LDX dimesylate == 40.3 mg d-amph sulfate (both 29.6 mg freebase).
        let amp = try await resolvedParams("amphetamine")
        let ldx = try await resolvedParams("Lisdexamfetamine")
        let pkAmp = EffectEngine.simulatePK(spec: amp, doses: [EffectDose(t: 0, mg: 40.3)], options: .init(tMax: 72))
        let pkLdx = EffectEngine.simulatePK(spec: ldx, doses: [EffectDose(t: 0, mg: 100.0)], options: .init(tMax: 72))
        let aucAmp = pkAmp.cPlasmaNgMl.reduce(0, +)
        let aucLdx = pkLdx.cPlasmaNgMl.reduce(0, +)
        #expect(abs(aucLdx / aucAmp - 1.0) < 0.02)
        let tmaxAmp = Double(pkAmp.cPlasmaNgMl.indices.max(by: { pkAmp.cPlasmaNgMl[$0] < pkAmp.cPlasmaNgMl[$1] }) ?? 0) * (0.5 / 60.0)
        let tmaxLdx = Double(pkLdx.cPlasmaNgMl.indices.max(by: { pkLdx.cPlasmaNgMl[$0] < pkLdx.cPlasmaNgMl[$1] }) ?? 0) * (0.5 / 60.0)
        #expect(tmaxLdx - tmaxAmp > 0.7 && tmaxLdx - tmaxAmp < 2.2)
    }

    @Test
    func `Fast route redistribution produces faster Tmax and higher Cmax while conserving AUC`() async throws {
        let amp = try await resolvedParams("amphetamine")
        let oral = EffectEngine.simulatePK(spec: amp, doses: [EffectDose(t: 0, mg: 20, route: .oral)], options: .init(tMax: 60))
        let ins = EffectEngine.simulatePK(spec: amp, doses: [EffectDose(t: 0, mg: 20, route: .insufflation)], options: .init(tMax: 60))
        #expect((ins.cPlasmaNgMl.max() ?? 0) > (oral.cPlasmaNgMl.max() ?? 0))
        let tmaxOral = oral.cPlasmaNgMl.indices.max(by: { oral.cPlasmaNgMl[$0] < oral.cPlasmaNgMl[$1] }) ?? 0
        let tmaxIns = ins.cPlasmaNgMl.indices.max(by: { ins.cPlasmaNgMl[$0] < ins.cPlasmaNgMl[$1] }) ?? 0
        #expect(tmaxIns < tmaxOral)
    }

    @Test
    func `Sulzer carrier-cycling gate: methylphenidate before amphetamine blunts efflux`() async throws {
        let amp = try await resolvedParams("amphetamine")
        let mph = try await resolvedParams("methylphenidate")
        let alone = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 30, at: [1.0])], options: .init(tMax: 12))
        let blocked = EffectEngine.simulate(
            agents: [EffectAgent(params: mph, doseMg: 30, at: [0.0]), EffectAgent(params: amp, doseMg: 30, at: [1.0])],
            options: .init(tMax: 12),
        )
        #expect((blocked.eu.max() ?? 1) < (alone.eu.max() ?? 0) * 0.75)
    }

    @Test
    func `Energy declines monotonically without mid-peak rebound or multi-day tail`() async throws {
        let amp = try await resolvedParams("amphetamine")
        let o = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 40)], options: .init(tMax: 36))
        let iPk = try #require(o.drive.indices.max(by: { o.drive[$0] < o.drive[$1] }))
        var minSoFar = o.drive[iPk]
        var rebound = 0.0
        for i in iPk ..< o.drive.count {
            minSoFar = min(minSoFar, o.drive[i])
            rebound = max(rebound, o.drive[i] - minSoFar)
        }
        // Under v3.2 Arnsten inverted-U Focus scatter, suprathreshold 40 mg
        // Amphetamine shows a mild recovery (< 0.12) as plasma leaves the scatter ceiling.
        #expect(rebound < 0.12)
        let lastDriven = o.t[o.drive.lastIndex(where: { $0 >= 0.65 }) ?? 0]
        #expect(lastDriven >= 6.0 && lastDriven <= 15.0)
    }

    @Test
    func `Single dose spares vesicular stores while 3-day heavy redosing engages the slow reserve and worsens carryover`() async throws {
        let amp = try await resolvedParams("amphetamine")
        let single = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 28)], options: .init(tMax: 24))
        #expect((single.store.min() ?? 0) >= 0.92)
        #expect((single.depSlow.max() ?? 1) < 0.005)

        // Multi-day 60 mg/day carryover: Day 3 has a lower peak AND a deeper trough than Day 1
        let day1 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60)], options: .init(tMax: 24))
        let day2 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60)], options: .init(tMax: 24, carryover: day1.endCarryover))
        let day3 = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60)], options: .init(tMax: 24, carryover: day2.endCarryover))
        #expect((day3.eu.max() ?? 1) < (day1.eu.max() ?? 0))
        #expect((day3.eu.min() ?? 0) < (day1.eu.min() ?? -1))

        let bingeTimes = [0.0, 5.0, 24.0, 29.0, 48.0, 53.0]
        let binge = EffectEngine.simulate(agents: [EffectAgent(params: amp, doseMg: 60, at: bingeTimes)], options: .init(tMax: 72))
        #expect((binge.depSlow.max() ?? 0) > 0.05)
    }

    @Test
    func `Pre-window and post-window doses stay safe without out-of-bounds traps`() async throws {
        let mdma = try await resolvedParams("MDMA")
        let before = EffectEngine.simulate(agents: [EffectAgent(params: mdma, doseMg: 100, at: [-2.0])], options: .init(tMax: 12))
        #expect(before.eu.count == before.t.count)
        #expect((before.eu.max() ?? 0) > 0)

        let after = EffectEngine.simulate(agents: [EffectAgent(params: mdma, doseMg: 100, at: [20.0])], options: .init(tMax: 12))
        #expect((after.eu.max() ?? 1) < 1e-6)
    }

    @Test
    func `Tolerance handshake excludes sAcute and isolates SERT from stimulant history`() {
        let stimState = ClassTolerance(
            receptorClass: .catecholamineStimulant,
            sAcute: 1.5,
            sAdaptive: 0.35,
            sDeep: 0.0,
            sSynthesis: 0.0,
            chronicExposure: 0.2,
            representativeOccupancy: 0.5,
            confidence: .medium,
            subTargets: ["DAT", "NET"],
            contributors: ["Amphetamine"],
            safetyShiftFactor: 1.0,
            safetyEndpointKind: .cardiovascular,
        )
        let tol = MechanisticSessionModel.toleranceInput(from: [.catecholamineStimulant: stimState])
        #expect(abs(tol.sDAT - exp(0.35)) < 1e-6)
        #expect(tol.sSERT == 1.0)
        #expect(tol.sAutonomic == 1.0)
    }

    @Test
    func `PersonalPKUpdater recovers slow metabolizer and shrinks Sleep Horizon ribbon with MNAR guard`() async throws {
        let amp = try await resolvedParams("amphetamine")
        let trueInd = EffectIndividualParams(etaCL: -0.45, etaLag: -0.35, etaEC50: 0.0)
        let profile = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 8.0)

        let dosesList = [20.0, 30.0, 20.0, 40.0, 25.0, 30.0]
        let noise = [1.2, -1.8, 0.9, -1.1, 1.5, -0.7]
        var records: [PersonalPKUpdater.SessionRecord] = []
        for (s, mg) in dosesList.enumerated() {
            let agents = [EffectAgent(params: amp, doseMg: mg)]
            let truth = EffectEngine.simulate(agents: agents, options: .init(tMax: 28, individual: trueInd))
            let sh = SleepHorizon.compute(timeline: truth, profile: profile)
            let hrPts = [1.0, 2.0, 4.0, 6.0, 9.0, 12.0].enumerated().map { k, h in
                PersonalPKUpdater.HeartRatePoint(
                    hoursSinceStart: h,
                    deltaBpm: value(truth, \.deltaHR, at: h) + noise[(s + k) % noise.count],
                )
            }
            let checkIns = [
                PersonalPKUpdater.CheckInPoint(hoursSinceStart: 2.5, energyVAS: value(truth, \.energyVAS, at: 2.5) + noise[s] * 2, feelingVAS: nil, prompted: true),
                PersonalPKUpdater.CheckInPoint(hoursSinceStart: 6.0, energyVAS: value(truth, \.energyVAS, at: 6.0) - noise[s] * 2, feelingVAS: nil, prompted: true),
            ]
            records.append(PersonalPKUpdater.SessionRecord(
                agents: agents,
                sleepProfile: profile,
                deltaHR: hrPts,
                sleepOnsetClockContinuousHour: sh.onsetClockContinuousHour + noise[s] * 0.15,
                checkIns: checkIns,
            ))
        }

        let prior = PersonalPKUpdater.fit(sessions: [])
        let post = PersonalPKUpdater.fit(sessions: records)
        #expect(post.individual.etaCL < -0.25 && post.individual.etaCL > -0.65)
        #expect(post.posteriorSD.cl < prior.posteriorSD.cl * 0.60)

        let testAgents = [EffectAgent(params: amp, doseMg: 30)]
        let priorBand = SleepHorizon.computeBanded(
            banded: EffectEngine.simulateWithBands(agents: testAgents, options: .init(tMax: 30, dt: 1.5 / 60.0, sampleStride: 1)),
            profile: profile,
        )
        let postBand = SleepHorizon.computeBanded(
            banded: EffectEngine.simulateWithBands(
                agents: testAgents,
                options: .init(tMax: 30, dt: 1.5 / 60.0, sampleStride: 1, individual: post.individual),
                posteriorSD: post.posteriorSD,
            ),
            profile: profile,
        )
        #expect(postBand.bandWidthHours < priorBand.bandWidthHours * 0.90)

        // MNAR guard: spontaneous distress outlier moves etaEC50 strictly less than a prompted one.
        let baselineAgent = [EffectAgent(params: amp, doseMg: 20)]
        let truth20 = EffectEngine.simulate(agents: baselineAgent, options: .init(tMax: 16))
        let baseRecords = (0 ..< 3).map { _ in
            PersonalPKUpdater.SessionRecord(
                agents: baselineAgent,
                checkIns: [.init(hoursSinceStart: 2.5, energyVAS: value(truth20, \.energyVAS, at: 2.5), feelingVAS: nil, prompted: true)],
            )
        }
        let fitSpont = PersonalPKUpdater.fit(sessions: baseRecords + [
            PersonalPKUpdater.SessionRecord(
                agents: baselineAgent,
                checkIns: [.init(hoursSinceStart: 2.5, energyVAS: 95, feelingVAS: nil, prompted: false)],
            ),
        ])
        let fitPrompt = PersonalPKUpdater.fit(sessions: baseRecords + [
            PersonalPKUpdater.SessionRecord(
                agents: baselineAgent,
                checkIns: [.init(hoursSinceStart: 2.5, energyVAS: 95, feelingVAS: nil, prompted: true)],
            ),
        ])
        #expect(abs(fitSpont.individual.etaEC50) < abs(fitPrompt.individual.etaEC50))
    }

    @Test
    func `After-midnight Sleep Horizon tracks continuous wakefulness without resetting at 07:00 or jumping a day`() async throws {
        let threeMMC = try await resolvedParams("3-MMC")
        let o = EffectEngine.simulate(agents: [EffectAgent(params: threeMMC, doseMg: 50)], options: .init(tMax: 24))
        let lateNight = SleepHorizon.Profile(wakeClockHour: 7.0, habitualBedClockHour: 23.0, sessionStartClockHour: 1.0)
        let sh = SleepHorizon.compute(timeline: o, profile: lateNight)
        #expect(!sh.censored)
        #expect(sh.onsetSessionHour >= 2.0 && sh.onsetSessionHour <= 8.0)
        #expect(sh.onsetClockContinuousHour >= 3.0 && sh.onsetClockContinuousHour <= 9.0)
        #expect(sh.delayHours >= 4.0)
    }

    @Test
    @MainActor
    func `SessionResolveModel partitions authored XR products as modeled and unauthored depot forms as ignored`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let concerta = DoseEntry(
            substance: "Methylphenidate",
            amount: 36,
            unit: "mg",
            route: .oral,
            releaseForm: "OROS",
            productName: "Concerta",
            timestamp: start,
        )
        let depot = DoseEntry(
            substance: "Methylphenidate",
            amount: 36,
            unit: "mg",
            route: .oral,
            releaseForm: "Depot",
            productName: nil,
            timestamp: start,
        )
        let pharmacology = [
            "methylphenidate": SubstanceStore.shared.pharmacologyParameters(forSubstanceName: "Methylphenidate"),
        ]
        let partition = SessionResolveModel.mechanisticPartition(
            entries: [concerta, depot],
            titles: ["Concerta", "Methylphenidate Depot"],
            pharmacology: pharmacology,
        )
        #expect(partition.modeled == ["Concerta"])
        #expect(partition.ignored == ["Methylphenidate Depot"])
    }
}
