import Foundation
import Testing
@testable import Piru

/// `EffectEngine.buildAgentPKState` fills one mass-conserving input array per route
/// group, one dose at a time. These pin what that array holds: the dose's whole
/// absorbed mass, nothing that depends on where the window ends, and nothing from
/// the dose beside it.
@Suite("EffectEngine PK input build")
nonisolated struct EffectEnginePKInputTests {
    private static let dt = 0.5 / 60.0

    /// A linear one-compartment spec: no Michaelis-Menten ceiling, so each dose's
    /// contribution to the central compartment is independent of every other's and
    /// the trajectories of two doses add. The sub-step count `stepAgentPK` picks is
    /// a function of the rate constants alone, so every run below integrates on the
    /// same grid and the sum is exact to rounding.
    private func linearSpec(isProdrug: Bool = false) -> SubstanceModelParams {
        SubstanceModelParams(
            ke: 0.2,
            ka: 1.1,
            refDoseMg: 20,
            mw: 200,
            freebaseFraction: 0.8,
            fu: 0.7,
            vdF_L: 300,
            isProdrug: isProdrug,
        )
    }

    private func sample(_ pk: EffectEngine.PKTrajectory, atHour hour: Double) -> Double {
        pk.cPlasmaNgMl[Int((hour / Self.dt).rounded())]
    }

    /// Trapezoidal ng/mL·h over the whole sampled window.
    private func auc(_ samples: [Double]) -> Double {
        guard samples.count > 1 else { return 0 }
        var sum = (samples[0] + samples[samples.count - 1]) / 2
        for i in 1 ..< (samples.count - 1) { sum += samples[i] }
        return sum * Self.dt
    }

    @Test
    func `Doses sharing a route group add up`() {
        let spec = linearSpec()
        let options = EffectSimulationOptions(tMax: 36)
        let times = [0.0, 4.0, 9.5]
        let together = EffectEngine.simulatePK(
            spec: spec, doses: times.map { EffectDose(t: $0, mg: 20) }, options: options,
        )
        var apart = [Double](repeating: 0, count: together.cPlasmaNgMl.count)
        for t in times {
            let one = EffectEngine.simulatePK(spec: spec, doses: [EffectDose(t: t, mg: 20)], options: options)
            #expect(one.cPlasmaNgMl.count == apart.count)
            for i in apart.indices { apart[i] += one.cPlasmaNgMl[i] }
        }
        let peak = together.cPlasmaNgMl.max() ?? 0
        #expect(peak > 1)
        var worst = 0.0
        for i in together.cPlasmaNgMl.indices {
            worst = max(worst, abs(together.cPlasmaNgMl[i] - apart[i]))
        }
        #expect(worst <= peak * 1e-9, "off by \(worst) of \(peak) ng/mL")
    }

    @Test
    func `Each route keeps its own group and neither leaks into the other`() {
        let spec = linearSpec()
        let options = EffectSimulationOptions(tMax: 36)
        let doses = [
            EffectDose(t: 0, mg: 20, route: .oral),
            EffectDose(t: 1, mg: 10, route: .insufflation),
            EffectDose(t: 5.25, mg: 20, route: .oral),
        ]
        let together = EffectEngine.simulatePK(spec: spec, doses: doses, options: options)
        var apart = [Double](repeating: 0, count: together.cPlasmaNgMl.count)
        for dose in doses {
            let one = EffectEngine.simulatePK(spec: spec, doses: [dose], options: options)
            for i in apart.indices { apart[i] += one.cPlasmaNgMl[i] }
        }
        let peak = together.cPlasmaNgMl.max() ?? 0
        #expect(peak > 1)
        var worst = 0.0
        for i in together.cPlasmaNgMl.indices {
            worst = max(worst, abs(together.cPlasmaNgMl[i] - apart[i]))
        }
        #expect(worst <= peak * 1e-9, "off by \(worst) of \(peak) ng/mL")
    }

    @Test
    func `A longer window leaves the earlier samples untouched`() {
        let fixtures: [(String, SubstanceModelParams, [EffectReleaseInput]?)] = [
            ("immediate release", linearSpec(), nil),
            ("slow conversion", linearSpec(), [EffectReleaseInput(fraction: 1, kind: .firstOrderHalfLife(hours: 11.7))]),
            ("prodrug", linearSpec(isProdrug: true), nil),
            ("two beads", linearSpec(), [
                EffectReleaseInput(fraction: 0.3, kind: .firstOrder(tmaxHours: 1.5)),
                EffectReleaseInput(fraction: 0.7, lagHours: 4, kind: .firstOrder(tmaxHours: 2.0)),
            ]),
        ]
        for (name, spec, releaseInputs) in fixtures {
            let doses = [
                EffectDose(t: 0, mg: 20, releaseInputs: releaseInputs),
                EffectDose(t: 6, mg: 20, releaseInputs: releaseInputs),
            ]
            let short = EffectEngine.simulatePK(spec: spec, doses: doses, options: .init(tMax: 24))
            let long = EffectEngine.simulatePK(spec: spec, doses: doses, options: .init(tMax: 96))
            #expect(long.cPlasmaNgMl.count > short.cPlasmaNgMl.count, "\(name)")
            var mismatches = 0
            for i in short.cPlasmaNgMl.indices where short.cPlasmaNgMl[i] != long.cPlasmaNgMl[i] {
                mismatches += 1
            }
            #expect(mismatches == 0, "\(name)")
            #expect((short.cPlasmaNgMl.max() ?? 0) > 1, "\(name)")
        }
    }

    @Test
    func `A dose's whole absorbed mass reaches the central compartment`() {
        // Each window is long enough for the gut to empty at that fixture's own rate,
        // so what the central compartment took in is the dose's whole absorbed mass:
        // anything the absorption loop stopped short of would show up as a shortfall.
        let fixtures: [(String, SubstanceModelParams, [EffectReleaseInput]?, Double)] = [
            ("immediate release", linearSpec(), nil, 72),
            ("osmotic core", linearSpec(), [EffectReleaseInput(fraction: 1, kind: .zeroOrder(durationHours: 8, ascending: true))], 72),
            ("flat core", linearSpec(), [EffectReleaseInput(fraction: 1, kind: .zeroOrder(durationHours: 8))], 72),
            ("slow conversion", linearSpec(), [EffectReleaseInput(fraction: 1, kind: .firstOrderHalfLife(hours: 11.7))], 336),
            ("prodrug", linearSpec(isProdrug: true), nil, 96),
            ("overcoat plus core", linearSpec(), [
                EffectReleaseInput(fraction: 0.22, kind: .firstOrder(tmaxHours: 1.3)),
                EffectReleaseInput(fraction: 0.78, kind: .zeroOrder(durationHours: 7, ascending: true)),
            ], 96),
        ]
        for (name, spec, releaseInputs, tMax) in fixtures {
            let pk = EffectEngine.simulatePK(
                spec: spec,
                doses: [EffectDose(t: 0, mg: 20, releaseInputs: releaseInputs)],
                options: .init(tMax: tMax),
            )
            let last = pk.cPlasmaNgMl[pk.cPlasmaNgMl.count - 1]
            // ∫u = ac(T) + ke·∫ac for a one-compartment central compartment, in mg.
            let recovered = (auc(pk.cPlasmaNgMl) * spec.ke + last) * spec.vdF_L / 1_000
            let absorbed = 20 * spec.freebaseFraction
            #expect(abs(recovered / absorbed - 1) < 0.005, "\(name) recovered \(recovered) of \(absorbed) mg")
        }
    }

    @Test
    func `A slowly absorbed fraction still sets the terminal slope`() {
        // Absorption at a 11.7 h half-life is slower than the 3.5 h elimination, so
        // the decline is the gut's, not the blood's — and only for as long as the
        // input array is still being fed.
        let pk = EffectEngine.simulatePK(
            spec: linearSpec(),
            doses: [EffectDose(
                t: 0, mg: 20, releaseInputs: [EffectReleaseInput(fraction: 1, kind: .firstOrderHalfLife(hours: 11.7))],
            )],
            options: .init(tMax: 120),
        )
        let early = sample(pk, atHour: 48)
        let late = sample(pk, atHour: 96)
        #expect(early > 0 && late > 0)
        let apparentHalfLife = log(2) * 48 / log(early / late)
        #expect(abs(apparentHalfLife - 11.7) < 0.6, "terminal half-life \(apparentHalfLife) h")
    }

    @Test
    func `A session run reads the same plasma as the standalone trajectory`() {
        // `simulate` and `simulatePK` step the same integrator; with no CYP role to
        // scale clearance, a multi-dose day must come out identically on both paths.
        let spec = linearSpec()
        let doses = [
            EffectDose(t: 0, mg: 20),
            EffectDose(t: 4.5, mg: 10, route: .insufflation),
            EffectDose(t: 11, mg: 20, releaseInputs: [EffectReleaseInput(fraction: 1, kind: .zeroOrder(durationHours: 8, ascending: true))]),
        ]
        let timeline = EffectEngine.simulate(
            agents: [EffectAgent(params: spec, doses: doses)],
            options: .init(tMax: 30, sampleStride: 1),
        )
        let pk = EffectEngine.simulatePK(spec: spec, doses: doses, options: .init(tMax: 30))
        #expect(timeline.cPlasmaNgMl.count == pk.cPlasmaNgMl.count)
        let peak = pk.cPlasmaNgMl.max() ?? 0
        #expect(peak > 1)
        var worst = 0.0
        for i in timeline.cPlasmaNgMl.indices where i < pk.cPlasmaNgMl.count {
            worst = max(worst, abs(timeline.cPlasmaNgMl[i] - pk.cPlasmaNgMl[i]))
        }
        #expect(worst <= peak * 1e-12, "off by \(worst) of \(peak) ng/mL")
    }

    @Test
    func `A dose that never enters the blood costs nothing and changes nothing`() {
        // Topical delivers no fraction of the dose (`fMul == 0`), so its input array
        // stays flat however long the window is.
        let spec = linearSpec()
        let options = EffectSimulationOptions(tMax: 48)
        let oral = EffectEngine.simulatePK(spec: spec, doses: [EffectDose(t: 0, mg: 20)], options: options)
        let withTopical = EffectEngine.simulatePK(
            spec: spec,
            doses: [EffectDose(t: 0, mg: 20), EffectDose(t: 2, mg: 500, route: .topical)],
            options: options,
        )
        for i in oral.cPlasmaNgMl.indices {
            #expect(oral.cPlasmaNgMl[i] == withTopical.cPlasmaNgMl[i], "step \(i)")
        }
    }
}
