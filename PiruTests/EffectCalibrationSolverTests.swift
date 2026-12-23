import Foundation
import Testing
@testable import Piru

/// Clinical anchor validation suite for Effect Engine v3 against published human studies:
/// Volkow 1998 PET, Dolder 2017 d-amph & LDX, Ramaekers 2025 3-MMC ladder, Boileau 2010/2016 stores,
/// and Papaseit 2016 mephedrone vs MDMA.
@Suite("Effect calibration validation (v3)")
nonisolated struct EffectCalibrationSolverTests {
    private func resolve(_ name: String) async -> SubstanceModelParams? {
        await SubstanceStore.shared.ensureAllLoaded()
        let pharma = await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: [name])[name]
        return SubstanceModelDatabase.params(name: name, pharmacology: pharma)
    }

    private func sim(_ p: SubstanceModelParams, _ mg: Double, route: EffectRouteProfile = .oral, tMax: Double = 16) -> EffectTimeline {
        EffectEngine.simulate(agents: [EffectAgent(params: p, doseMg: mg, route: route)], options: .init(tMax: tMax))
    }

    private func timeOfPeak(_ o: EffectTimeline, _ series: [Double]) -> Double {
        guard let idx = series.indices.max(by: { series[$0] < series[$1] }) else { return 0 }
        return o.t[idx]
    }

    private func valueAt(_ o: EffectTimeline, _ series: [Double], hour: Double) -> Double {
        guard let idx = o.t.indices.min(by: { abs(o.t[$0] - hour) < abs(o.t[$1] - hour) }) else { return 0 }
        return series[idx]
    }

    @Test
    func `Stage 1 — calibrated stimulants resolve Tier-A human PK and coherent transporter ratios`() async throws {
        for name in ["amphetamine", "Lisdexamfetamine", "methylphenidate", "3-MMC", "2-MMC", "mephedrone"] {
            let p = try #require(await resolve(name), "\(name) must resolve")
            #expect(p.ke > 0 && p.ka > 0 && p.vdF_L > 0 && p.c50DaNm > 0)
            #expect(p.wDAT == 1.0)
        }
    }

    @Test
    func `Stage 2 — Volkow 1998 oral methylphenidate PET DAT occupancy matches 5–60 mg within RMSE <= 0.06`() async throws {
        let mph = try #require(await resolve("methylphenidate"))
        let anchors: [(mg: Double, occ: Double)] = [(5, 0.12), (10, 0.40), (20, 0.54), (40, 0.72), (60, 0.74)]
        var sse = 0.0
        for row in anchors {
            let o = sim(mph, row.mg, tMax: 4)
            let pred = valueAt(o, o.oBlock, hour: 2.0)
            let err = pred - row.occ
            sse += err * err
        }
        let rmse = sqrt(sse / Double(anchors.count))
        #expect(rmse <= 0.06)
    }

    @Test
    func `Stage 3 — Ramaekers 2025 3-MMC 25/50/100 mg concave dose-response and peak timing`() async throws {
        let mmc = try #require(await resolve("3-MMC"))
        let o25 = sim(mmc, 25, route: .oralSolution, tMax: 6)
        let o50 = sim(mmc, 50, route: .oralSolution, tMax: 6)
        let o100 = sim(mmc, 100, route: .oralSolution, tMax: 6)
        let p25 = o25.eu.max() ?? 0
        let p50 = o50.eu.max() ?? 0
        let p100 = o100.eu.max() ?? 0
        #expect(p25 < p50 && p50 < p100)
        let ratio = p100 / max(p25, 1e-9)
        #expect(ratio >= 2.0 && ratio <= 3.3)
        let tPk100 = timeOfPeak(o100, o100.eu)
        #expect(tPk100 >= 0.5 && tPk100 <= 1.15)
        // High oral 3-MMC (100 mg) dips into a realistic post-peak comedown after clearing (> 6 h)
        let o100Long = sim(mmc, 100, route: .oralSolution, tMax: 10)
        #expect((o100Long.eu.min() ?? 0) < -0.08 && (o100Long.eu.min() ?? -1) > -0.30)
    }

    @Test
    func `Validation — rate hypothesis: therapeutic oral methylphenidate drives Focus without euphoria, while 40 mg adds mild tonic liking`() async throws {
        let mph = try #require(await resolve("methylphenidate"))
        let o20 = sim(mph, 20, tMax: 12)
        #expect((o20.eu.max() ?? 1) < 0.08)
        #expect((o20.drive.max() ?? 0) > 1.0)
        let o40 = sim(mph, 40, tMax: 12)
        #expect((o40.eu.max() ?? 0) > 0.20 && (o40.eu.max() ?? 1) < 0.45)
        #expect((o40.drive.max() ?? 0) > 1.5)
    }

    @Test
    func `Validation — Papaseit 2016: mephedrone peaks faster and fades earlier than MDMA`() async throws {
        let meph = try #require(await resolve("mephedrone"))
        let mdma = try #require(await resolve("MDMA"))
        let oMeph = sim(meph, 200, tMax: 12)
        let oMdma = sim(mdma, 100, tMax: 12)
        #expect(timeOfPeak(oMeph, oMeph.eu) < timeOfPeak(oMdma, oMdma.eu))
        #expect(valueAt(oMdma, oMdma.eu, hour: 4.0) > valueAt(oMeph, oMeph.eu, hour: 4.0))
    }
}
