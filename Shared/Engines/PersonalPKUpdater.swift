import Foundation

/// On-device Empirical Bayes (MAP) personalization engine for `EffectEngine`.
/// Updates strictly 3 identifiable individual random effects (`etaCL`, `etaLag`, `etaEC50`) from
/// passive HealthKit ΔHR(t), HealthKit sleep onset, and user check-ins (explicitly down-weighting
/// spontaneous unprompted taps to guard against MNAR distress bias).
///
/// Outputs both the MAP point estimate and the Laplace posterior SDs so `EffectEngine.simulateWithBands`
/// and `SleepHorizon.computeBanded` narrow their 80% uncertainty ribbons as user history accumulates.
nonisolated enum PersonalPKUpdater {
    struct Config: Equatable, Sendable {
        var omegaCL = 0.30
        var omegaLag = 0.25
        var omegaEC50 = 0.28
        var sigmaHRBpm = 4.5
        var sigmaSleepHours = 0.75
        var sigmaEnergyVAS = 14.0
        var sigmaFeelingVAS = 14.0
        /// Weight applied to unprompted spontaneous check-ins (MNAR protection).
        var spontaneousWeight = 0.35
        var maxAbsEta = 1.1
    }

    struct HeartRatePoint: Hashable, Sendable {
        let hoursSinceStart: Double
        let deltaBpm: Double
    }

    struct CheckInPoint: Hashable, Sendable {
        let hoursSinceStart: Double
        let energyVAS: Double?
        let feelingVAS: Double?
        /// True for scheduled/prompted check-ins; false for spontaneous taps (down-weighted).
        let prompted: Bool
    }

    struct SessionRecord: Hashable, Sendable {
        let agents: [EffectAgent]
        let tolerance: EffectToleranceInput
        let sleepProfile: SleepHorizon.Profile
        let deltaHR: [HeartRatePoint]
        let sleepOnsetClockContinuousHour: Double?
        let checkIns: [CheckInPoint]

        init(
            agents: [EffectAgent],
            tolerance: EffectToleranceInput = .naive,
            sleepProfile: SleepHorizon.Profile = .init(),
            deltaHR: [HeartRatePoint] = [],
            sleepOnsetClockContinuousHour: Double? = nil,
            checkIns: [CheckInPoint] = [],
        ) {
            self.agents = agents
            self.tolerance = tolerance
            self.sleepProfile = sleepProfile
            self.deltaHR = deltaHR
            self.sleepOnsetClockContinuousHour = sleepOnsetClockContinuousHour
            self.checkIns = checkIns
        }
    }

    struct Posterior: Equatable, Sendable {
        let individual: EffectIndividualParams
        let posteriorSD: EffectUncertaintySD
        let sessionsUsed: Int
        let objective: Double
    }

    /// Fit MAP individual random effects and Laplace posterior SDs from historical sessions.
    static func fit(
        sessions: [SessionRecord],
        params: EffectParams = .init(),
        sleepParams: SleepHorizon.Params = .init(),
        config: Config = .init(),
    ) -> Posterior {
        guard !sessions.isEmpty else {
            return Posterior(
                individual: .population,
                posteriorSD: EffectUncertaintySD(cl: config.omegaCL, lag: config.omegaLag, ec50: config.omegaEC50),
                sessionsUsed: 0,
                objective: 0,
            )
        }

        var eta = (0.0, 0.0, 0.0)
        var lambda = 0.05
        // Smooth finite-difference step across 1-minute discrete absorption-lag grid ticks.
        let eps = 0.025
        func clamp(_ v: Double) -> Double {
            max(-config.maxAbsEta, min(config.maxAbsEta, v))
        }

        var r = residuals(eta: eta, sessions: sessions, params: params, sleepParams: sleepParams, config: config)
        var cost = r.reduce(0.0) { $0 + 0.5 * $1 * $1 }
        var lastJtJ: [[Double]]?

        for _ in 0 ..< 12 {
            let cols: [[Double]] = (0 ..< 3).map { k in
                var ep = eta, em = eta
                switch k {
                case 0: ep.0 += eps; em.0 -= eps
                case 1: ep.1 += eps; em.1 -= eps
                default: ep.2 += eps; em.2 -= eps
                }
                let rp = residuals(eta: ep, sessions: sessions, params: params, sleepParams: sleepParams, config: config)
                let rm = residuals(eta: em, sessions: sessions, params: params, sleepParams: sleepParams, config: config)
                return zip(rp, rm).map { ($0 - $1) / (2.0 * eps) }
            }

            var jtj = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
            var g = [Double](repeating: 0, count: 3)
            for a in 0 ..< 3 {
                for i in 0 ..< r.count {
                    g[a] += cols[a][i] * r[i]
                }
                for b in 0 ..< 3 {
                    var s = 0.0
                    for i in 0 ..< r.count {
                        s += cols[a][i] * cols[b][i]
                    }
                    jtj[a][b] = s
                }
            }
            lastJtJ = jtj

            var hMat = jtj
            hMat[0][0] += lambda; hMat[1][1] += lambda; hMat[2][2] += lambda
            let hInv = invert3x3(hMat)
            let d0 = -(hInv[0][0] * g[0] + hInv[0][1] * g[1] + hInv[0][2] * g[2])
            let d1 = -(hInv[1][0] * g[0] + hInv[1][1] * g[1] + hInv[1][2] * g[2])
            let d2 = -(hInv[2][0] * g[0] + hInv[2][1] * g[1] + hInv[2][2] * g[2])

            let cand = (clamp(eta.0 + d0), clamp(eta.1 + d1), clamp(eta.2 + d2))
            let rCand = residuals(eta: cand, sessions: sessions, params: params, sleepParams: sleepParams, config: config)
            let costCand = rCand.reduce(0.0) { $0 + 0.5 * $1 * $1 }

            if costCand < cost {
                let stepNorm = sqrt(d0 * d0 + d1 * d1 + d2 * d2)
                eta = cand
                r = rCand
                cost = costCand
                lambda = max(1e-4, lambda * 0.4)
                if stepNorm < 5e-3 { break }
            } else {
                lambda = min(100.0, lambda * 3.0)
            }
        }

        let cov = lastJtJ.map(invert3x3) ?? [
            [config.omegaCL * config.omegaCL, 0, 0],
            [0, config.omegaLag * config.omegaLag, 0],
            [0, 0, config.omegaEC50 * config.omegaEC50],
        ]

        return Posterior(
            individual: EffectIndividualParams(etaCL: eta.0, etaLag: eta.1, etaEC50: eta.2),
            posteriorSD: EffectUncertaintySD(
                cl: min(config.omegaCL, sqrt(max(1e-6, cov[0][0]))),
                lag: min(config.omegaLag, sqrt(max(1e-6, cov[1][1]))),
                ec50: min(config.omegaEC50, sqrt(max(1e-6, cov[2][2]))),
            ),
            sessionsUsed: sessions.count,
            objective: cost,
        )
    }

    private static func residuals(
        eta: (Double, Double, Double),
        sessions: [SessionRecord],
        params: EffectParams,
        sleepParams: SleepHorizon.Params,
        config: Config,
    ) -> [Double] {
        var res = [
            eta.0 / config.omegaCL,
            eta.1 / config.omegaLag,
            eta.2 / config.omegaEC50,
        ]
        let ind = EffectIndividualParams(etaCL: eta.0, etaLag: eta.1, etaEC50: eta.2)

        for s in sessions {
            let hasSleep = s.sleepOnsetClockContinuousHour != nil
            let maxHR = s.deltaHR.map { $0.hoursSinceStart + 1.0 }.max() ?? 0
            let maxCI = s.checkIns.map { $0.hoursSinceStart + 1.0 }.max() ?? 0
            let tMax = max(hasSleep ? 28.0 : 16.0, max(maxHR, maxCI))
            let tl = EffectEngine.simulate(
                params,
                agents: s.agents,
                options: EffectSimulationOptions(
                    tMax: tMax,
                    dt: 1.0 / 60.0,
                    sampleStride: 1,
                    tolerance: s.tolerance,
                    individual: ind,
                ),
            )

            if !s.deltaHR.isEmpty {
                let densityScale = min(1.0, sqrt(4.0 / Double(s.deltaHR.count)))
                for pt in s.deltaHR {
                    let pred = interpolate(t: tl.t, y: tl.deltaHR, at: pt.hoursSinceStart)
                    res.append(((pred - pt.deltaBpm) / config.sigmaHRBpm) * densityScale)
                }
            }

            if let obsSleep = s.sleepOnsetClockContinuousHour {
                let sh = SleepHorizon.compute(timeline: tl, profile: s.sleepProfile, params: sleepParams)
                res.append((sh.onsetClockContinuousHour - obsSleep) / config.sigmaSleepHours)
            }

            for ci in s.checkIns {
                let w = ci.prompted ? 1.0 : sqrt(config.spontaneousWeight)
                if let obsE = ci.energyVAS {
                    let pred = interpolate(t: tl.t, y: tl.energyVAS, at: ci.hoursSinceStart)
                    res.append(((pred - obsE) / config.sigmaEnergyVAS) * w)
                }
                if let obsF = ci.feelingVAS {
                    let pred = interpolate(t: tl.t, y: tl.feelingVAS, at: ci.hoursSinceStart)
                    res.append(((pred - obsF) / config.sigmaFeelingVAS) * w)
                }
            }
        }
        return res
    }

    private static func interpolate(t: [Double], y: [Double], at query: Double) -> Double {
        guard t.count > 1, y.count == t.count else { return y.first ?? 0 }
        if query <= t[0] { return y[0] }
        if query >= t[t.count - 1] { return y[y.count - 1] }
        let dt = t[1] - t[0]
        let idx = (query - t[0]) / max(dt, 1e-12)
        let i0 = min(t.count - 2, max(0, Int(idx)))
        let f = idx - Double(i0)
        return y[i0] * (1.0 - f) + y[i0 + 1] * f
    }

    private static func invert3x3(_ m: [[Double]]) -> [[Double]] {
        let a = m[0][0], b = m[0][1], c = m[0][2]
        let d = m[1][0], e = m[1][1], f = m[1][2]
        let g = m[2][0], h = m[2][1], i = m[2][2]
        let A = e * i - f * h
        let B = -(d * i - f * g)
        let C = d * h - e * g
        let D = -(b * i - c * h)
        let E = a * i - c * g
        let F = -(a * h - b * g)
        let G = b * f - c * e
        let H = -(a * f - c * d)
        let I = a * e - b * d
        let det = a * A + b * B + c * C
        guard abs(det) > 1e-12 else { return [[1, 0, 0], [0, 1, 0], [0, 0, 1]] }
        return [
            [A / det, D / det, G / det],
            [B / det, E / det, H / det],
            [C / det, F / det, I / det],
        ]
    }
}
