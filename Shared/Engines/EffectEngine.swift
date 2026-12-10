import Foundation

// MARK: - Formulation & route kinetics

/// One mass-conserving release input component of an oral formulation (IR or XR).
/// Sums of `fraction` across a dose's inputs are normalized to 1.0, conserving total AUC.
nonisolated struct EffectReleaseInput: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// First-order (or Erlang transit) absorption. `tmaxHours == nil` uses the parent substance's IR `ka`.
        case firstOrder(tmaxHours: Double?)
        /// Flip-flop first-order absorption/conversion with explicit absorption half-life in hours
        /// (e.g., Azstarys serdexmethylphenidate prodrug fraction with `t1/2 = 11.7 h`).
        case firstOrderHalfLife(hours: Double)
        /// Zero-order osmotic delivery across `durationHours`. When `ascending` is true (Concerta OROS),
        /// delivery ramps linearly (0.25 -> 1.75, mean 1.0) after a 0.70 h core hydration lag while conserving exact mass.
        case zeroOrder(durationHours: Double, ascending: Bool = false)
    }

    let fraction: Double
    let lagHours: Double
    let kind: Kind

    init(fraction: Double, lagHours: Double = 0, kind: Kind) {
        self.fraction = fraction
        self.lagHours = lagHours
        self.kind = kind
    }
}

/// Route-dependent absorption and two-compartment central redistribution modifiers.
nonisolated struct EffectRouteProfile: Hashable, Sendable {
    let kaMul: Double
    let k12: Double
    let k21Frac: Double
    let lagMul: Double
    let nTransit: Int
    let fMul: Double

    static let oral = Self(kaMul: 1.0, k12: 0.0, k21Frac: 0.22, lagMul: 1.0, nTransit: 2, fMul: 1.0)
    static let oralSolution = Self(kaMul: 0.95, k12: 0.0, k21Frac: 0.22, lagMul: 0.15, nTransit: 1, fMul: 1.0)
    static let sublingual = Self(kaMul: 2.2, k12: 0.6, k21Frac: 0.40, lagMul: 0.20, nTransit: 1, fMul: 1.10)
    static let buccal = Self(kaMul: 1.8, k12: 0.5, k21Frac: 0.40, lagMul: 0.25, nTransit: 1, fMul: 1.05)
    static let insufflation = Self(kaMul: 4.0, k12: 1.2, k21Frac: 0.45, lagMul: 0.08, nTransit: 1, fMul: 1.15)
    static let inhalation = Self(kaMul: 12.0, k12: 3.0, k21Frac: 0.45, lagMul: 0.02, nTransit: 1, fMul: 1.20)
    static let intravenous = Self(kaMul: 25.0, k12: 3.5, k21Frac: 0.45, lagMul: 0.0, nTransit: 1, fMul: 1.30)
    static let intramuscular = Self(kaMul: 4.0, k12: 1.0, k21Frac: 0.40, lagMul: 0.15, nTransit: 1, fMul: 1.20)
    static let subcutaneous = Self(kaMul: 3.0, k12: 0.6, k21Frac: 0.40, lagMul: 0.25, nTransit: 1, fMul: 1.15)
    static let transdermal = Self(kaMul: 0.4, k12: 0.0, k21Frac: 0.22, lagMul: 1.50, nTransit: 2, fMul: 1.0)
    static let rectal = Self(kaMul: 3.0, k12: 0.8, k21Frac: 0.45, lagMul: 0.15, nTransit: 1, fMul: 1.15)

    var isOralFamily: Bool {
        k12 == 0 && lagMul >= 0.14 && kaMul <= 1.1
    }

    static func from(_ route: RouteOfAdministration) -> Self {
        switch route {
        case .oral, .other: .oral
        case .sublingual: .sublingual
        case .buccal: .buccal
        case .insufflation: .insufflation
        case .inhalation: .inhalation
        case .intravenous: .intravenous
        case .intramuscular: .intramuscular
        case .subcutaneous: .subcutaneous
        case .transdermal: .transdermal
        case .rectal: .rectal
        }
    }
}

// MARK: - Per-substance pharmacology parameters

/// Multi-receptor antagonist half-occupancy constants (unbound nM).
nonisolated struct ReceptorAffinities: Equatable, Hashable, Sendable {
    var h1, a2, c2C, c2A: Double?

    init(h1: Double? = nil, a2: Double? = nil, c2C: Double? = nil, c2A: Double? = nil) {
        self.h1 = h1
        self.a2 = a2
        self.c2C = c2C
        self.c2A = c2A
    }
}

/// Population inter-individual variability log-SDs for one substance.
nonisolated struct InterIndividualVariability: Equatable, Hashable, Sendable {
    var omegaCL: Double
    var omegaLag: Double
    var omegaEC50: Double

    static let standard = Self(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.28)
}

/// Mechanistic PK/PD specification of one substance. Pure data.
nonisolated struct SubstanceModelParams: Equatable, Hashable, Sendable {
    // Pharmacokinetics
    var mw: Double // molecular weight (g/mol)
    var freebaseFraction: Double // salt -> freebase mass fraction
    var fu: Double // unbound plasma fraction
    var vdF_L: Double // apparent steady-state volume of distribution (L)
    var ke: Double // elimination rate constant (1/h)
    var ka: Double // oral absorption rate constant (1/h)
    var tLagHours: Double // baseline oral absorption lag (h)
    var mealLagScale: Double // multiplier on meal gastric-emptying delay
    var refDoseMg: Double // reference clinical/common dose (mg)

    // Prodrug conversion (e.g. Lisdexamfetamine -> d-amphetamine)
    var isProdrug: Bool
    var prodrugLagHours: Double
    var kConvPerHour: Double

    // Transporter & operational PD
    var c50DaNm: Double // unbound concentration (nM) at half-maximal primary transporter engagement
    var wDAT: Double
    var wNET: Double
    var wSERT: Double
    var deplete: Double // vesicular store-depletion susceptibility (VMAT2 substrate)
    var releaser: Bool // substrate releaser (true) vs reuptake blocker (false)
    var koff: Double? // DAT dissociation rate (1/h); nil defaults to 8.0

    // Non-transporter mechanisms (0 / nil = inert)
    var mu: Double
    var muEff: Double
    var c50MuNm: Double
    var gaba: Double
    var c50GabaNm: Double
    var cae: Double
    var resp: Double
    var rec: ReceptorAffinities?

    // Population IIV priors (log-SD)
    var iiv: InterIndividualVariability

    init(
        ke: Double,
        ka: Double,
        refDoseMg: Double,
        mw: Double = 200.0,
        freebaseFraction: Double = 0.80,
        fu: Double = 0.70,
        vdF_L: Double = 300.0,
        tLagHours: Double = 0.25,
        mealLagScale: Double = 0.7,
        isProdrug: Bool = false,
        prodrugLagHours: Double = 0.95,
        kConvPerHour: Double = 0.82,
        c50DaNm: Double? = nil,
        wDAT: Double = 0,
        wNET: Double = 0,
        wSERT: Double = 0,
        deplete: Double = 0,
        releaser: Bool = false,
        koff: Double? = nil,
        mu: Double = 0,
        muEff: Double = 1,
        c50MuNm: Double? = nil,
        gaba: Double = 0,
        c50GabaNm: Double? = nil,
        cae: Double = 0,
        resp: Double = 0,
        rec: ReceptorAffinities? = nil,
        iiv: InterIndividualVariability = .standard,
    ) {
        self.mw = mw
        self.freebaseFraction = freebaseFraction
        self.fu = fu
        self.vdF_L = vdF_L
        self.ke = ke
        self.ka = ka
        self.tLagHours = tLagHours
        self.mealLagScale = mealLagScale
        self.refDoseMg = refDoseMg
        self.isProdrug = isProdrug
        self.prodrugLagHours = prodrugLagHours
        self.kConvPerHour = kConvPerHour

        // When no absolute in-vivo C50 is provided (uncurated interacting drugs), anchor C50 to the
        // estimated unbound concentration at refDoseMg so amt = doseMg / refDoseMg maps to x ~ 1.0.
        let estUnboundAtRef = max(
            1.0,
            (refDoseMg * freebaseFraction / max(vdF_L, 1.0)) * 1000.0 * 0.65 * (fu / max(mw, 1.0)) * 1000.0,
        )
        self.c50DaNm = c50DaNm ?? estUnboundAtRef
        self.wDAT = wDAT
        self.wNET = wNET
        self.wSERT = wSERT
        self.deplete = deplete
        self.releaser = releaser
        self.koff = koff
        self.mu = mu
        self.muEff = muEff
        self.c50MuNm = c50MuNm ?? estUnboundAtRef
        self.gaba = gaba
        self.c50GabaNm = c50GabaNm ?? estUnboundAtRef
        self.cae = cae
        self.resp = resp
        self.rec = rec
        self.iiv = iiv
    }
}

// MARK: - Identifiable v2 structural PD parameters

/// Parsimonious, identifiable 3-channel PopPK-PD parameters (8 fitted stimulant parameters + physiological constants).
/// Matches `piru-effect-model/v2/engine.js` `CORE_PARAMS` and `DISPLAY_SCALES` 1:1.
nonisolated struct EffectParams: Equatable, Sendable {
    // Blocker DAT transduction (Volkow 1998 PET + Stoops 2004 + Sulzer 2005)
    var alphaBlock = 0.72
    var eBlock = 0.28

    // Channel 1: Feeling (clockwise acute tolerance + rate-weighted concave Hill)
    var kappaS = 0.88
    var tauSbuild = 4.46
    var tauSrelax = 4.0
    var betaRate = 0.44
    var kRate = 1.0
    var kRew = 0.76

    // Channel 2: Energy / Focus (cortical activation + Swanson 1999 adaptation)
    var wNEAct = 0.35
    var kappaE = 0.58
    var tauEbuild = 2.62
    var tauErelax = 14.0
    var kAct = 0.45

    // Channel 3: Autonomic / Wakefulness (ΔHR, ΔSBP & Sleep Horizon; baroreflex-buffered)
    var tauAut = 0.55
    var tauAutRelax = 2.2
    var kAut = 5.06
    var kBaro = 5.00

    // Vesicular reserve (Boileau 2010 single-dose sparing + Boileau 2016 multi-day slow clock)
    var drainRate = 0.022
    var fastRefillRate = 0.20
    var synthSuppr = 0.45
    var slowGateThreshold = 0.14
    var slowGateWidth = 0.10
    var slowBuildRate = 0.032
    var slowRelaxTauHours = 240.0

    // Adjunct mechanisms (releaser 5-HT warmth, opioid µ/dynorphin, GABA-A, H1/α2/5-HT2)
    var wSertWarmth = 0.95
    var tauSertBuildHours = 1.2
    var tauSertRelaxHours = 2.5
    var kSertWarmth = 0.65
    var sigmaSertCalm = 0.35

    var gMuDisinhib = 1.4
    var gMuLiking = 1.2
    var kDynOp = 0.14
    var kDynDA = 0.025
    var dynDaThreshold = 2.4
    var tauDynHours = 10.0
    var kKorDA = 0.45
    var gKorDysphoria = 0.90

    var sedOp = 0.85
    var sedGaba = 1.25
    var sedH1 = 1.80
    var anxioGaba = 0.45
    var anxio5HT2A = 0.35

    // Display unit scales
    var feelingMax = 1.5
    var feelingVASMax = 100.0
    var energyMax = 3.6
    var energyVASMax = 44.0
    var deltaHRMaxBpm = 42.0
    var deltaSBPMaxMmhg = 44.0
}

// MARK: - Session, tolerance & individual inputs

/// One dose event in real milligrams, with route, optional formulation release profile, and meal lag.
nonisolated struct EffectDose: Hashable, Sendable {
    var t: Double // hours relative to session origin
    var mg: Double
    var route: EffectRouteProfile
    var releaseInputs: [EffectReleaseInput]?
    var mealLagHours: Double
    var lagOverrideHours: Double?

    init(
        t: Double,
        mg: Double,
        route: EffectRouteProfile = .oral,
        releaseInputs: [EffectReleaseInput]? = nil,
        mealLagHours: Double = 0,
        lagOverrideHours: Double? = nil,
    ) {
        self.t = t
        self.mg = mg
        self.route = route
        self.releaseInputs = releaseInputs
        self.mealLagHours = mealLagHours
        self.lagOverrideHours = lagOverrideHours
    }
}

/// One substance-instance in a session carrying its pharmacology and dose events.
nonisolated struct EffectAgent: Hashable, Sendable {
    var params: SubstanceModelParams
    var doses: [EffectDose]

    init(params: SubstanceModelParams, doses: [EffectDose]) {
        self.params = params
        self.doses = doses
    }

    /// Convenience for single-route mg doses at specified hours.
    init(
        params: SubstanceModelParams,
        doseMg: Double,
        at times: [Double] = [0],
        route: EffectRouteProfile = .oral,
        releaseInputs: [EffectReleaseInput]? = nil,
        mealLagHours: Double = 0,
    ) {
        self.params = params
        self.doses = doseMg > 0
            ? times.map {
                EffectDose(
                    t: $0,
                    mg: doseMg,
                    route: route,
                    releaseInputs: releaseInputs,
                    mealLagHours: mealLagHours,
                )
            }
            : []
    }
}

/// Per-transporter baseline tolerance multipliers (`exp(sAdaptive + sDeep)` only; never includes `sAcute`).
nonisolated struct EffectToleranceInput: Hashable, Sendable {
    var sDAT: Double = 1.0
    var sNET: Double = 1.0
    var sSERT: Double = 1.0
    var sAutonomic: Double = 1.0

    static let naive = Self()
}

/// Individual random effects (log-scale shifts around population median; 0 = population typical).
nonisolated struct EffectIndividualParams: Hashable, Sendable {
    var etaCL: Double = 0.0
    var etaLag: Double = 0.0
    var etaEC50: Double = 0.0

    static let population = Self()
}

/// Uncertainty standard deviations (population omega prior or shrunk MAP posterior SDs).
nonisolated struct EffectUncertaintySD: Hashable, Sendable {
    var cl: Double
    var lag: Double
    var ec50: Double

    init(cl: Double, lag: Double, ec50: Double) {
        self.cl = cl
        self.lag = lag
        self.ec50 = ec50
    }

    init(from iiv: InterIndividualVariability) {
        cl = iiv.omegaCL
        lag = iiv.omegaLag
        ec50 = iiv.omegaEC50
    }
}

/// Optional simulation overrides (tolerance, personal MAP parameters, initial multi-day store state).
nonisolated struct EffectSimulationOptions: Hashable, Sendable {
    var tMax: Double = 24.0
    var dt: Double = 0.5 / 60.0
    var sampleStride: Int = 2
    var tolerance: EffectToleranceInput = .naive
    var individual: EffectIndividualParams = .population
    var initialDepFast: Double = 0.0
    var initialDepSlow: Double = 0.0
    var keOverridePerHour: Double?
    var vdOverrideL: Double?
}

// MARK: - Output timelines & uncertainty ribbons

/// Sampled 10th / 50th / 90th percentile prediction ribbon for one channel.
nonisolated struct EffectBand: Equatable, Sendable {
    var p10: [Double]
    var p50: [Double]
    var p90: [Double]
}

/// The modeled effect timeline on a uniform time grid `t` (hours).
nonisolated struct EffectTimeline: Equatable, Sendable {
    var t: [Double] = []
    /// Feeling (hedonic / liking in model units; 0..~1.5, negative only on opioid dynorphin tail).
    var eu: [Double] = []
    /// Feeling projected onto 0..100 mm VAS.
    var feelingVAS: [Double] = []
    /// Sustained Focus / Energy (model units; 0..~3.6, negative on sedation or multi-day fatigue).
    var drive: [Double] = []
    /// Energy projected onto 0..100 mm Stimulated VAS.
    var energyVAS: [Double] = []
    /// Non-tolerizing sympathetic arousal / wakefulness drive (0..1; powers Sleep Horizon).
    var autonomic: [Double] = []
    /// Estimated Δ heart rate above resting (bpm).
    var deltaHR: [Double] = []
    /// Estimated Δ systolic blood pressure above resting (mmHg).
    var deltaSBP: [Double] = []
    /// Serotonin warmth contribution to Feeling.
    var content: [Double] = []
    /// Opioid µ liking minus dynorphin dysphoria.
    var liking: [Double] = []
    /// Slow multi-day vesicular reserve deficit (0..0.60; near 0 on single clinical doses).
    var depSlow: [Double] = []
    /// Multi-day fatigue / strain indicator (`anx` compatibility channel).
    var anx: [Double] = []
    /// 1 + extracellular dopamine elevation (1 = resting).
    var D: [Double] = []
    /// 1 + acute hedonic adaptation set-point `Cs`.
    var adaptedD: [Double] = []
    /// Vesicular dopamine store available (1 = full).
    var store: [Double] = []
    /// Competitive blocker DAT occupancy (0..1, Volkow PET-anchored).
    var oBlock: [Double] = []
    /// Sedation drive (opioid + GABA-A + H1).
    var sedation: [Double] = []
    /// Serotonin somatic calming applied to Energy (capped at baseline).
    var htSed: [Double] = []
    /// Opioid dynorphin state.
    var dyn: [Double] = []
    /// Cardiovascular autonomic strain (0..4 scale).
    var dangerCV: [Double] = []
    /// Opioid respiratory strain (0..3 scale).
    var dangerResp: [Double] = []
    /// Multi-receptor antagonist occupancies (mirtazapine).
    var recH1: [Double] = []
    var rec2C: [Double] = []
    var reca2: [Double] = []
    /// Summed total plasma concentration across agents (ng/mL) for diagnostic parity tests.
    var cPlasmaNgMl: [Double] = []
}

/// Complete banded simulation output (median trajectory + 80% uncertainty ribbons).
nonisolated struct EffectBandedTimeline: Equatable, Sendable {
    var median: EffectTimeline
    var feeling: EffectBand
    var feelingVAS: EffectBand
    var energy: EffectBand
    var energyVAS: EffectBand
    var autonomic: EffectBand
    var deltaHR: EffectBand
    var deltaSBP: EffectBand
    var uncertaintySD: EffectUncertaintySD
    /// Weighted sigma-point runs (kept so Sleep Horizon propagates the exact same 27 runs).
    var weightedRuns: [(timeline: EffectTimeline, weight: Double)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        // Every stored band; `weightedRuns` are the runs the bands were reduced from.
        lhs.median == rhs.median
            && lhs.feeling == rhs.feeling
            && lhs.feelingVAS == rhs.feelingVAS
            && lhs.energy == rhs.energy
            && lhs.energyVAS == rhs.energyVAS
            && lhs.autonomic == rhs.autonomic
            && lhs.deltaHR == rhs.deltaHR
            && lhs.deltaSBP == rhs.deltaSBP
            && lhs.uncertaintySD == rhs.uncertaintySD
    }
}

// MARK: - Core PopPK-PD Engine

nonisolated enum EffectEngine {
    /// Zero-pinned C¹ rectifier: exact 0 for x <= 0, x for x >= b, smooth cubic corner in (0, b).
    @inline(__always)
    static func relu(_ x: Double, _ b: Double = 0.05) -> Double {
        if x <= 0 { return 0 }
        if x >= b { return x }
        return (x * x * (2 * b - x)) / (b * b)
    }

    /// C¹ smoothstep in [0, 1].
    @inline(__always)
    static func smoothstep(_ x: Double, edge0: Double, width: Double) -> Double {
        if width <= 0 { return x >= edge0 ? 1 : 0 }
        let t = max(0, min(1, (x - edge0) / width))
        return t * t * (3 - 2 * t)
    }

    /// Invert Bateman Tmax = ln(ka/ke) / (ka - ke) for ka > ke (1/h).
    static func kaFromTmax(_ tmaxHours: Double, ke: Double) -> Double {
        guard tmaxHours > 0, ke > 0 else { return 4 * max(ke, 0.1) }
        var ka = max(ke * 2.0, 2.0 / tmaxHours)
        for _ in 0 ..< 60 {
            if ka <= ke * 1.001 { ka = ke * 1.02 }
            let f = log(ka / ke) / (ka - ke) - tmaxHours
            let d = (ka - ke) * (ka - ke)
            let df = ((ka - ke) / ka - log(ka / ke)) / d
            if abs(df) < 1e-14 { break }
            let next = ka - f / df
            ka = max(ke * 1.005, next)
            if abs(next - ka) < 1e-7 { break }
        }
        return ka
    }

    // MARK: - Mass-conserving convolution PK

    struct PKTrajectory: Sendable {
        let cPlasmaNgMl: [Double]
        let cUnboundNm: [Double]
    }

    /// Compute mass-conserving plasma (ng/mL) and unbound (nM) trajectories for one agent.
    /// Pre-window doses (`d.t < 0`) are integrated from `min(0, minDoseT)` so their decaying tail at t >= 0 is exact.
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

        let keBase = max(1e-4, options.keOverridePerHour ?? spec.ke)
        let ke = max(1e-4, keBase * exp(options.individual.etaCL))
        let vdF = max(1.0, options.vdOverrideL ?? spec.vdF_L)
        let lagFactor = exp(options.individual.etaLag)
        let kaFactor = exp(-0.5 * options.individual.etaLag)

        struct RouteGroupKey: Hashable {
            let k12Bits: UInt64
            let k21Bits: UInt64
        }
        var groupOrder: [RouteGroupKey] = []
        var groupInputs: [RouteGroupKey: (k12: Double, k21: Double, input: [Double])] = [:]

        for d in doses where d.mg > 0 {
            let k12 = d.route.k12
            let k21 = k12 * d.route.k21Frac
            let key = RouteGroupKey(k12Bits: k12.bitPattern, k21Bits: k21.bitPattern)
            if groupInputs[key] == nil {
                groupOrder.append(key)
                groupInputs[key] = (k12, k21, [Double](repeating: 0, count: totalSteps + 1))
            }

            let totalBaseMg = d.mg * spec.freebaseFraction * d.route.fMul
            let mealLag = d.mealLagHours * spec.mealLagScale
            let shiftedT = d.t + preWindowHours

            // Case 1: Prodrug (Lisdexamfetamine -> d-amphetamine)
            if spec.isProdrug, d.route.isOralFamily {
                let tLag = ((d.lagOverrideHours ?? spec.prodrugLagHours) + mealLag) * lagFactor
                let kConv = spec.kConvPerHour * kaFactor
                let startIdx = max(0, Int(((shiftedT + tLag) / dt).rounded()))
                if startIdx <= totalSteps {
                    var pro = totalBaseMg
                    let decay = exp(-kConv * dt)
                    var inp = groupInputs[key]!.input
                    for i in startIdx ... totalSteps {
                        let pNext = pro * decay
                        inp[i] += (pro - pNext) / dt
                        pro = pNext
                    }
                    groupInputs[key]!.input = inp
                }
                continue
            }

            // Case 2: Formulation release profile (IR default or XR from product_release)
            let releaseInputs: [EffectReleaseInput] = if let rel = d.releaseInputs, !rel.isEmpty, d.route.isOralFamily {
                rel
            } else {
                [EffectReleaseInput(fraction: 1.0, lagHours: 0, kind: .firstOrder(tmaxHours: nil))]
            }
            let fracSum = releaseInputs.reduce(0.0) { $0 + $1.fraction }
            let normDenom = fracSum > 0 ? fracSum : 1.0
            var inp = groupInputs[key]!.input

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
                    let i0 = max(0, rawI0)
                    let i1 = min(totalSteps, rawI0 + steps)
                    var wSum = 0.0
                    for k in 0 ..< steps {
                        let f = (Double(k) + 0.5) / Double(steps)
                        wSum += ascending ? (0.25 + 1.50 * f) : 1.0
                    }
                    let unitMass = compMg / max(wSum, 1e-12)
                    if i0 < i1 {
                        for i in i0 ..< min(i1, totalSteps + 1) {
                            let f = (Double(i - rawI0) + 0.5) / Double(steps)
                            let w = ascending ? (0.25 + 1.50 * f) : 1.0
                            inp[i] += (unitMass * w) / dt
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
                    g[0] = compMg
                    let i0 = max(0, Int((tStart / dt).rounded()))
                    let decay = exp(-kTr * dt)
                    if i0 <= totalSteps {
                        for i in i0 ... totalSteps {
                            var flow = 0.0
                            for j in 0 ..< nTr {
                                let cur = g[j] + flow
                                let nxt = cur * decay
                                flow = cur - nxt
                                g[j] = nxt
                            }
                            inp[i] += flow / dt
                        }
                    }

                case let .firstOrderHalfLife(halfLifeHours):
                    let kaComp = (log(2.0) / max(halfLifeHours, dt)) * kaFactor
                    var gut = compMg
                    let i0 = max(0, Int((tStart / dt).rounded()))
                    let decay = exp(-kaComp * dt)
                    if i0 <= totalSteps {
                        for i in i0 ... totalSteps {
                            let nxt = gut * decay
                            inp[i] += (gut - nxt) / dt
                            gut = nxt
                        }
                    }
                }
            }
            groupInputs[key]!.input = inp
        }

        // Integrate linear 1- or 2-compartment disposition (Rowland-Tozer V_ss conservation: V_c = V_ss / (1 + k12/k21), k10 = ke * (1 + k12/k21)).
        var cPlasmaFull = [Double](repeating: 0, count: totalSteps + 1)
        let ngPerMgSS = 1000.0 / vdF
        for key in groupOrder {
            guard let group = groupInputs[key] else { continue }
            let distRatio = (group.k12 > 0 && group.k21 > 0) ? (1.0 + group.k12 / group.k21) : 1.0
            let k10 = ke * distRatio
            let cScale = ngPerMgSS * distRatio
            var ac = 0.0, ap = 0.0
            let inp = group.input
            for i in 0 ... totalSteps {
                cPlasmaFull[i] += ac * cScale
                let u = inp[i]
                let dac1 = u - (k10 + group.k12) * ac + group.k21 * ap
                let dap1 = group.k12 * ac - group.k21 * ap
                let acMid = max(0, ac + 0.5 * dt * dac1)
                let apMid = max(0, ap + 0.5 * dt * dap1)
                let uNext = i < totalSteps ? inp[i + 1] : 0.0
                let uMid = 0.5 * (u + uNext)
                let dac2 = uMid - (k10 + group.k12) * acMid + group.k21 * apMid
                let dap2 = group.k12 * acMid - group.k21 * apMid
                ac = max(0, ac + dt * dac2)
                ap = max(0, ap + dt * dap2)
            }
        }

        var cPlasma = [Double](repeating: 0, count: n + 1)
        var cUnbound = [Double](repeating: 0, count: n + 1)
        let nMPerNgMl = (spec.fu / max(spec.mw, 1.0)) * 1000.0
        for i in 0 ... n {
            let p = cPlasmaFull[preSteps + i]
            cPlasma[i] = p
            cUnbound[i] = p * nMPerNgMl
        }
        return PKTrajectory(cPlasmaNgMl: cPlasma, cUnboundNm: cUnbound)
    }

    // MARK: - Single session simulation

    /// Simulate one multi-substance session on the v2 3-channel PopPK-PD controller.
    static func simulate(
        _ P: EffectParams = EffectParams(),
        agents: [EffectAgent],
        options: EffectSimulationOptions = .init(),
    ) -> EffectTimeline {
        let dt = max(options.dt, 1e-4)
        let n = max(1, Int((max(options.tMax, dt) / dt).rounded()))
        let strideStep = max(1, options.sampleStride)

        struct SimAgent {
            let spec: SubstanceModelParams
            let pk: PKTrajectory
            var oBlock: Double = 0.0
        }
        var simAgents = agents.map { agent in
            SimAgent(
                spec: agent.params,
                pk: simulatePK(spec: agent.params, doses: agent.doses, options: options),
            )
        }

        let sDAT = max(1.0, options.tolerance.sDAT)
        let sNET = max(1.0, options.tolerance.sNET)
        let sSERT = max(1.0, options.tolerance.sSERT)
        let sAut = max(1.0, options.tolerance.sAutonomic)
        let ec50Scale = exp(options.individual.etaEC50)

        var depFast = options.initialDepFast
        var depSlow = options.initialDepSlow
        var dyn = 0.0
        var cSert = 0.0
        var cs = 0.0
        var ce = 0.0
        var cbp = 0.0
        var autWake = 0.0
        var daPrev = 0.0
        var rateSmooth = 0.0

        var out = EffectTimeline()
        let outCap = n / strideStep + 1
        out.t.reserveCapacity(outCap)
        out.eu.reserveCapacity(outCap)
        out.feelingVAS.reserveCapacity(outCap)
        out.drive.reserveCapacity(outCap)
        out.energyVAS.reserveCapacity(outCap)
        out.autonomic.reserveCapacity(outCap)
        out.deltaHR.reserveCapacity(outCap)
        out.deltaSBP.reserveCapacity(outCap)
        out.content.reserveCapacity(outCap)
        out.liking.reserveCapacity(outCap)
        out.depSlow.reserveCapacity(outCap)
        out.anx.reserveCapacity(outCap)
        out.D.reserveCapacity(outCap)
        out.adaptedD.reserveCapacity(outCap)
        out.store.reserveCapacity(outCap)
        out.oBlock.reserveCapacity(outCap)
        out.sedation.reserveCapacity(outCap)
        out.htSed.reserveCapacity(outCap)
        out.dyn.reserveCapacity(outCap)
        out.dangerCV.reserveCapacity(outCap)
        out.dangerResp.reserveCapacity(outCap)
        out.recH1.reserveCapacity(outCap)
        out.rec2C.reserveCapacity(outCap)
        out.reca2.reserveCapacity(outCap)
        out.cPlasmaNgMl.reserveCapacity(outCap)

        for i in 0 ... n {
            let tt = Double(i) * dt

            // 1. Competitive blocker DAT occupancy (Volkow 1998 PET-anchored)
            var oBlockTotal = 0.0
            for a in simAgents where !a.spec.releaser && a.spec.wDAT > 0 {
                oBlockTotal += a.oBlock
            }
            let oFree = max(0.0, 1.0 - oBlockTotal)

            var xRelDAT = 0.0, xNET = 0.0, xNETAut = 0.0, xSERTRel = 0.0
            var drainDrive = 0.0
            var sumMu = 0.0, maxMuEff = 0.0, sumGaba = 0.0, sumResp = 0.0
            var oH1 = 0.0, oA2 = 0.0, o2C = 0.0, o2A = 0.0
            var totalPlasmaNgMl = 0.0

            for k in simAgents.indices {
                let cu = simAgents[k].pk.cUnboundNm[i]
                totalPlasmaNgMl += simAgents[k].pk.cPlasmaNgMl[i]
                if cu <= 0, simAgents[k].oBlock <= 1e-9 { continue }
                let sp = simAgents[k].spec
                let c50 = max(1e-6, sp.c50DaNm * ec50Scale)

                if !sp.releaser, sp.wDAT > 0 {
                    let xDatBlock = (cu * sp.wDAT) / (c50 * sDAT)
                    let koff = sp.koff ?? 8.0
                    let oNext = simAgents[k].oBlock + koff * (xDatBlock * oFree - simAgents[k].oBlock) * dt
                    simAgents[k].oBlock = max(0.0, min(0.98, oNext))
                } else if sp.releaser, sp.wDAT > 0 {
                    let xDatRel = (cu * sp.wDAT) / (c50 * sDAT)
                    xRelDAT += xDatRel
                    drainDrive += sp.deplete * xDatRel
                }

                if sp.wNET > 0, c50 < 1e8 {
                    xNET += (cu * sp.wNET) / (c50 * sNET)
                    xNETAut += (cu * sp.wNET) / (c50 * sAut)
                }
                if sp.wSERT > 0, c50 < 1e8, sp.releaser {
                    xSERTRel += (cu * sp.wSERT) / (c50 * sSERT)
                }

                if sp.mu > 0, sp.c50MuNm > 0 {
                    sumMu += (sp.mu * cu) / (sp.c50MuNm * ec50Scale)
                    if sp.muEff > maxMuEff { maxMuEff = sp.muEff }
                }
                if sp.gaba > 0, sp.c50GabaNm > 0 {
                    sumGaba += (sp.gaba * cu) / (sp.c50GabaNm * ec50Scale)
                }
                if sp.resp > 0, sp.c50MuNm > 0 {
                    sumResp += (sp.resp * cu) / (sp.c50MuNm * ec50Scale)
                }
                if let r = sp.rec {
                    if let v = r.h1, v > 0 { oH1 += cu / (cu + v) }
                    if let v = r.a2, v > 0 { oA2 += cu / (cu + v) }
                    if let v = r.c2C, v > 0 { o2C += cu / (cu + v) }
                    if let v = r.c2A, v > 0 { o2A += cu / (cu + v) }
                }
            }
            oH1 = min(1.0, oH1); oA2 = min(1.0, oA2); o2C = min(1.0, o2C); o2A = min(1.0, o2A)

            var oBlock = 0.0
            for a in simAgents where !a.spec.releaser && a.spec.wDAT > 0 {
                oBlock += a.oBlock
            }
            oBlock = min(0.98, oBlock)
            let effGate = max(0.0, 1.0 - oBlock)

            // 2. Vesicular reserve (fast hours-clock + heavy-gated multi-day slow clock)
            let storeAvail = max(0.05, 1.0 - depFast - depSlow)

            // 3. Extracellular DA lift + non-stimulant disinhibition & opioid dynorphin feedback
            let dBlock = P.eBlock * (oBlock / (1.0 - P.alphaBlock * oBlock))
            let dRel = (xRelDAT / (xRelDAT + 1.0)) * storeAvail * effGate
            let oMu = maxMuEff * (sumMu / (sumMu + 1.0))
            let oGaba = sumGaba / (sumGaba + 1.0)
            let disinhib = P.gMuDisinhib * oMu + 0.25 * oGaba + 0.35 * o2C
            let daRaw = dBlock + dRel + disinhib * storeAvail

            let dynDrive = P.kDynOp * oMu + P.kDynDA * relu(daRaw - P.dynDaThreshold)
            dyn = max(0.0, dyn + (dynDrive - dyn / P.tauDynHours) * dt)
            let daElev = daRaw / (1.0 + P.kKorDA * dyn)

            let fastDrain = P.drainRate * drainDrive * storeAvail * effGate
            let synthGate = 1.0 / (1.0 + P.synthSuppr * daElev)
            let fastRefill = P.fastRefillRate * depFast * synthGate
            depFast = max(0.0, min(0.85, depFast + (fastDrain - fastRefill) * dt))

            let slowGate = smoothstep(depFast, edge0: P.slowGateThreshold, width: P.slowGateWidth)
            let slowBuild = P.slowBuildRate * slowGate * (1.0 - depSlow)
            let slowRelax = depSlow / P.slowRelaxTauHours
            depSlow = max(0.0, min(0.60, depSlow + (slowBuild - slowRelax) * dt))

            // 4. Noradrenergic, serotonergic & adjunct drives
            let neDrive = (xNET + 0.5 * oA2) / (xNET + 0.5 * oA2 + 1.0)
            let neAut = xNETAut + 0.5 * oA2
            let sertRel = xSERTRel / (xSERTRel + 1.0)

            let tauSert = sertRel > cSert ? P.tauSertBuildHours : P.tauSertRelaxHours
            cSert += ((0.85 * sertRel - cSert) / tauSert) * dt
            let sertGap = relu(sertRel - cSert)
            let sertWarmth = P.wSertWarmth * sertGap / (sertGap + P.kSertWarmth)

            let opioidLiking = P.gMuLiking * oMu - P.gKorDysphoria * dyn
            let sedation = P.sedOp * oMu + P.sedGaba * oGaba + P.sedH1 * oH1
            let anxiolysis = 1.0 / (1.0 + P.anxioGaba * oGaba + P.anxio5HT2A * o2A)
            let dangerResp = 3.0 * (sumResp / (sumResp + 0.8))

            // Smoothed positive rate of rise of DA elevation
            let rawRate = i == 0 ? 0.0 : (daElev - daPrev) / dt
            daPrev = daElev
            rateSmooth += ((rawRate - rateSmooth) / 0.12) * dt
            let posRate = relu(rateSmooth, 0.05)

            // --- Channel 1: Feeling (Hedonic / Liking) ---
            let targetS = P.kappaS * daElev
            let tauS = targetS > cs ? P.tauSbuild : P.tauSrelax
            cs += ((targetS - cs) / tauS) * dt

            let daGap = relu(daElev - cs, 0.02)
            let rateBoost = P.betaRate * (posRate / (posRate + P.kRate))
            let effluxFrac = daRaw > 1e-6 ? (dRel / daRaw) : 0.0
            let rawRew = daGap * (effluxFrac + rateBoost)
            let rewardNorm = rawRew / (rawRew + P.kRew)
            let feelingNorm = rewardNorm + sertWarmth + opioidLiking
            let feelingVal = P.feelingMax * feelingNorm
            let feelingVAS = max(0.0, min(100.0, P.feelingVASMax * feelingNorm))

            // --- Channel 2: Energy / Focus (Sustained Cortical Activation) ---
            let daAct = dBlock + dRel
            let cortex = daAct + P.wNEAct * neDrive
            let targetE = P.kappaE * cortex
            let tauE = targetE > ce ? P.tauEbuild : P.tauErelax
            ce += ((targetE - ce) / tauE) * dt

            let netCortex = relu(cortex - ce, 0.015)
            let netPow = pow(netCortex, 1.65)
            let kActPow = pow(P.kAct, 1.65)
            let actNorm = netPow / (netPow + kActPow)
            let sertCalm = min(P.sigmaSertCalm * sertRel, actNorm)
            let multiDayFatigue = 1.6 * depSlow
            let energyVal = P.energyMax * (actNorm - sertCalm) - multiDayFatigue - sedation
            let energyVAS = max(0.0, min(100.0, P.energyVASMax * max(0.0, actNorm - sertCalm)))

            // --- Channel 3: Autonomic Arousal (ΔHR, ΔSBP & Sleep Horizon Wakefulness) ---
            let sympInput = max(0.0, (neAut + 0.60 * daRaw + 2.5 * sertRel) * anxiolysis)
            let sympPow = pow(sympInput, 1.45)
            let autTarget = sympPow / (sympPow + pow(P.kAut, 1.45))
            let tauA = autTarget > autWake ? P.tauAut : P.tauAutRelax
            autWake += ((autTarget - autWake) / tauA) * dt

            let bpTarget = neAut * anxiolysis
            cbp += ((0.55 * bpTarget - cbp) / 3.0) * dt
            let bpNet = relu(bpTarget - cbp, 0.02)
            let bpNorm = bpNet / (bpNet + 2.2)
            let deltaSBP = P.deltaSBPMaxMmhg * bpNorm

            let baroExcess = relu(deltaSBP - 24.0, 2.0) / 10.0
            let baroFactor = 1.0 / (1.0 + P.kBaro * baroExcess)
            let deltaHR = P.deltaHRMaxBpm * (autWake * baroFactor + 0.45 * (posRate / (posRate + 0.6)))

            if i % strideStep == 0 {
                out.t.append(tt)
                out.eu.append(feelingVal)
                out.feelingVAS.append(feelingVAS)
                out.drive.append(energyVal)
                out.energyVAS.append(energyVAS)
                out.autonomic.append(autWake)
                out.deltaHR.append(deltaHR)
                out.deltaSBP.append(deltaSBP)
                out.content.append(P.feelingMax * sertWarmth)
                out.liking.append(P.feelingMax * opioidLiking)
                out.depSlow.append(depSlow)
                out.anx.append(multiDayFatigue)
                out.D.append(1.0 + daElev)
                out.adaptedD.append(1.0 + cs)
                out.store.append(storeAvail)
                out.oBlock.append(oBlock)
                out.sedation.append(sedation)
                out.htSed.append(P.energyMax * sertCalm)
                out.dyn.append(dyn)
                out.dangerCV.append(4.0 * bpNorm)
                out.dangerResp.append(dangerResp)
                out.recH1.append(oH1)
                out.rec2C.append(o2C)
                out.reca2.append(oA2)
                out.cPlasmaNgMl.append(totalPlasmaNgMl)
            }
        }
        return out
    }

    // MARK: - 27-point deterministic uncertainty propagation (10th / 50th / 90th ribbons)

    /// Propagate human PK/PD inter-individual variability (or shrunk MAP posterior SDs) into smooth
    /// 10th / 50th / 90th percentile prediction bands via deterministic 27-point quadrature.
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
        // Run the 26 off-median quadrature points at the output sample cadence (1-minute grid when
        // dt = 0.5 min, sampleStride = 2) so timestamps match `median.t` exactly at half the cost.
        var sigmaTemplate = options
        if options.sampleStride >= 2 {
            sigmaTemplate.dt = options.dt * Double(options.sampleStride)
            sigmaTemplate.sampleStride = 1
        }
        for a in 0 ..< 3 {
            for b in 0 ..< 3 {
                for c in 0 ..< 3 {
                    let w = wts[a] * wts[b] * wts[c]
                    if a == 1, b == 1, c == 1 {
                        runs.append((median, w))
                    } else {
                        var opt = sigmaTemplate
                        opt.individual = EffectIndividualParams(
                            etaCL: base.etaCL + pts[a] * sd.cl,
                            etaLag: base.etaLag + pts[b] * sd.lag,
                            etaEC50: base.etaEC50 + pts[c] * sd.ec50,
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
                p10[i] = weightedQuantile(sorted: pairs, q: 0.10)
                p90[i] = weightedQuantile(sorted: pairs, q: 0.90)
            }
            return EffectBand(p10: p10, p50: p50, p90: p90)
        }

        return EffectBandedTimeline(
            median: median,
            feeling: band(for: \.eu),
            feelingVAS: band(for: \.feelingVAS),
            energy: band(for: \.drive),
            energyVAS: band(for: \.energyVAS),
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
