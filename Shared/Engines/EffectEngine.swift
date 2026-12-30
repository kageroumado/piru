import Foundation

// MARK: - Core PopPK-PD Engine (v3.2)

nonisolated enum EffectEngine {
    /// Qualitative word for Mood (Axis 1), matching `v3/engine.js` `moodWord`.
    static func moodWord(_ v: Double) -> String {
        if v <= -0.15 { return "Comedown" }
        if v < 0.06 { return "Baseline" }
        if v < 0.35 { return "Mild" }
        if v < 0.85 { return "Good" }
        return "Euphoric"
    }

    /// Qualitative word for Focus & Fatigue (Axis 2), matching `v3/engine.js` `focusWord`.
    static func focusWord(_ v: Double) -> String {
        if v <= -0.45 { return "Exhausted" }
        if v <= -0.15 { return "Foggy" }
        if v < 0.15 { return "Baseline" }
        if v < 0.65 { return "Light" }
        if v < 1.80 { return "Clear" }
        return "Driven"
    }

    /// Qualitative word for Body physical stimulation (Axis 3, 0–100%), matching `v3/engine.js` `bodyWord`.
    static func bodyWord(_ pct: Double) -> String {
        if pct < 15 { return "Calm" }
        if pct < 35 { return "Active" }
        if pct < 65 { return "Elevated" }
        return "Strained"
    }

    /// Strictly non-negative smooth ReLU (guarantees >= 0 so fractional powers stay finite).
    @inline(__always)
    static func relu(_ x: Double, _ eps: Double = 0.02) -> Double {
        max(0.0, 0.5 * (x + sqrt(x * x + eps * eps)) - 0.5 * eps)
    }

    /// C¹ smoothstep in [0, 1].
    @inline(__always)
    static func smoothstep(_ x: Double, edge0: Double, width: Double) -> Double {
        let u = max(0.0, min(1.0, (x - edge0) / max(width, 1e-6)))
        return u * u * (3.0 - 2.0 * u)
    }

    /// Invert Bateman Tmax = ln(ka/ke) / (ka - ke) for ka > ke (1/h) via bisection.
    static func kaFromTmax(_ tmaxHours: Double, ke: Double) -> Double {
        guard tmaxHours > 0, ke > 0 else { return 4.0 * max(ke, 0.1) }
        let target = max(0.15, tmaxHours)
        var lo = max(ke * 1.005, 0.1)
        var hi = max(25.0, 20.0 / target)
        for _ in 0 ..< 40 {
            let mid = 0.5 * (lo + hi)
            let tm = log(mid / ke) / (mid - ke)
            if tm > target { lo = mid } else { hi = mid }
        }
        return 0.5 * (lo + hi)
    }

    // MARK: - Step-coupled mass-conserving convolution PK

    struct PKTrajectory: Sendable {
        let cPlasmaNgMl: [Double]
        let cUnboundNm: [Double]
    }

    private struct PKBuildContext {
        let totalSteps: Int
        let preWindowHours: Double
        let dt: Double
        let individual: EffectIndividualParams
        let bodyWeightKg: Double?
        let keOverridePerHour: Double?
        let vdOverrideL: Double?
    }

    private struct RoutePKGroup {
        let k12: Double
        let k21: Double
        let distRatio: Double
        var input: [Double]
        var ac: Double = 0.0
        var ap: Double = 0.0
    }

    private struct AgentPKState {
        let keBase: Double
        let vdF: Double
        let vmaxBase: Double?
        var groups: [RoutePKGroup]
    }

    /// The share of a dose still waiting in the gut (or, for a prodrug, in its blood
    /// pool) at which that dose's absorption loop stops writing input steps.
    ///
    /// Every compartment here decays geometrically and conserves mass, so whatever it
    /// still holds is exactly what the remaining steps would deposit: stopping leaves
    /// out that share of the dose and no more. At `1e-12` of the dose that is at or
    /// below the rounding the same running sum accumulates over a day of half-minute
    /// steps, and for any dose of a milligram or more it is tighter than the `1e-12`
    /// milligrams `stepAgentPK` already treats as an empty central compartment. What
    /// it saves is the thousands of steps an emptied compartment ran through to add
    /// nothing — the whole tail of a 90-day replay.
    private static let absorptionResidualFraction = 1e-12

    private static func buildAgentPKState(
        spec: SubstanceModelParams,
        doses: [EffectDose],
        ctx: PKBuildContext,
    ) -> AgentPKState {
        let totalSteps = ctx.totalSteps
        let dt = ctx.dt
        let wtScale: Double = if let bw = ctx.bodyWeightKg, bw > 25.0 {
            max(0.65, min(1.55, bw / 70.0))
        } else {
            1.0
        }
        let keUnscaled = max(1e-4, ctx.keOverridePerHour ?? spec.ke)
        let keBase = max(1e-4, keUnscaled * exp(ctx.individual.etaCL))
        let vdF = max(1.0, ctx.vdOverrideL ?? (spec.vdF_L * wtScale))
        let vmaxBase = spec.vmaxMgPerHour.map { $0 * wtScale * exp(ctx.individual.etaCL) }
        let lagFactor = exp(ctx.individual.etaLag)
        let kaFactor = exp(-0.5 * ctx.individual.etaLag)

        struct RouteGroupKey: Hashable {
            let k12Bits: UInt64
            let k21Bits: UInt64
        }
        var groups: [RoutePKGroup] = []
        var groupIndex: [RouteGroupKey: Int] = [:]

        for d in doses where d.mg > 0 {
            let k12 = d.route.k12
            let k21 = k12 * d.route.k21Frac
            let distRatio = (k12 > 0 && k21 > 0) ? (1.0 + k12 / k21) : 1.0
            let key = RouteGroupKey(k12Bits: k12.bitPattern, k21Bits: k21.bitPattern)
            let groupIdx: Int
            if let existing = groupIndex[key] {
                groupIdx = existing
            } else {
                groupIdx = groups.count
                groupIndex[key] = groupIdx
                groups.append(RoutePKGroup(
                    k12: k12,
                    k21: k21,
                    distRatio: distRatio,
                    input: [Double](repeating: 0, count: totalSteps + 1),
                ))
            }
            // This dose's input steps land in a local that holds the only reference to
            // the group's buffer. Left in `groups`, the array is shared and the first
            // `+=` of every dose copies all `totalSteps` of it.
            var inp: [Double] = []
            swap(&inp, &groups[groupIdx].input)
            defer { swap(&groups[groupIdx].input, &inp) }

            let totalBaseMg = d.mg * spec.freebaseFraction * d.route.fMul
            let mealLag = d.mealLagHours * spec.mealLagScale
            let shiftedT = d.t + ctx.preWindowHours
            let intakeSteps = d.durationHours > 0 ? max(1, Int((d.durationHours / dt).rounded())) : 1

            // Case 1: Prodrug (Lisdexamfetamine, 4-PrO-MET) — RBC enzymatic hydrolysis occurs in blood
            // regardless of route (Jasinski 2009 IV LDX trial: hydrolysis introduces >= 0.45 h onset lag).
            if spec.isProdrug {
                let baseLag = d.route.isOralFamily
                    ? ((d.lagOverrideHours ?? spec.prodrugLagHours) + mealLag)
                    : max(0.45, spec.prodrugLagHours * d.route.lagMul)
                let tLag = baseLag * lagFactor
                let kConv = max(0.05, spec.kConvPerHour * kaFactor)
                let startIdx = max(0, Int(((shiftedT + tLag) / dt).rounded()))
                if startIdx <= totalSteps {
                    var pro = 0.0
                    let sliceMg = totalBaseMg / Double(intakeSteps)
                    let decay = exp(-kConv * dt)
                    let lastIntakeStep = startIdx + intakeSteps - 1
                    let residualMg = totalBaseMg * Self.absorptionResidualFraction
                    for i in startIdx ... totalSteps {
                        if i < startIdx + intakeSteps { pro += sliceMg }
                        let pNext = pro * decay
                        inp[i] += (pro - pNext) / dt
                        pro = pNext
                        if i >= lastIntakeStep, pro <= residualMg { break }
                    }
                }
                continue
            }

            // Case 2: Formulation release profile (IR default or XR from product_release)
            let releaseInputs: [EffectReleaseInput] = if let rel = d.releaseInputs, !rel.isEmpty, d.route.isOralFamily {
                rel
            } else {
                [EffectReleaseInput(fraction: 1.0, lagHours: 0, kind: .firstOrder(tmaxHours: nil))]
            }
            let fracSum = releaseInputs.reduce(0.0) { $0 + max(0.0, $1.fraction) }
            let normDenom = fracSum > 0 ? fracSum : 1.0

            for comp in releaseInputs where comp.fraction > 0 {
                let compMg = totalBaseMg * (comp.fraction / normDenom)
                let baseLag = d.lagOverrideHours ?? (spec.tLagHours * d.route.lagMul)
                let tStart = shiftedT + (baseLag + comp.lagHours + mealLag) * lagFactor

                switch comp.kind {
                case let .zeroOrder(durationHours, ascending):
                    let coreLag = ascending ? 0.70 : 0.0
                    let dur = max(dt, ascending ? 6.3 : durationHours)
                    let steps = max(1, Int((dur / dt).rounded()))
                    let rawI0 = Int(((tStart + coreLag * lagFactor) / dt).rounded())
                    var wSum = 0.0
                    for k in 0 ..< steps {
                        let f = (Double(k) + 0.5) / Double(steps)
                        wSum += ascending ? (0.25 + 1.50 * f) : 1.0
                    }
                    let unitMass = compMg / max(wSum, 1e-12)
                    if intakeSteps == 1 {
                        let i0 = max(0, rawI0)
                        let i1 = min(totalSteps, rawI0 + steps)
                        if i0 < i1 {
                            for i in i0 ..< min(i1, totalSteps + 1) {
                                let f = (Double(i - rawI0) + 0.5) / Double(steps)
                                let w = ascending ? (0.25 + 1.50 * f) : 1.0
                                inp[i] += (unitMass * w) / dt
                            }
                        }
                    } else {
                        var diff = [Double](repeating: 0, count: totalSteps + 2)
                        let invIntake = 1.0 / Double(intakeSteps)
                        for k in 0 ..< steps {
                            let f = (Double(k) + 0.5) / Double(steps)
                            let w = ascending ? (0.25 + 1.50 * f) : 1.0
                            let rate = (unitMass * w * invIntake) / dt
                            let lo = rawI0 + k
                            let hi = lo + intakeSteps
                            if hi <= 0 || lo > totalSteps { continue }
                            diff[max(0, lo)] += rate
                            diff[min(totalSteps + 1, hi)] -= rate
                        }
                        var running = 0.0
                        for i in 0 ... totalSteps {
                            running += diff[i]
                            if running > 0 { inp[i] += running }
                        }
                    }

                case let .firstOrder(tmaxHours):
                    let kaComp = if let tmaxHours {
                        kaFromTmax(tmaxHours, ke: keBase) * kaFactor
                    } else {
                        spec.ka * d.route.kaMul * kaFactor
                    }
                    let nTr = tmaxHours != nil ? 1 : max(1, d.route.nTransit)
                    let kTr = nTr == 1 ? kaComp : kaComp * (1.0 + 0.75 * Double(nTr - 1))
                    var g = [Double](repeating: 0, count: nTr)
                    let sliceMg = compMg / Double(intakeSteps)
                    let i0 = max(0, Int((tStart / dt).rounded()))
                    let decay = exp(-kTr * dt)
                    if i0 <= totalSteps {
                        let lastIntakeStep = i0 + intakeSteps - 1
                        let residualMg = compMg * Self.absorptionResidualFraction
                        for i in i0 ... totalSteps {
                            if i < i0 + intakeSteps { g[0] += sliceMg }
                            var flow = 0.0
                            for j in 0 ..< nTr {
                                let cur = g[j] + flow
                                let nxt = cur * decay
                                flow = cur - nxt
                                g[j] = nxt
                            }
                            inp[i] += flow / dt
                            // What the transit chain still holds is what the rest of
                            // the window would deposit.
                            if i >= lastIntakeStep, g.reduce(0.0, +) <= residualMg { break }
                        }
                    }

                case let .firstOrderHalfLife(halfLifeHours):
                    let kaComp = (log(2.0) / max(halfLifeHours, dt)) * kaFactor
                    var gut = 0.0
                    let sliceMg = compMg / Double(intakeSteps)
                    let i0 = max(0, Int((tStart / dt).rounded()))
                    let decay = exp(-kaComp * dt)
                    if i0 <= totalSteps {
                        let lastIntakeStep = i0 + intakeSteps - 1
                        let residualMg = compMg * Self.absorptionResidualFraction
                        for i in i0 ... totalSteps {
                            if i < i0 + intakeSteps { gut += sliceMg }
                            let nxt = gut * decay
                            inp[i] += (gut - nxt) / dt
                            gut = nxt
                            if i >= lastIntakeStep, gut <= residualMg { break }
                        }
                    }
                }
            }
        }

        return AgentPKState(keBase: keBase, vdF: vdF, vmaxBase: vmaxBase, groups: groups)
    }

    /// Advance one agent's PK state by one step `dt` using adaptive sub-stepped RK2 midpoint
    /// integration with shared Michaelis-Menten elimination budget and live CYP scaling `clMult`.
    @inline(__always)
    private static func stepAgentPK(
        _ state: inout AgentPKState,
        spec: SubstanceModelParams,
        step: Int,
        dt: Double,
        clMult: Double,
    ) -> (cpNgMl: Double, cuNm: Double) {
        let keBase = state.keBase
        let vdF = state.vdF
        let vmaxBase = state.vmaxBase
        let km = spec.kmMgPerL
        let ngPerMgSS = 1000.0 / vdF
        var cpNgMl = 0.0
        var maxRate = keBase * clMult

        for idx in state.groups.indices {
            let g = state.groups[idx]
            cpNgMl += g.ac * ngPerMgSS * g.distRatio
            let r = keBase * g.distRatio * clMult + g.k12 + g.k21
            if r > maxRate { maxRate = r }
        }

        let subSteps = max(1, Int(ceil((dt * maxRate) / 0.5)))
        let h = dt / Double(subSteps)

        for _ in 0 ..< subSteps {
            var effKeMM: Double?
            if let km, let vmaxBase {
                var acTotEff = 0.0
                for idx in state.groups.indices {
                    acTotEff += state.groups[idx].ac * state.groups[idx].distRatio
                }
                let cMgL = acTotEff / vdF
                let totalElim = vmaxBase * (cMgL / (km + cMgL)) * clMult
                effKeMM = acTotEff > 1e-12 ? (totalElim / acTotEff) : 0.0
            }

            for idx in state.groups.indices {
                let k12 = state.groups[idx].k12
                let k21 = state.groups[idx].k21
                let distRatio = state.groups[idx].distRatio
                let u = state.groups[idx].input[step]
                let keEff = effKeMM.map { $0 * distRatio } ?? (keBase * distRatio * clMult)

                let ac = state.groups[idx].ac
                let ap = state.groups[idx].ap
                let dac1 = u - keEff * ac - k12 * ac + k21 * ap
                let dap1 = k12 * ac - k21 * ap
                let acMid = max(0.0, ac + 0.5 * h * dac1)
                let apMid = max(0.0, ap + 0.5 * h * dap1)
                let dac2 = u - keEff * acMid - k12 * acMid + k21 * apMid
                let dap2 = k12 * acMid - k21 * apMid
                state.groups[idx].ac = max(0.0, ac + h * dac2)
                state.groups[idx].ap = max(0.0, ap + h * dap2)
            }
        }

        let cuNm = spec.fu * (cpNgMl / max(spec.mw, 1.0)) * 1000.0
        return (cpNgMl, cuNm)
    }

    /// Compute standalone mass-conserving plasma (ng/mL) and unbound (nM) trajectories for one agent.
    static func simulatePK(
        spec: SubstanceModelParams,
        doses: [EffectDose],
        options: EffectSimulationOptions = .init(),
    ) -> PKTrajectory {
        let dt = max(options.dt, 1e-4)
        let n = max(1, Int((max(options.tMax, dt) / dt).rounded()))
        guard !doses.isEmpty else {
            return PKTrajectory(
                cPlasmaNgMl: [Double](repeating: 0, count: n + 1),
                cUnboundNm: [Double](repeating: 0, count: n + 1),
            )
        }

        let minDoseT = doses.map(\.t).min() ?? 0
        let preWindowHours = minDoseT < 0 ? min(24.0, -minDoseT) : 0.0
        let preSteps = Int((preWindowHours / dt).rounded())
        let totalSteps = preSteps + n

        let ctx = PKBuildContext(
            totalSteps: totalSteps,
            preWindowHours: preWindowHours,
            dt: dt,
            individual: options.individual,
            bodyWeightKg: options.bodyWeightKg,
            keOverridePerHour: options.keOverridePerHour,
            vdOverrideL: options.vdOverrideL,
        )
        var state = buildAgentPKState(spec: spec, doses: doses, ctx: ctx)

        var cPlasma = [Double](repeating: 0, count: n + 1)
        var cUnbound = [Double](repeating: 0, count: n + 1)
        for step in 0 ... totalSteps {
            let res = stepAgentPK(&state, spec: spec, step: step, dt: dt, clMult: 1.0)
            if step >= preSteps {
                let idx = step - preSteps
                cPlasma[idx] = res.cpNgMl
                cUnbound[idx] = res.cuNm
            }
        }
        return PKTrajectory(cPlasmaNgMl: cPlasma, cUnboundNm: cUnbound)
    }

    // MARK: - Single session simulation (v3.2)

    /// Simulate one multi-substance session (or multi-day window) on the Effect Engine v3.2
    /// 3-axis homeostatic PopPK-PD controller.
    static func simulate(
        _ P: EffectParams = EffectParams(),
        agents: [EffectAgent],
        options: EffectSimulationOptions = .init(),
        toleranceAtHour: ((Double) -> EffectToleranceInput)? = nil,
    ) -> EffectTimeline {
        let dt = max(options.dt, 1e-4)
        let n = max(1, Int((max(options.tMax, dt) / dt).rounded()))
        let strideStep = max(1, options.sampleStride)

        var minDoseT = 0.0
        for agent in agents {
            for dose in agent.doses where dose.t < minDoseT {
                minDoseT = dose.t
            }
        }
        let preWindowHours = minDoseT < 0 ? min(24.0, -minDoseT) : 0.0
        let preSteps = Int((preWindowHours / dt).rounded())
        let totalSteps = preSteps + n

        struct SimAgent {
            let spec: SubstanceModelParams
            var pk: AgentPKState
            var oBlock: Double = 0.0
            var oSertBlock: Double = 0.0
            var lastCuNm: Double = 0.0
            var lastCpNgMl: Double = 0.0
        }

        var simAgents: [SimAgent] = []
        simAgents.reserveCapacity(agents.count)
        for (idx, agent) in agents.enumerated() {
            let ctx = PKBuildContext(
                totalSteps: totalSteps,
                preWindowHours: preWindowHours,
                dt: dt,
                individual: options.individual,
                bodyWeightKg: options.bodyWeightKg,
                keOverridePerHour: idx == 0 ? options.keOverridePerHour : nil,
                vdOverrideL: idx == 0 ? options.vdOverrideL : nil,
            )
            let pk = buildAgentPKState(spec: agent.params, doses: agent.doses, ctx: ctx)
            simAgents.append(SimAgent(spec: agent.params, pk: pk))
        }

        let baseTol = options.tolerance
        let ec50Scale = exp(options.individual.etaEC50)
        let moodBaseOffset = options.individual.etaMoodBase
        let focusBaseOffset = options.individual.etaFocusBase
        let hasCYPRoles = simAgents.contains { !$0.spec.cypRoles.isEmpty }

        var depFast = options.initialDepFast
        var depSlow = options.initialDepSlow
        var depSert = options.initialDepSert
        var dyn = options.initialDyn
        var cogWear = options.initialCogWear
        var cs = 0.0
        var cFast = 0.0
        var cShock = 0.0
        var daCrashSmooth = 0.0
        var ce = 0.0
        var cSert = 0.0
        var cAden = 0.0
        var autWake = 0.0
        var centralWake = 0.0
        var cbp = 0.0
        var sedSmooth = 0.0
        var anxSmooth = 1.0
        var gabaReliefSmooth = 0.0
        var daPrev = 0.0
        var sympPrev = 0.0
        var posRateSmooth = 0.0
        var negRateSmooth = 0.0
        var posSympRateSmooth = 0.0

        var out = EffectTimeline()
        let outCap = n / strideStep + 1
        out.t.reserveCapacity(outCap)
        out.eu.reserveCapacity(outCap)
        out.feelingVAS.reserveCapacity(outCap)
        out.drive.reserveCapacity(outCap)
        out.energyVAS.reserveCapacity(outCap)
        out.body.reserveCapacity(outCap)
        out.autonomic.reserveCapacity(outCap)
        out.centralWake.reserveCapacity(outCap)
        out.deltaHR.reserveCapacity(outCap)
        out.deltaSBP.reserveCapacity(outCap)
        out.content.reserveCapacity(outCap)
        out.liking.reserveCapacity(outCap)
        out.depFast.reserveCapacity(outCap)
        out.depSlow.reserveCapacity(outCap)
        out.cogWear.reserveCapacity(outCap)
        out.anx.reserveCapacity(outCap)
        out.D.reserveCapacity(outCap)
        out.adaptedD.reserveCapacity(outCap)
        out.store.reserveCapacity(outCap)
        out.storeSert.reserveCapacity(outCap)
        out.oBlock.reserveCapacity(outCap)
        out.oSertBlock.reserveCapacity(outCap)
        out.oA2A.reserveCapacity(outCap)
        out.oMelatonin.reserveCapacity(outCap)
        out.sedation.reserveCapacity(outCap)
        out.htSed.reserveCapacity(outCap)
        out.dyn.reserveCapacity(outCap)
        out.dangerCV.reserveCapacity(outCap)
        out.dangerResp.reserveCapacity(outCap)
        out.recH1.reserveCapacity(outCap)
        out.rec2C.reserveCapacity(outCap)
        out.reca2.reserveCapacity(outCap)
        out.cPlasmaNgMl.reserveCapacity(outCap)

        var cypInhib: [String: Double] = [:]
        var cypInduc: [String: Double] = [:]
        let kAutPow = pow(P.kAut, 1.45)
        let kActPow = pow(P.kAct, 1.65)
        let kDaCrashPow = pow(P.kDaCrash, 1.45)
        let kSertWarmthPow = pow(P.kSertWarmth, 1.4)
        let kSertCrashPow = pow(P.kSertCrash, 1.5)

        for step in 0 ... totalSteps {
            let inWindow = step >= preSteps
            let outIdx = step - preSteps
            let tt = Double(outIdx) * dt
            let tol = toleranceAtHour?(tt) ?? baseTol

            let sDAT = max(0.5, tol.sDAT)
            let sNET = max(0.5, tol.sNET)
            let sSERT = max(0.5, tol.sSERT)
            let sAut = max(0.5, tol.sAutonomic)
            let sOpioid = max(0.5, tol.sOpioid)
            let sGaba = max(0.5, tol.sGaba)
            let s5HT2A = max(0.5, tol.s5HT2A)
            let sNMDA = max(0.5, tol.sNMDA)

            // 0. Active CYP pathway inhibition / induction from previous step unbound concentrations
            if hasCYPRoles {
                cypInhib.removeAll(keepingCapacity: true)
                cypInduc.removeAll(keepingCapacity: true)
                for k in simAgents.indices {
                    let roles = simAgents[k].spec.cypRoles
                    guard !roles.isEmpty else { continue }
                    let cu = simAgents[k].lastCuNm
                    guard cu > 0 else { continue }
                    let c50 = simAgents[k].spec.c50CypNm
                        ?? max(1.0, simAgents[k].spec.c50SertNm ?? simAgents[k].spec.c50DaNm)
                    let occ = cu / (cu + c50)
                    guard occ > 1e-4 else { continue }
                    for r in roles {
                        switch r.role {
                        case .inhibitor:
                            let val = r.tier.inhibitionMax * occ
                            if val > (cypInhib[r.pathway] ?? 0) { cypInhib[r.pathway] = val }
                        case .inducer:
                            let val = r.tier.inductionMax * occ
                            if val > (cypInduc[r.pathway] ?? 0) { cypInduc[r.pathway] = val }
                        case .substrate:
                            break
                        }
                    }
                }
            }

            // 1. Competitive blocker occupancies at start of step
            var oBlockTotal = 0.0
            var oSertBlockTotal = 0.0
            for k in simAgents.indices {
                let sp = simAgents[k].spec
                if !sp.releaser, sp.wDAT > 0 { oBlockTotal += simAgents[k].oBlock }
                if !sp.releaser, sp.wSERT > 0 { oSertBlockTotal += simAgents[k].oSertBlock }
            }
            let oFree = max(0.0, 1.0 - oBlockTotal)
            let oSertFree = max(0.0, 1.0 - oSertBlockTotal)

            var xRelDAT = 0.0, drainDrive = 0.0
            var xNET = 0.0, xNETAut = 0.0
            var xSERTRel = 0.0, sertDrainDrive = 0.0
            var sumWake = 0.0, sumMu = 0.0, sumMuEffWeighted = 0.0
            var sumGaba = 0.0, sumAlcDA = 0.0
            var sumRespOp = 0.0, sumRespGaba = 0.0, sumRespAlc = 0.0
            var oH1 = 0.0, oA2Antag = 0.0, oA2Ag = 0.0, oBeta1 = 0.0
            var o2C = 0.0, o2A = 0.0, oD2Blk = 0.0, oD2Partial = 0.0, oCalmAnxio = 0.0
            var oA1 = 0.0, oA2A = 0.0, oNachr = 0.0, oCb1 = 0.0, oMel = 0.0
            var sum2AAg = 0.0, sumNmda = 0.0, sumNmdaDissoc = 0.0
            var totalPlasmaNgMl = 0.0

            for k in simAgents.indices {
                let sp = simAgents[k].spec
                var clMult = 1.0
                var prodrugActMult = 1.0
                if hasCYPRoles, !sp.cypRoles.isEmpty {
                    for r in sp.cypRoles where r.role == .substrate && r.fm > 0 {
                        let inh = cypInhib[r.pathway] ?? 0.0
                        let ind = cypInduc[r.pathway] ?? 0.0
                        if r.isProdrugActivation {
                            prodrugActMult *= max(0.10, 1.0 - r.fm * inh)
                        } else {
                            let pathMult = max(0.08, (1.0 - inh) * (1.0 + ind))
                            clMult *= ((1.0 - r.fm) + r.fm * pathMult)
                        }
                    }
                }

                let res = stepAgentPK(&simAgents[k].pk, spec: sp, step: step, dt: dt, clMult: clMult)
                simAgents[k].lastCpNgMl = res.cpNgMl
                simAgents[k].lastCuNm = res.cuNm
                let cu = res.cuNm
                totalPlasmaNgMl += res.cpNgMl

                let c50 = max(1e-6, sp.c50DaNm * ec50Scale)
                let koff = sp.koff ?? 8.0

                if sp.wDAT > 0, sp.c50DaNm < 1e8 {
                    let xDA = (cu * sp.wDAT) / (c50 * sDAT)
                    if sp.releaser {
                        xRelDAT += xDA
                        drainDrive += sp.deplete * xDA
                    } else {
                        let oAvail = max(0.0, min(1.0, oFree + simAgents[k].oBlock))
                        let oEq = (xDA * oAvail) / (1.0 + xDA)
                        let rate = koff * (1.0 + xDA)
                        let oNext = oEq + (simAgents[k].oBlock - oEq) * exp(-rate * dt)
                        simAgents[k].oBlock = max(0.0, min(0.98, oNext))
                    }
                }
                if sp.wNET > 0, sp.c50DaNm < 1e8 {
                    xNET += (cu * sp.wNET) / (c50 * sNET)
                    xNETAut += (cu * sp.wNET) / (c50 * sAut)
                }
                if sp.wSERT > 0 {
                    if sp.releaser, sp.c50DaNm < 1e8 {
                        let xS = (cu * sp.wSERT) / (c50 * sSERT)
                        xSERTRel += xS
                        sertDrainDrive += sp.depleteSert * (xS / (xS + 1.0))
                    } else if let c50Sert = sp.c50SertNm, c50Sert < 1e8 {
                        let xS = cu / max(1e-6, c50Sert * ec50Scale)
                        let oAvail = max(0.0, min(1.0, oSertFree + simAgents[k].oSertBlock))
                        let oEq = (xS * oAvail) / (1.0 + xS)
                        let rate = koff * (1.0 + xS)
                        let oNext = oEq + (simAgents[k].oSertBlock - oEq) * exp(-rate * dt)
                        simAgents[k].oSertBlock = max(0.0, min(0.96, oNext))
                    }
                }

                if sp.wakeDrive > 0, sp.c50WakeNm < 1e8 {
                    sumWake += sp.wakeDrive * (cu / (cu + sp.c50WakeNm * ec50Scale))
                }
                if sp.mu > 0, sp.c50MuNm < 1e8, cu > 0 {
                    let muTerm = (sp.mu * prodrugActMult * cu) / (sp.c50MuNm * ec50Scale * sOpioid)
                    sumMu += muTerm
                    sumMuEffWeighted += muTerm * sp.muEff
                }
                if sp.gaba > 0, sp.c50GabaNm < 1e8 {
                    sumGaba += (sp.gaba * cu) / (sp.c50GabaNm * ec50Scale * sGaba)
                }
                if sp.alcoholDA > 0, sp.c50GabaNm < 1e8 {
                    sumAlcDA += sp.alcoholDA * (cu / (cu + sp.c50GabaNm * ec50Scale * sGaba))
                }
                if sp.resp > 0 {
                    let isOp = sp.mu > 0
                    let denom = isOp ? sp.c50MuNm : sp.c50GabaNm
                    let respTol = sqrt(isOp ? sOpioid : sGaba)
                    if denom > 0, denom < 1e8 {
                        let term = (sp.resp * prodrugActMult * cu) / (denom * ec50Scale * respTol)
                        if isOp {
                            sumRespOp += term
                        } else if sp.respiratoryClass == .alcoholOrGabab {
                            sumRespAlc += term
                        } else {
                            sumRespGaba += term
                        }
                    }
                }
                if let r = sp.rec, cu > 0 {
                    if let v = r.h1, v > 0 { oH1 += cu / (cu + v) }
                    if let v = r.a2, v > 0 { oA2Antag += cu / (cu + v) }
                    if let v = r.a2Ag, v > 0 { oA2Ag += cu / (cu + v) }
                    if let v = r.beta1, v > 0 { oBeta1 += cu / (cu + v) }
                    if let v = r.c2C, v > 0 { o2C += cu / (cu + v) }
                    if let v = r.c2A, v > 0 { o2A += cu / (cu + v) }
                    if let v = r.d2, v > 0 { oD2Blk += cu / (cu + v) }
                    if let v = r.d2Partial, v > 0 { oD2Partial += cu / (cu + v) }
                    if let v = r.calmAnxio, v > 0 { oCalmAnxio += cu / (cu + v) }
                    if let v = r.a1Aden, v > 0 { oA1 += cu / (cu + v) }
                    if let v = r.a2aAden, v > 0 { oA2A += cu / (cu + v) }
                    if let v = r.nachr, v > 0 { oNachr += cu / (cu + v) }
                    if let v = r.cb1, v > 0 { oCb1 += cu / (cu + v) }
                    if let v = r.melatonin, v > 0 { oMel += cu / (cu + v) }
                    if let v = r.c2AAgonist, v > 0 { sum2AAg += cu / (v * ec50Scale * s5HT2A) }
                    if let v = r.nmda, v > 0 {
                        let nmdaTerm = cu / (v * ec50Scale * sNMDA)
                        sumNmda += nmdaTerm
                        sumNmdaDissoc += nmdaTerm * sp.nmdaDissoc
                    }
                }
            }

            oH1 = min(1.0, oH1); oA2Antag = min(1.0, oA2Antag); oA2Ag = min(1.0, oA2Ag)
            oBeta1 = min(1.0, oBeta1); o2C = min(1.0, o2C); o2A = min(1.0, o2A)
            oD2Blk = min(1.0, oD2Blk); oD2Partial = min(1.0, oD2Partial); oCalmAnxio = min(1.0, oCalmAnxio)
            oA1 = min(1.0, oA1); oA2A = min(1.0, oA2A)
            oNachr = min(1.0, oNachr); oCb1 = min(1.0, oCb1); oMel = min(1.0, oMel)
            let oNmda = sumNmda / (sumNmda + 1.0)
            let oNmdaDissoc = sumNmdaDissoc / (sumNmdaDissoc + 1.0)

            var oBlock = 0.0
            var oSertBlock = 0.0
            for k in simAgents.indices {
                let sp = simAgents[k].spec
                if !sp.releaser, sp.wDAT > 0 { oBlock += simAgents[k].oBlock }
                if !sp.releaser, sp.wSERT > 0 { oSertBlock += simAgents[k].oSertBlock }
            }
            oBlock = min(0.98, oBlock)
            oSertBlock = min(0.96, oSertBlock)
            let effGate = max(0.0, 1.0 - oBlock)
            let sertEffGate = max(0.0, 1.0 - oSertBlock)

            // 2. Vesicular DA & 5-HT reserves
            let storeAvail = max(0.05, 1.0 - depFast - depSlow)
            let sertStoreAvail = max(0.12, 1.0 - depSert)

            // 3. Extracellular DA elevation + dynorphin/KOR + D2 blockade/partial agonism
            let dBlock = P.eBlock * (oBlock / (1.0 - P.alphaBlock * oBlock))
            let dRel = (xRelDAT / (xRelDAT + 1.0)) * storeAvail * effGate
            let effMu = sumMu > 1e-9 ? (sumMuEffWeighted / sumMu) : 0.0
            let oMu = effMu * (sumMu / (sumMu + 1.0))
            let oGaba = sumGaba / (sumGaba + 1.0)
            let disinhib = P.gMuDisinhib * oMu + 0.14 * sumAlcDA + 0.16 * oNachr + 0.18 * oNmda
            let daStim = dBlock + dRel
            let daRaw = daStim + disinhib * storeAvail

            let dynDrive = P.kDynOp * oMu * effMu + P.kDynDA * relu(daStim - P.dynDaThreshold, 0.03)
            dyn = max(0.0, dyn + (dynDrive - dyn / P.tauDynHours) * dt)

            let daPostScale = (1.0 + 0.14 * oA2A)
                / ((1.0 + P.kKorDA * dyn) * (1.0 + 2.4 * oD2Blk) * (1.0 + 1.10 * oD2Partial))
            let daElev = daRaw * daPostScale

            let o2AAgRaw = sum2AAg / (sum2AAg + 1.0)
            let o2AAgEff = o2AAgRaw * (1.0 - 0.85 * o2A) * (1.0 - 0.45 * oSertBlock)
            let psycheMood = 0.42 * o2AAgEff + 0.22 * oNmdaDissoc
            let psycheScatter = 1.25 * o2AAgEff + 1.45 * oNmdaDissoc

            let fastDrain = P.drainRate * drainDrive * storeAvail * effGate
            let synthGate = 1.0 / (1.0 + P.synthSuppr * daElev)
            let fastRefill = P.fastRefillRate * depFast * synthGate
            depFast = max(0.0, min(0.85, depFast + (fastDrain - fastRefill) * dt))

            let slowGate = smoothstep(depFast, edge0: P.slowGateThreshold, width: P.slowGateWidth)
            let slowBuild = P.slowBuildRate * slowGate * (1.0 - depSlow)
            let slowRelax = depSlow / P.slowRelaxTauHours
            depSlow = max(0.0, min(0.60, depSlow + (slowBuild - slowRelax) * dt))

            // 4. Noradrenergic, serotonergic & adjunct drives
            let neAlphaScale = 1.0 / (1.0 + 1.35 * oA2Ag)
            let neRawDrive = (xNET + 0.55 * oA2Antag + 0.30 * oA1) * neAlphaScale
            let neDrive = neRawDrive / (neRawDrive + 1.0)
            let neAut = (xNETAut + 0.45 * oA2Antag + 0.35 * oA1 + 0.55 * oNachr + 0.35 * o2AAgEff + 0.22 * oNmdaDissoc) * neAlphaScale

            let xSERTEff = xSERTRel * sertEffGate
            let sertRel = (xSERTEff / (xSERTEff + 1.0)) * sertStoreAvail * sertEffGate
            let sertDrain = P.sertDrainRate * sertDrainDrive * sertStoreAvail * sertEffGate * sertEffGate
            let sertRefill = P.sertRefillRate * depSert * (1.0 / (1.0 + 1.5 * sertRel))
            depSert = max(0.0, min(0.75, depSert + (sertDrain - sertRefill) * dt))

            let tauSert = sertRel > cSert ? P.tauSertBuildHours : P.tauSertRelaxHours
            cSert += ((0.90 * sertRel - cSert) / tauSert) * dt
            let sertGap = relu(sertRel - cSert, 0.01)
            let sgPow = pow(sertGap, 1.4)
            let sertWarmth = P.wSertWarmth * (sgPow / (sgPow + kSertWarmthPow))
            let sertDeficit = relu(cSert - sertRel, 0.01) + 0.22 * depSert * max(0.0, 1.0 - 1.5 * sertRel)
            let sdPow = pow(sertDeficit, 1.5)
            let sertCrash = P.wSertCrash * (sdPow / (sdPow + kSertCrashPow))

            let tauAden = oA2A > cAden ? 2.5 : 8.0
            cAden += ((0.65 * oA2A - cAden) / tauAden) * dt
            let adenNet = relu(oA2A - cAden, 0.01)
            let adenDeficit = relu(cAden - oA2A, 0.01)

            let offsetWeight = oMu > 0.05 ? 1.0 : (0.25 + 0.75 * smoothstep(cs - daElev, edge0: -0.06, width: 0.14))
            let opioidLiking = P.gMuLiking * oMu - P.gKorDysphoria * dyn * offsetWeight

            let h1NetSed = P.sedH1 * oH1 * (1.0 - 0.32 * oA2Antag)
            let opSed = P.sedOp * oMu * (0.25 + 0.75 * smoothstep(oMu, edge0: 0.18, width: 0.28))
            let gabaSed = P.sedGaba * oGaba * (0.12 + 0.88 * smoothstep(oGaba, edge0: 0.20, width: 0.32))
            let sedationRaw = opSed + gabaSed + h1NetSed + P.sedA2Ag * oA2Ag + P.sedCb1 * oCb1
            let anxiolysisRaw = 1.0 / (
                1.0 + P.anxioGaba * oGaba + P.anxio5HT2A * o2A
                    + P.anxioA2Ag * oA2Ag + P.anxioBeta1 * oBeta1 + P.anxioCalm * oCalmAnxio
            )
            let gabaReliefRaw = P.gabaReliefMax * oGaba

            let gabaTotal = sumRespGaba + sumRespAlc
            let respRaw = sumRespOp + 0.55 * sumRespAlc + 0.18 * sumRespGaba
                + 2.2 * sumRespOp * gabaTotal + 1.4 * sumRespAlc * sumRespGaba
            let dangerResp = 3.0 * (respRaw / (respRaw + 0.8))

            // Asymmetric DA rise/fall rate trackers (active across pre-window too for cropping invariance)
            let rawRate = step == 0 ? 0.0 : (daElev - daPrev) / dt
            daPrev = daElev
            if rawRate > posRateSmooth {
                posRateSmooth += ((rawRate - posRateSmooth) / P.rateRiseTau) * dt
            } else {
                posRateSmooth += ((max(0.0, rawRate) - posRateSmooth) / P.rateDecayTau) * dt
            }
            let fallInstant = max(0.0, -rawRate)
            if fallInstant > negRateSmooth {
                negRateSmooth += ((fallInstant - negRateSmooth) / 0.12) * dt
            } else {
                negRateSmooth += ((fallInstant - negRateSmooth) / 0.90) * dt
            }
            let posRate = relu(posRateSmooth, 0.04)
            let negRate = relu(negRateSmooth, 0.008)

            // Smooth CNS effect-site equilibration for oral sedatives / anxiolytics (~30-45 min onset)
            sedSmooth += ((sedationRaw - sedSmooth) / 0.55) * dt
            anxSmooth += ((anxiolysisRaw - anxSmooth) / 0.40) * dt
            gabaReliefSmooth += ((gabaReliefRaw - gabaReliefSmooth) / 0.40) * dt
            let anxEff = anxSmooth
            let sedEff = sedSmooth

            // --- Axis 3: Body (Autonomic Arousal + Central LC-NE Wakefulness + Baroreflex) ---
            let rawSympRate = step == 0 ? 0.0 : (daStim - sympPrev) / dt
            sympPrev = daStim
            posSympRateSmooth += ((rawSympRate - posSympRateSmooth) / 0.12) * dt
            let posSympRate = relu(posSympRateSmooth, 0.05)

            let sympStim = max(0.0, (neAut + 0.60 * daStim + 3.1 * sertRel + 0.85 * sumWake) * anxEff)
            let sympPow = pow(sympStim, 1.45)
            let autTarget = sympPow / (sympPow + kAutPow)
            let tauA = autTarget > autWake ? P.tauAut : P.tauAutRelax
            autWake += ((autTarget - autWake) / tauA) * dt

            let cWakeRaw = max(0.0, (0.85 * neDrive + 0.50 * daStim + 0.55 * sertRel + 0.85 * sumWake) * anxEff)
            let cWakeActive = relu(cWakeRaw - 0.085, 0.025)
            let cWakeTarget = cWakeActive / (cWakeActive + P.kCentralWake)
            let tauCW = cWakeTarget > centralWake ? P.tauAut : P.tauAutRelax
            centralWake += ((cWakeTarget - centralWake) / tauCW) * dt

            let bodyBlend = 0.52 * autWake + 0.48 * centralWake
            let bodyPct = min(100.0, max(0.0, P.bodyMax * (bodyBlend / pow(sAut, 0.72))))

            let bpTarget = neAut * anxEff
            cbp += ((0.55 * bpTarget - cbp) / 3.0) * dt
            let bpNet = relu(bpTarget - cbp, 0.02)
            let bpNorm = bpNet / (bpNet + 2.2)
            let deltaSBP = P.deltaSBPMaxMmhg * bpNorm

            let baroDrive = relu(deltaSBP - P.baroSbpThresh, 2.0)
            let baroFactor = 1.0 - P.baroMaxAtten * (baroDrive / (baroDrive + P.baroSbpHalf))

            let betaHrScale = 1.0 / (1.0 + 1.8 * oBeta1)
            let sympHR = P.deltaHRMaxBpm * (autWake * baroFactor + 0.45 * (posSympRate / (posSympRate + 0.60))) * betaHrScale
            let cb1HR = 18.0 * oCb1 * betaHrScale
            let opioidVagal = -3.0 * oMu
            let deltaHR = sympHR + cb1HR + opioidVagal

            // --- Axis 1: Mood (Rush -> Integrated Plateau -> Secondary Comedown Drop) ---
            let shockIn = P.kShockBuild * posRate * (posRate / (posRate + 0.65)) * daStim
            cShock = max(0.0, cShock + (shockIn - cShock / P.tauShockRelax) * dt)

            let highDA = smoothstep(daElev, edge0: 0.65, width: 0.28)
            let fastRouteIntegr = smoothstep(cShock, edge0: 0.12, width: 0.28)
            let adaptDriver = min(1.0, max(highDA, fastRouteIntegr))
            let kappaSEff = min(0.97, P.kappaS + P.kappaSHighBoost * adaptDriver)
            let tauSbuildEff = P.tauSbuild / (1.0 + P.tauSHighAccel * adaptDriver)

            let targetS = kappaSEff * daElev
            let tauS = targetS > cs ? tauSbuildEff : P.tauSrelax
            cs += ((targetS - cs) / tauS) * dt

            let targetFast = P.kappaFast * daElev
            let tauF = targetFast > cFast ? P.tauFastBuild : P.tauFastRelax
            cFast += ((targetFast - cFast) / tauF) * dt

            let daTonicGap = relu(daElev - cs, 0.015)
            let daFastGap = relu(daElev - cFast, 0.015)
            let fastPlateauMask = 1.0 - 0.68 * fastRouteIntegr * (1.0 - smoothstep(daFastGap, edge0: 0.02, width: 0.14))
            let daGap = daTonicGap * fastPlateauMask
            let rateBoost = P.betaRate * (posRate / (posRate + P.kRate))
            let effluxFrac = daRaw > 1e-6 ? ((dRel + disinhib * storeAvail) / daRaw) : 0.0
            let blockerFrac = daRaw > 1e-6 ? (dBlock / daRaw) : 0.0
            let blockerTonic = P.wBlockTonic * blockerFrac * smoothstep(oBlock, edge0: P.blockOccGateEdge, width: P.blockOccGateWidth)
            let rawRew = daGap * (effluxFrac + blockerTonic + rateBoost) + 0.42 * daFastGap * rateBoost
            let rewardNorm = rawRew / (rawRew + P.kRew)

            let d2AntiCrashScale = 1.0 / (1.0 + 3.0 * oD2Blk + 1.4 * oD2Partial)
            let tonicDeficit = relu(cs - daElev, 0.01) * 0.66
            let steepCollapse = smoothstep(negRate, edge0: 0.09, width: 0.14)
            let phasicGate = fastRouteIntegr > 0.25 ? steepCollapse : smoothstep(negRate, edge0: 0.015, width: 0.08)
            let phasicDeficit = relu(cFast - daElev, 0.01) * phasicGate * d2AntiCrashScale
            let daDeficit = tonicDeficit + 1.15 * phasicDeficit
            let fallFactor = 1.0 + P.gammaFall * (negRate / (negRate + P.kFall))
            let wiredFactor = P.gammaWired * autWake * anxEff

            let activeRedoseSuppress = 1.0 - smoothstep(daElev - cs, edge0: 0.08, width: 0.14)
            let offsetReady = max(
                smoothstep(cs - daElev, edge0: -0.04, width: 0.08),
                max(steepCollapse, smoothstep(depFast, edge0: 0.12, width: 0.07) * activeRedoseSuppress),
            )
            let plateauHold = fastRouteIntegr * (1.0 - offsetReady)
            let postPeakGate = smoothstep(0.058 - rewardNorm, edge0: 0.0, width: 0.058)
                * smoothstep(cs, edge0: 0.06, width: 0.12)
                * (1.0 - 0.88 * plateauHold)
                * activeRedoseSuppress
            let slopeStress = 0.40 + 1.15 * (negRate / (negRate + 0.045))
            let wiredExhaust = P.wWiredExhaust * cs * autWake * anxEff * postPeakGate * slopeStress
            let shockExhaust = P.wShockCrash * cShock * postPeakGate * (0.45 + 0.55 * anxEff)
            let depFastStress = 0.28 * relu(depFast - 0.08, 0.04) * postPeakGate
            let depletionSens = 1.0 + 1.6 * depSlow
            let crashDrive = (daDeficit * (fallFactor + wiredFactor) + wiredExhaust + shockExhaust + depFastStress) * depletionSens
            let cdPow = pow(max(0.0, crashDrive), 1.45)
            let daCrashTarget = P.wDaCrash * (cdPow / (cdPow + kDaCrashPow))
            let tauCr = daCrashTarget > daCrashSmooth ? P.tauCrashRise : P.tauCrashFall
            daCrashSmooth += ((daCrashTarget - daCrashSmooth) / tauCr) * dt
            let daCrash = daCrashSmooth

            let acuteMask = 1.0 - 0.65 * smoothstep(rewardNorm, edge0: 0.12, width: 0.30)
            let multiDayAnhedonia = 0.28 * (depSlow / (depSlow + 0.22)) * acuteMask
            let cb1Mood = (0.14 * oCb1) * (1.0 - 0.9 * autWake * anxEff)
            let sertCrashEff = sertCrash * (1.0 - 0.55 * smoothstep(daElev - cs, edge0: 0.05, width: 0.15))
            let moodSigned = rewardNorm + sertWarmth + opioidLiking + gabaReliefSmooth + cb1Mood + psycheMood
                - daCrash - sertCrashEff - multiDayAnhedonia
            let moodCapped = moodSigned > 0.95 ? 0.95 + 0.35 * tanh((moodSigned - 0.95) / 0.35) : moodSigned
            let moodVal = P.feelingMax * moodCapped + moodBaseOffset
            let moodVAS = max(0.0, min(100.0, P.feelingVASMax * max(0.0, moodSigned)))

            // --- Axis 2: Focus & Fatigue (Arnsten Inverted-U + Overstimulation Scatter + Cognitive Wear) ---
            let daAct = daStim * daPostScale
            let cortex = daAct + P.wNEAct * neDrive + P.wSertCortex * sertRel
                + P.wWakeEnergy * min(1.0, sumWake) + P.wA2AEnergy * adenNet
            let highCortex = smoothstep(cortex, edge0: 0.90, width: 0.45)
            let kappaEEff = P.kappaE + P.kappaEHighBoost * highCortex
            let targetE = kappaEEff * cortex
            let tauE = targetE > ce ? P.tauEbuild : P.tauErelax
            ce += ((targetE - ce) / tauE) * dt

            let netCortex = relu(cortex - ce, 0.015)
            let netPow = pow(netCortex, 1.65)
            let actNorm = netPow / (netPow + kActPow)
            let overStim = relu(cortex - P.focusOptCortex, 0.08)
            let arnstenScale = 1.0 - P.kOverStim * (overStim / (overStim + 0.30))
            let focusDrive = actNorm * arnstenScale
            let sertCalm = min(P.sigmaSertCalm * sertRel, focusDrive)

            let severeCortex = relu(cortex - 1.24, 0.12)
            let severeAut = relu(autWake - 0.55, 0.06)
            let overStimScatter = P.wOverStimScatter * (severeCortex / (severeCortex + 0.50))
                * smoothstep(autWake, edge0: 0.42, width: 0.30)
                + (2.8 * severeAut + 3.2 * severeAut * cogWear) * smoothstep(cortex, edge0: 0.65, width: 0.30)

            let wearInput = P.kWearBuild * (relu(cortex - 0.68, 0.12) + 0.85 * relu(autWake - 0.30, 0.10))
            cogWear = max(0.0, min(1.4, cogWear + (wearInput - cogWear / P.tauWearRelax) * dt))

            let cortexDeficit = relu(ce - cortex, 0.015)
            let ceFatigueGate = 0.20 + 0.80 * smoothstep(ce, edge0: 0.32, width: 0.28)
            let reboundFatigue = P.wCorticalFatigue * (cortexDeficit / (cortexDeficit + P.kCorticalFatigue)) * ceFatigueGate
            let wearUnmask = 1.0 - 0.70 * smoothstep(focusDrive, edge0: 0.18, width: 0.32)
            let wearFatigue = (P.wWearFatigue * (cogWear / (cogWear + 0.65))
                + P.wDepFastFatigue * relu(depFast - 0.06, 0.025)) * wearUnmask
                + P.wCrashFatigue * relu(daCrashSmooth - 0.075, 0.055)
            let adenSlump = 0.25 * adenDeficit
            let focusAcuteMask = 1.0 - 0.65 * smoothstep(focusDrive, edge0: 0.15, width: 0.35)
            let multiDayFatigue = 1.6 * depSlow * focusAcuteMask
            let focusVal = P.energyMax * (focusDrive - sertCalm) - overStimScatter - psycheScatter
                - reboundFatigue - wearFatigue - adenSlump - multiDayFatigue - sedEff + focusBaseOffset
            let energyVAS = max(0.0, min(100.0, P.energyVASMax * max(0.0, actNorm - sertCalm)))

            if inWindow, outIdx % strideStep == 0 {
                out.t.append(tt)
                out.eu.append(moodVal)
                out.feelingVAS.append(moodVAS)
                out.drive.append(focusVal)
                out.energyVAS.append(energyVAS)
                out.body.append(bodyPct)
                out.autonomic.append(autWake)
                out.centralWake.append(centralWake)
                out.deltaHR.append(deltaHR)
                out.deltaSBP.append(deltaSBP)
                out.content.append(P.feelingMax * sertWarmth)
                out.liking.append(P.feelingMax * opioidLiking)
                out.depFast.append(depFast)
                out.depSlow.append(depSlow)
                out.cogWear.append(cogWear)
                out.anx.append(multiDayFatigue)
                out.D.append(1.0 + daElev)
                out.adaptedD.append(1.0 + cs)
                out.store.append(storeAvail)
                out.storeSert.append(sertStoreAvail)
                out.oBlock.append(oBlock)
                out.oSertBlock.append(oSertBlock)
                out.oA2A.append(oA2A)
                out.oMelatonin.append(oMel)
                out.sedation.append(sedEff)
                out.htSed.append(P.energyMax * sertCalm)
                out.dyn.append(dyn)
                out.dangerCV.append(4.0 * bpNorm)
                out.dangerResp.append(dangerResp)
                out.recH1.append(oH1)
                out.rec2C.append(o2C)
                out.reca2.append(oA2Antag)
                out.cPlasmaNgMl.append(totalPlasmaNgMl)
            }
        }

        out.endCarryover = EffectCarryoverState(
            depFast: depFast,
            depSlow: depSlow,
            depSert: depSert,
            dyn: dyn,
            cogWear: cogWear,
        )
        return out
    }

    // MARK: - 27-point deterministic uncertainty propagation (10th / 50th / 90th ribbons)

    /// Propagate human PK/PD inter-individual variability (or shrunk MAP posterior SDs) into smooth
    /// 10th / 50th / 90th percentile prediction bands via deterministic 27-point quadrature.
    ///
    /// A canceled task stops between runs and gets bands over the runs made so far; its caller
    /// drops the result.
    static func simulateWithBands(
        _ P: EffectParams = EffectParams(),
        agents: [EffectAgent],
        options: EffectSimulationOptions = .init(),
        posteriorSD: EffectUncertaintySD? = nil,
    ) -> EffectBandedTimeline {
        let sd = posteriorSD ?? EffectUncertaintySD(from: agents.first?.params.iiv ?? .standard)
        let median = simulate(P, agents: agents, options: options)

        let z = 1.2816
        let pts = [-z, 0.0, z]
        let wts = [0.25, 0.50, 0.25]
        var runs: [(timeline: EffectTimeline, weight: Double)] = []
        runs.reserveCapacity(27)

        let base = options.individual
        quadrature: for a in 0 ..< 3 {
            for b in 0 ..< 3 {
                for c in 0 ..< 3 {
                    if Task.isCancelled { break quadrature }
                    let w = wts[a] * wts[b] * wts[c]
                    if a == 1, b == 1, c == 1 {
                        runs.append((median, w))
                    } else {
                        var opt = options
                        opt.individual = EffectIndividualParams(
                            etaCL: base.etaCL + pts[a] * sd.cl,
                            etaLag: base.etaLag + pts[b] * sd.lag,
                            etaEC50: base.etaEC50 + pts[c] * sd.ec50,
                            etaMoodBase: base.etaMoodBase,
                            etaFocusBase: base.etaFocusBase,
                        )
                        runs.append((simulate(P, agents: agents, options: opt), w))
                    }
                }
            }
        }

        func band(for keyPath: KeyPath<EffectTimeline, [Double]>) -> EffectBand {
            let count = median.t.count
            var p10 = [Double](repeating: 0, count: count)
            let p50 = median[keyPath: keyPath]
            var p90 = [Double](repeating: 0, count: count)
            var pairs = [(Double, Double)](repeating: (0, 0), count: runs.count)
            for i in 0 ..< count {
                for k in 0 ..< runs.count {
                    pairs[k] = (runs[k].timeline[keyPath: keyPath][i], runs[k].weight)
                }
                pairs.sort { $0.0 < $1.0 }
                p10[i] = min(p50[i], weightedQuantile(sorted: pairs, q: 0.10))
                p90[i] = max(p50[i], weightedQuantile(sorted: pairs, q: 0.90))
            }
            return EffectBand(p10: p10, p50: p50, p90: p90)
        }

        return EffectBandedTimeline(
            median: median,
            feeling: band(for: \.eu),
            feelingVAS: band(for: \.feelingVAS),
            energy: band(for: \.drive),
            energyVAS: band(for: \.energyVAS),
            body: band(for: \.body),
            autonomic: band(for: \.autonomic),
            deltaHR: band(for: \.deltaHR),
            deltaSBP: band(for: \.deltaSBP),
            uncertaintySD: sd,
            weightedRuns: runs,
        )
    }

    /// Smooth midpoint-CDF linear interpolation over sorted `(value, weight)` pairs.
    static func weightedQuantile(sorted pairs: [(Double, Double)], q: Double) -> Double {
        guard !pairs.isEmpty else { return 0 }
        let totalW = pairs.reduce(0.0) { $0 + $1.1 }
        let target = q * (totalW > 0 ? totalW : 1.0)
        var prevMid = 0.0
        var prevVal = pairs[0].0
        var cum = 0.0
        for (idx, pair) in pairs.enumerated() {
            let mid = cum + 0.5 * pair.1
            if mid >= target {
                if idx == 0 { return pair.0 }
                let frac = (target - prevMid) / max(mid - prevMid, 1e-12)
                return prevVal + frac * (pair.0 - prevVal)
            }
            prevMid = mid
            prevVal = pair.0
            cum += pair.1
        }
        return pairs[pairs.count - 1].0
    }
}
