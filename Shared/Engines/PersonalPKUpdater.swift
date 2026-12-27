import Foundation

/// On-device Empirical Bayes (MAP) personalization engine for `EffectEngine` v3.2.
///
/// Mirrors `piru-effect-model/v3/eb_map.js` (commit `2b75434`):
/// - Updates 3 identifiable individual PK/PD random effects (`etaCL`, `etaLag`, `etaEC50`) via
///   damped Levenberg–Marquardt, alternating with closed-form Empirical Bayes baseline offsets
///   (`etaMoodBase`, `etaFocusBase`) when >= 2 signed Mood/Focus check-ins exist.
/// - Guards against non-finite observations, excludes censored sleep horizons from sleep residuals,
///   down-weights unprompted spontaneous check-ins (MNAR protection), evaluates Laplace covariance
///   at the final accepted optimum, and reports honest convergence status.
nonisolated enum PersonalPKUpdater {
    enum Status: String, Equatable, Hashable, Sendable {
        case converged
        case maxIter
        case singular
        case noObservations
        case invalidObservations
    }

    struct Config: Equatable, Sendable {
        var omegaCL = 0.30
        var omegaLag = 0.25
        var omegaEC50 = 0.28
        var omegaMoodBase = 0.30
        var omegaFocusBase = 0.45
        var sigmaHRBpm = 4.5
        var sigmaSleepHours = 0.75
        var sigmaEnergyVAS = 14.0
        var sigmaFeelingVAS = 14.0
        var sigmaMoodSigned = 0.25
        var sigmaFocusSigned = 0.45
        /// Weight applied to unprompted spontaneous check-ins (MNAR protection).
        var spontaneousWeight = 0.35
        var maxAbsEta = 1.1
        var maxAbsBaseOffset = 0.75
    }

    struct HeartRatePoint: Hashable, Sendable {
        let hoursSinceStart: Double
        let deltaBpm: Double
    }

    struct CheckInPoint: Hashable, Sendable {
        let hoursSinceStart: Double
        let mood: Double?
        let focus: Double?
        let energyVAS: Double?
        let feelingVAS: Double?
        let prompted: Bool

        init(
            hoursSinceStart: Double,
            mood: Double? = nil,
            focus: Double? = nil,
            energyVAS: Double? = nil,
            feelingVAS: Double? = nil,
            prompted: Bool = true,
        ) {
            self.hoursSinceStart = hoursSinceStart
            self.mood = mood
            self.focus = focus
            self.energyVAS = energyVAS
            self.feelingVAS = feelingVAS
            self.prompted = prompted
        }
    }

    struct SessionRecord: Hashable, Sendable {
        let agents: [EffectAgent]
        let tolerance: EffectToleranceInput
        let sleepProfile: SleepHorizon.Profile
        let bodyWeightKg: Double?
        let deltaHR: [HeartRatePoint]
        let sleepOnsetClockContinuousHour: Double?
        let checkIns: [CheckInPoint]

        init(
            agents: [EffectAgent],
            tolerance: EffectToleranceInput = .naive,
            sleepProfile: SleepHorizon.Profile = .init(),
            bodyWeightKg: Double? = nil,
            deltaHR: [HeartRatePoint] = [],
            sleepOnsetClockContinuousHour: Double? = nil,
            checkIns: [CheckInPoint] = [],
        ) {
            self.agents = agents
            self.tolerance = tolerance
            self.sleepProfile = sleepProfile
            self.bodyWeightKg = bodyWeightKg
            self.deltaHR = deltaHR
            self.sleepOnsetClockContinuousHour = sleepOnsetClockContinuousHour
            self.checkIns = checkIns
        }
    }

    struct Posterior: Equatable, Hashable, Sendable {
        let individual: EffectIndividualParams
        let posteriorSD: EffectUncertaintySD
        let sessionsUsed: Int
        let observationsUsed: Int
        let checkInObservations: Int
        /// Distinct check-in notes that contributed at least one finite mood or
        /// energy/focus rating (one per note rather than one per slider).
        let checkInsUsed: Int
        let heartRateObservations: Int
        let sleepObservations: Int
        let objective: Double
        let status: Status
        let converged: Bool

        init(
            individual: EffectIndividualParams,
            posteriorSD: EffectUncertaintySD,
            sessionsUsed: Int,
            observationsUsed: Int,
            checkInObservations: Int = 0,
            checkInsUsed: Int = 0,
            heartRateObservations: Int = 0,
            sleepObservations: Int = 0,
            objective: Double,
            status: Status,
            converged: Bool,
        ) {
            self.individual = individual
            self.posteriorSD = posteriorSD
            self.sessionsUsed = sessionsUsed
            self.observationsUsed = observationsUsed
            self.checkInObservations = checkInObservations
            self.checkInsUsed = checkInsUsed
            self.heartRateObservations = heartRateObservations
            self.sleepObservations = sleepObservations
            self.objective = objective
            self.status = status
            self.converged = converged
        }

        /// Distinct check-in note count for user-facing calibration copy.
        var displayCheckInCount: Int {
            checkInsUsed > 0 ? checkInsUsed : observationsUsed
        }

        var usesCheckIns: Bool {
            checkInObservations > 0
        }

        var usesHeartRate: Bool {
            heartRateObservations > 0
        }

        var usesSleep: Bool {
            sleepObservations > 0
        }
    }

    private struct FitContext {
        let sessions: [SessionRecord]
        let params: EffectParams
        let sleepParams: SleepHorizon.Params
        let bodyWeightKg: Double?
        let config: Config
    }

    /// Fit MAP individual random effects, personal Mood/Focus baseline offsets, and Laplace posterior SDs.
    static func fit(
        sessions: [SessionRecord],
        params: EffectParams = .init(),
        sleepParams: SleepHorizon.Params = .init(),
        bodyWeightKg: Double? = nil,
        config: Config = .init(),
    ) -> Posterior {
        func emptyResult(_ status: Status) -> Posterior {
            Posterior(
                individual: .population,
                posteriorSD: EffectUncertaintySD(cl: config.omegaCL, lag: config.omegaLag, ec50: config.omegaEC50),
                sessionsUsed: 0,
                observationsUsed: 0,
                objective: 0,
                status: status,
                converged: false,
            )
        }

        guard !sessions.isEmpty else { return emptyResult(.noObservations) }

        let ctx = FitContext(
            sessions: sessions,
            params: params,
            sleepParams: sleepParams,
            bodyWeightKg: bodyWeightKg,
            config: config,
        )

        var eta = (0.0, 0.0, 0.0)
        var moodBase = 0.0
        var focusBase = 0.0

        func clampEta(_ v: Double) -> Double {
            max(-config.maxAbsEta, min(config.maxAbsEta, v))
        }
        func clampBase(_ v: Double) -> Double {
            max(-config.maxAbsBaseOffset, min(config.maxAbsBaseOffset, v))
        }

        let initEval = residuals(eta: eta, moodBase: moodBase, focusBase: focusBase, ctx: ctx)
        guard initEval.obsCount > 0 else { return emptyResult(.noObservations) }
        var r = initEval.res
        var cost = r.reduce(0.0) { $0 + 0.5 * $1 * $1 }
        guard cost.isFinite else { return emptyResult(.invalidObservations) }

        func estimateBaseOffsets(curEta: (Double, Double, Double)) -> (mood: Double, focus: Double) {
            var sumMoodW = 0.0, sumMoodDiff = 0.0, nMoodCi = 0
            var sumFocusW = 0.0, sumFocusDiff = 0.0, nFocusCi = 0
            let ind = EffectIndividualParams(etaCL: curEta.0, etaLag: curEta.1, etaEC50: curEta.2)

            for s in ctx.sessions {
                let ciPts = s.checkIns.filter(\.hoursSinceStart.isFinite)
                guard !ciPts.isEmpty else { continue }
                let maxCI = ciPts.map { $0.hoursSinceStart + 1.0 }.max() ?? 0
                let tMax = max(16.0, maxCI)
                let tl = EffectEngine.simulate(
                    ctx.params,
                    agents: s.agents,
                    options: EffectSimulationOptions(
                        tMax: tMax,
                        tolerance: s.tolerance,
                        individual: ind,
                        bodyWeightKg: s.bodyWeightKg ?? ctx.bodyWeightKg,
                    ),
                )
                for ci in ciPts {
                    let w = ci.prompted ? 1.0 : config.spontaneousWeight
                    if let m = ci.mood, m.isFinite {
                        sumMoodDiff += w * (m - interpolate(t: tl.t, y: tl.eu, at: ci.hoursSinceStart))
                        sumMoodW += w
                        nMoodCi += 1
                    }
                    if let f = ci.focus, f.isFinite {
                        sumFocusDiff += w * (f - interpolate(t: tl.t, y: tl.drive, at: ci.hoursSinceStart))
                        sumFocusW += w
                        nFocusCi += 1
                    }
                }
            }

            let mOffset: Double
            if nMoodCi >= 2 {
                let s2 = config.sigmaMoodSigned * config.sigmaMoodSigned
                let o2 = config.omegaMoodBase * config.omegaMoodBase
                mOffset = clampBase((sumMoodDiff / s2) / (1.0 / o2 + sumMoodW / s2))
            } else {
                mOffset = 0.0
            }

            let fOffset: Double
            if nFocusCi >= 2 {
                let s2 = config.sigmaFocusSigned * config.sigmaFocusSigned
                let o2 = config.omegaFocusBase * config.omegaFocusBase
                fOffset = clampBase((sumFocusDiff / s2) / (1.0 / o2 + sumFocusW / s2))
            } else {
                fOffset = 0.0
            }
            return (mOffset, fOffset)
        }

        var converged = false
        var status: Status = .maxIter

        // Two alternating passes decouple PK/PD random effects from constant Mood/Focus baseline offsets
        for _ in 0 ..< 2 {
            var lambda = 0.05
            r = residuals(eta: eta, moodBase: moodBase, focusBase: focusBase, ctx: ctx).res
            cost = r.reduce(0.0) { $0 + 0.5 * $1 * $1 }
            converged = false
            status = .maxIter

            for _ in 0 ..< 25 {
                let (jtj, g) = computeJacobianAndJtJ(eta: eta, r: r, moodBase: moodBase, focusBase: focusBase, ctx: ctx)
                var hMat = jtj
                hMat[0][0] += lambda; hMat[1][1] += lambda; hMat[2][2] += lambda
                guard let hInv = invert3x3(hMat) else {
                    status = .singular
                    break
                }
                let d0 = -(hInv[0][0] * g[0] + hInv[0][1] * g[1] + hInv[0][2] * g[2])
                let d1 = -(hInv[1][0] * g[0] + hInv[1][1] * g[1] + hInv[1][2] * g[2])
                let d2 = -(hInv[2][0] * g[0] + hInv[2][1] * g[1] + hInv[2][2] * g[2])

                let cand = (clampEta(eta.0 + d0), clampEta(eta.1 + d1), clampEta(eta.2 + d2))
                let rCand = residuals(eta: cand, moodBase: moodBase, focusBase: focusBase, ctx: ctx).res
                let costCand = rCand.reduce(0.0) { $0 + 0.5 * $1 * $1 }

                if costCand.isFinite, costCand < cost {
                    let stepNorm = sqrt(d0 * d0 + d1 * d1 + d2 * d2)
                    let relDrop = (cost - costCand) / max(1.0, cost)
                    eta = cand
                    r = rCand
                    cost = costCand
                    lambda = max(1e-4, lambda * 0.4)
                    if stepNorm < 2e-3 || relDrop < 1e-4 {
                        converged = true
                        status = .converged
                        break
                    }
                } else {
                    lambda = min(100.0, lambda * 3.0)
                    if lambda >= 99.9 {
                        converged = true
                        status = .converged
                        break
                    }
                }
            }

            let nextBase = estimateBaseOffsets(curEta: eta)
            let baseShift = hypot(nextBase.mood - moodBase, nextBase.focus - focusBase)
            moodBase = nextBase.mood
            focusBase = nextBase.focus
            if baseShift < 0.02, converged { break }
        }

        // Recompute Jacobian & Laplace covariance at the final accepted optimum
        let finalR = residuals(eta: eta, moodBase: moodBase, focusBase: focusBase, ctx: ctx)
        let finalJ = computeJacobianAndJtJ(eta: eta, r: finalR.res, moodBase: moodBase, focusBase: focusBase, ctx: ctx)
        let priorCov: [[Double]] = [
            [config.omegaCL * config.omegaCL, 0, 0],
            [0, config.omegaLag * config.omegaLag, 0],
            [0, 0, config.omegaEC50 * config.omegaEC50],
        ]
        let cov = invert3x3(finalJ.jtj) ?? priorCov

        let sessionsUsed = sessions.filter { s in
            s.deltaHR.contains { $0.hoursSinceStart.isFinite && $0.deltaBpm.isFinite }
                || s.checkIns.contains { $0.hoursSinceStart.isFinite }
                || (s.sleepOnsetClockContinuousHour?.isFinite ?? false)
        }.count

        return Posterior(
            individual: EffectIndividualParams(
                etaCL: eta.0,
                etaLag: eta.1,
                etaEC50: eta.2,
                etaMoodBase: moodBase,
                etaFocusBase: focusBase,
            ),
            posteriorSD: EffectUncertaintySD(
                cl: min(config.omegaCL, sqrt(max(1e-6, cov[0][0]))),
                lag: min(config.omegaLag, sqrt(max(1e-6, cov[1][1]))),
                ec50: min(config.omegaEC50, sqrt(max(1e-6, cov[2][2]))),
            ),
            sessionsUsed: sessionsUsed,
            observationsUsed: finalR.obsCount,
            checkInObservations: finalR.checkInObs,
            checkInsUsed: finalR.checkInsUsed,
            heartRateObservations: finalR.hrObs,
            sleepObservations: finalR.sleepObs,
            objective: cost,
            status: status,
            converged: converged,
        )
    }

    private static func computeJacobianAndJtJ(
        eta: (Double, Double, Double),
        r: [Double],
        moodBase: Double,
        focusBase: Double,
        ctx: FitContext,
        eps: Double = 1e-3,
    ) -> (jtj: [[Double]], g: [Double]) {
        let cols: [[Double]] = (0 ..< 3).map { k in
            var ep = eta, em = eta
            switch k {
            case 0: ep.0 += eps; em.0 -= eps
            case 1: ep.1 += eps; em.1 -= eps
            default: ep.2 += eps; em.2 -= eps
            }
            let rp = residuals(eta: ep, moodBase: moodBase, focusBase: focusBase, ctx: ctx).res
            let rm = residuals(eta: em, moodBase: moodBase, focusBase: focusBase, ctx: ctx).res
            let count = min(r.count, min(rp.count, rm.count))
            return (0 ..< count).map { (rp[$0] - rm[$0]) / (2.0 * eps) }
        }

        var jtj = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
        var g = [Double](repeating: 0, count: 3)
        for a in 0 ..< 3 {
            let count = min(r.count, cols[a].count)
            for i in 0 ..< count {
                g[a] += cols[a][i] * r[i]
            }
            for b in 0 ..< 3 {
                let bCount = min(count, cols[b].count)
                var s = 0.0
                for i in 0 ..< bCount {
                    s += cols[a][i] * cols[b][i]
                }
                jtj[a][b] = s
            }
        }
        return (jtj, g)
    }

    private static func residuals(
        eta: (Double, Double, Double),
        moodBase: Double,
        focusBase: Double,
        ctx: FitContext,
    ) -> (res: [Double], obsCount: Int, checkInObs: Int, checkInsUsed: Int, hrObs: Int, sleepObs: Int) {
        let config = ctx.config
        var res = [
            eta.0 / config.omegaCL,
            eta.1 / config.omegaLag,
            eta.2 / config.omegaEC50,
        ]
        var obsCount = 0
        var checkInObs = 0
        var checkInsUsed = 0
        var hrObs = 0
        var sleepObs = 0
        let ind = EffectIndividualParams(
            etaCL: eta.0,
            etaLag: eta.1,
            etaEC50: eta.2,
            etaMoodBase: moodBase,
            etaFocusBase: focusBase,
        )

        for s in ctx.sessions {
            let hrPts = s.deltaHR.filter { $0.hoursSinceStart.isFinite && $0.deltaBpm.isFinite }
            let ciPts = s.checkIns.filter(\.hoursSinceStart.isFinite)
            let obsSleep = s.sleepOnsetClockContinuousHour.flatMap { $0.isFinite ? $0 : nil }
            let hasSleep = obsSleep != nil
            guard !hrPts.isEmpty || !ciPts.isEmpty || hasSleep else { continue }

            let maxHR = hrPts.map { $0.hoursSinceStart + 1.0 }.max() ?? 0
            let maxCI = ciPts.map { $0.hoursSinceStart + 1.0 }.max() ?? 0
            // A sleep session simulates far enough to see its observed onset form, plus the
            // consolidation window that confirms it. A slow metabolizer's onset lands late —
            // and a flat 34 h horizon clipped it within an hour on some session clocks, dropping
            // the observation from the fit. Reach to the observation (floor 34 h for the
            // onset-free search, cap 48 h, the display path's ceiling in SessionDetailModel).
            let sleepReach = obsSleep.map { $0 - s.sleepProfile.sessionStartClockHour + ctx.sleepParams.minConsolidatedHours + 2.0 } ?? 0
            let tMax = min(48.0, max(hasSleep ? max(34.0, sleepReach) : 16.0, max(maxHR, maxCI)))
            let tl = EffectEngine.simulate(
                ctx.params,
                agents: s.agents,
                options: EffectSimulationOptions(
                    tMax: tMax,
                    tolerance: s.tolerance,
                    individual: ind,
                    bodyWeightKg: s.bodyWeightKg ?? ctx.bodyWeightKg,
                ),
            )

            if !hrPts.isEmpty {
                let densityScale = min(1.0, sqrt(4.0 / Double(hrPts.count)))
                for pt in hrPts {
                    let pred = interpolate(t: tl.t, y: tl.deltaHR, at: pt.hoursSinceStart)
                    res.append(((pred - pt.deltaBpm) / config.sigmaHRBpm) * densityScale)
                    obsCount += 1
                    hrObs += 1
                }
            }

            if let obsSleep {
                let sh = SleepHorizon.compute(timeline: tl, profile: s.sleepProfile, params: ctx.sleepParams)
                if !sh.censored {
                    res.append((sh.onsetClockContinuousHour - obsSleep) / config.sigmaSleepHours)
                    obsCount += 1
                    sleepObs += 1
                }
            }

            for ci in ciPts {
                let w = ci.prompted ? 1.0 : sqrt(config.spontaneousWeight)
                let prevCheckInObs = checkInObs
                if let obsM = ci.mood, obsM.isFinite {
                    let pred = interpolate(t: tl.t, y: tl.eu, at: ci.hoursSinceStart)
                    res.append(((pred - obsM) / config.sigmaMoodSigned) * w)
                    obsCount += 1
                    checkInObs += 1
                } else if let obsF = ci.feelingVAS, obsF.isFinite {
                    let pred = interpolate(t: tl.t, y: tl.feelingVAS, at: ci.hoursSinceStart)
                    res.append(((pred - obsF) / config.sigmaFeelingVAS) * w)
                    obsCount += 1
                    checkInObs += 1
                }
                if let obsFocus = ci.focus, obsFocus.isFinite {
                    let pred = interpolate(t: tl.t, y: tl.drive, at: ci.hoursSinceStart)
                    res.append(((pred - obsFocus) / config.sigmaFocusSigned) * w)
                    obsCount += 1
                    checkInObs += 1
                } else if let obsE = ci.energyVAS, obsE.isFinite {
                    let pred = interpolate(t: tl.t, y: tl.energyVAS, at: ci.hoursSinceStart)
                    res.append(((pred - obsE) / config.sigmaEnergyVAS) * w)
                    obsCount += 1
                    checkInObs += 1
                }
                if checkInObs > prevCheckInObs {
                    checkInsUsed += 1
                }
            }
        }
        return (res, obsCount, checkInObs, checkInsUsed, hrObs, sleepObs)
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

    private static func invert3x3(_ m: [[Double]]) -> [[Double]]? {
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
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        return [
            [A / det, D / det, G / det],
            [B / det, E / det, H / det],
            [C / det, F / det, I / det],
        ]
    }
}
