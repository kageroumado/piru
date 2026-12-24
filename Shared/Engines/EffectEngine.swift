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

/// Receptor half-occupancy constants in absolute unbound nanomolar (nM).
nonisolated struct ReceptorAffinities: Equatable, Hashable, Sendable {
    /// H1 histamine antagonist (sedation).
    var h1: Double?
    /// α2-adrenergic antagonist (disinhibits NE release; attenuates H1 sedation on mirtazapine).
    var a2: Double?
    /// α2A-adrenergic agonist (clonidine, guanfacine — central sympatholysis + sedation).
    var a2Ag: Double?
    /// β1-adrenergic blocker (propranolol — blunts catecholamine tachycardia).
    var beta1: Double?
    /// 5-HT2C antagonist.
    var c2C: Double?
    /// 5-HT2A antagonist (anxiolysis).
    var c2A: Double?
    /// D2 receptor blocker (quetiapine — postsynaptic DA attenuation).
    var d2: Double?
    /// A1 adenosine antagonist (caffeine — presynaptic NE/autonomic facilitation).
    var a1Aden: Double?
    /// A2A adenosine antagonist (caffeine — cortical wakefulness + Process-S attenuation).
    var a2aAden: Double?
    /// α4β2 nAChR agonist (nicotine — sympathetic + VTA DA spike).
    var nachr: Double?
    /// CB1 partial agonist (THC — mild mood/sedation + vagolytic HR elevation).
    var cb1: Double?
    /// MT1/MT2 melatonin receptor agonist (Sleep Horizon onset nudge).
    var melatonin: Double?

    init(
        h1: Double? = nil,
        a2: Double? = nil,
        a2Ag: Double? = nil,
        beta1: Double? = nil,
        c2C: Double? = nil,
        c2A: Double? = nil,
        d2: Double? = nil,
        a1Aden: Double? = nil,
        a2aAden: Double? = nil,
        nachr: Double? = nil,
        cb1: Double? = nil,
        melatonin: Double? = nil,
    ) {
        self.h1 = h1
        self.a2 = a2
        self.a2Ag = a2Ag
        self.beta1 = beta1
        self.c2C = c2C
        self.c2A = c2A
        self.d2 = d2
        self.a1Aden = a1Aden
        self.a2aAden = a2aAden
        self.nachr = nachr
        self.cb1 = cb1
        self.melatonin = melatonin
    }

    var isEmpty: Bool {
        h1 == nil && a2 == nil && a2Ag == nil && beta1 == nil && c2C == nil && c2A == nil
            && d2 == nil && a1Aden == nil && a2aAden == nil && nachr == nil && cb1 == nil && melatonin == nil
    }
}

/// One CYP enzyme substrate, inhibitor, or inducer role driving live multi-agent PK-DDI scaling.
nonisolated struct EffectCYPRole: Equatable, Hashable, Sendable, Codable {
    enum Role: String, Hashable, Sendable, Codable {
        case substrate
        case inhibitor
        case inducer
    }

    enum Tier: String, Hashable, Sendable, Codable {
        case weak
        case moderate
        case strong

        var inhibitionMax: Double {
            switch self {
            case .weak: 0.25
            case .moderate: 0.55
            case .strong: 0.85
            }
        }

        var inductionMax: Double {
            switch self {
            case .weak: 0.25
            case .moderate: 0.70
            case .strong: 1.50
            }
        }
    }

    var pathway: String
    var role: Role
    var tier: Tier
    var fm: Double
    var isProdrugActivation: Bool

    init(
        pathway: String,
        role: Role,
        tier: Tier = .moderate,
        fm: Double = 0,
        isProdrugActivation: Bool = false,
    ) {
        self.pathway = pathway
        self.role = role
        self.tier = tier
        self.fm = fm
        self.isProdrugActivation = isProdrugActivation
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

    // Optional saturable Michaelis-Menten elimination (Alcohol)
    var kmMgPerL: Double?
    var vmaxMgPerHour: Double?

    // Prodrug conversion (e.g. Lisdexamfetamine -> d-amphetamine)
    var isProdrug: Bool
    var prodrugLagHours: Double
    var kConvPerHour: Double

    // Transporter & operational PD
    var c50DaNm: Double // unbound concentration (nM) at half-maximal primary transporter engagement
    var c50SertNm: Double? // unbound concentration (nM) for SERT reuptake blockade (SSRIs, cocaine, trazodone, tramadol)
    var wDAT: Double
    var wNET: Double
    var wSERT: Double
    var deplete: Double // vesicular DA store-depletion susceptibility (VMAT2 substrate)
    var depleteSert: Double // acute 5-HT vesicular depletion susceptibility (MDMA, cathinones)
    var releaser: Bool // substrate releaser (true) vs reuptake blocker (false)
    var koff: Double? // transporter dissociation rate (1/h); nil defaults to 8.0

    // Non-transporter mechanisms (0 / nil = inert)
    var wakeDrive: Double // non-DA/NE eugeroic wakefulness drive (modafinil)
    var c50WakeNm: Double
    var mu: Double
    var muEff: Double
    var c50MuNm: Double
    var gaba: Double
    var c50GabaNm: Double
    var alcoholDA: Double // ethanol VTA DA disinhibition scalar
    var cae: Double
    var resp: Double
    var rec: ReceptorAffinities?

    // Live CYP PK-DDI roles & occupancy C50 (unbound nM)
    var cypRoles: [EffectCYPRole]
    var c50CypNm: Double?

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
        kmMgPerL: Double? = nil,
        vmaxMgPerHour: Double? = nil,
        isProdrug: Bool = false,
        prodrugLagHours: Double = 0.95,
        kConvPerHour: Double = 0.82,
        c50DaNm: Double? = nil,
        c50SertNm: Double? = nil,
        wDAT: Double = 0,
        wNET: Double = 0,
        wSERT: Double = 0,
        deplete: Double = 0,
        depleteSert: Double = 0,
        releaser: Bool = false,
        koff: Double? = nil,
        wakeDrive: Double = 0,
        c50WakeNm: Double? = nil,
        mu: Double = 0,
        muEff: Double = 1,
        c50MuNm: Double? = nil,
        gaba: Double = 0,
        c50GabaNm: Double? = nil,
        alcoholDA: Double = 0,
        cae: Double = 0,
        resp: Double = 0,
        rec: ReceptorAffinities? = nil,
        cypRoles: [EffectCYPRole] = [],
        c50CypNm: Double? = nil,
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
        self.kmMgPerL = kmMgPerL
        self.vmaxMgPerHour = vmaxMgPerHour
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
        self.c50SertNm = c50SertNm
        self.wDAT = wDAT
        self.wNET = wNET
        self.wSERT = wSERT
        self.deplete = deplete
        self.depleteSert = depleteSert
        self.releaser = releaser
        self.koff = koff
        self.wakeDrive = wakeDrive
        self.c50WakeNm = c50WakeNm ?? estUnboundAtRef
        self.mu = mu
        self.muEff = muEff
        self.c50MuNm = c50MuNm ?? estUnboundAtRef
        self.gaba = gaba
        self.c50GabaNm = c50GabaNm ?? estUnboundAtRef
        self.alcoholDA = alcoholDA
        self.cae = cae
        self.resp = resp
        self.rec = rec
        self.cypRoles = cypRoles
        self.c50CypNm = c50CypNm
        self.iiv = iiv
    }
}

// MARK: - Identifiable v3 structural PD parameters

/// Effect Engine v3 3-channel homeostatic PopPK-PD parameters.
/// Matches `piru-effect-model/v3/engine.js` `CORE_PARAMS` (Option B locked: `slowGateThreshold = 0.13`)
/// and `DISPLAY_SCALES` 1:1.
nonisolated struct EffectParams: Equatable, Sendable {
    // Blocker DAT transduction (Volkow 1998 PET + Stoops 2004 + Dolder 2018)
    var alphaBlock = 0.72
    var eBlock = 0.28
    var wBlockTonic = 0.80
    var blockOccGateEdge = 0.48
    var blockOccGateWidth = 0.22

    // Channel 1: Feeling (clockwise acute tolerance + rapid-rise shock + opponent-process comedown)
    var kappaS = 0.88
    var tauSbuild = 4.50
    var tauSrelax = 4.4
    var kappaFast = 0.86
    var tauFastBuild = 0.65
    var tauFastRelax = 2.6
    var kShockBuild = 0.90
    var tauShockRelax = 7.5
    var betaRate = 0.45
    var kRate = 1.00
    var rateRiseTau = 0.08
    var rateDecayTau = 0.14
    var kRew = 0.76

    // Opponent-process DA comedown with affective equilibration inertia
    var wDaCrash = 0.33
    var kDaCrash = 0.110
    var tauCrashRise = 0.85
    var tauCrashFall = 1.40
    var gammaFall = 2.10
    var kFall = 0.12
    var gammaWired = 1.50
    var wWiredExhaust = 0.88
    var wShockCrash = 0.88

    // Channel 2: Energy / Focus + cortical rebound fatigue
    var wNEAct = 0.35
    var kappaE = 0.58
    var tauEbuild = 2.60
    var tauErelax = 14.0
    var kAct = 0.45
    var wCorticalFatigue = 0.48
    var kCorticalFatigue = 0.30

    // Channel 3: Autonomic / Wakefulness (saturating baroreflex with strict vagal floor)
    var tauAut = 0.55
    var tauAutRelax = 2.20
    var kAut = 5.06
    var baroMaxAtten = 0.62
    var baroSbpThresh = 24.0
    var baroSbpHalf = 1.5

    // Vesicular DA reserve (Boileau 2010 / 2016) — Option B locked
    var drainRate = 0.022
    var fastRefillRate = 0.20
    var synthSuppr = 0.45
    var slowGateThreshold = 0.13
    var slowGateWidth = 0.08
    var slowBuildRate = 0.018
    var slowRelaxTauHours = 240.0

    // 5-HT releaser warmth, acute 5-HT depletion & post-roll dip (Holze 2020, Papaseit 2016)
    var wSertWarmth = 1.00
    var tauSertBuildHours = 2.20
    var tauSertRelaxHours = 5.0
    var kSertWarmth = 0.34
    var sertDrainRate = 0.13
    var sertRefillRate = 0.055
    var wSertCrash = 0.24
    var kSertCrash = 0.28
    var sigmaSertCalm = 0.08
    var wSertCortex = 0.55

    // Opioid / Dynorphin / KOR
    var gMuDisinhib = 1.4
    var gMuLiking = 1.2
    var kDynOp = 0.14
    var kDynDA = 0.16
    var dynDaThreshold = 0.54
    var tauDynHours = 12.0
    var kKorDA = 0.40
    var gKorDysphoria = 0.72

    // Adjuncts
    var sedOp = 0.85
    var sedGaba = 1.15
    var sedH1 = 1.55
    var sedA2Ag = 0.85
    var sedCb1 = 0.30
    var anxioGaba = 0.65
    var anxio5HT2A = 0.40
    var anxioA2Ag = 0.70
    var anxioBeta1 = 0.45
    var gabaReliefMax = 0.08
    var wA2AEnergy = 0.65
    var wWakeEnergy = 0.95

    // Display unit scales
    var feelingMax = 1.5
    var feelingVASMax = 100.0
    var energyMax = 3.6
    var energyVASMax = 44.0
    var deltaHRMaxBpm = 42.0
    var deltaSBPMaxMmhg = 44.0
}

// MARK: - Session, tolerance, carryover & individual inputs

/// One dose event in real milligrams, with route, optional formulation release profile, and meal lag.
nonisolated struct EffectDose: Hashable, Sendable {
    var t: Double // hours relative to session origin
    var mg: Double
    var route: EffectRouteProfile
    var releaseInputs: [EffectReleaseInput]?
    var mealLagHours: Double
    var lagOverrideHours: Double?
    /// Flat-rate consumption span in hours; `0` for a bolus dose taken all at once.
    var durationHours: Double

    init(
        t: Double,
        mg: Double,
        route: EffectRouteProfile = .oral,
        releaseInputs: [EffectReleaseInput]? = nil,
        mealLagHours: Double = 0,
        lagOverrideHours: Double? = nil,
        durationHours: Double = 0,
    ) {
        self.t = t
        self.mg = mg
        self.route = route
        self.releaseInputs = releaseInputs
        self.mealLagHours = mealLagHours
        self.lagOverrideHours = lagOverrideHours
        self.durationHours = max(0, durationHours)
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

/// Cross-session vesicular reserve and dynorphin state carried between consecutive days.
nonisolated struct EffectCarryoverState: Equatable, Hashable, Sendable {
    var depFast: Double = 0.0
    var depSlow: Double = 0.0
    var depSert: Double = 0.0
    var dyn: Double = 0.0

    static let fresh = Self()

    func decayed(afterHours gapHours: Double, params P: EffectParams = .init()) -> Self {
        let g = max(0, gapHours)
        return Self(
            depFast: depFast * exp(-P.fastRefillRate * g),
            depSlow: depSlow * exp(-g / P.slowRelaxTauHours),
            depSert: depSert * exp(-P.sertRefillRate * g),
            dyn: dyn * exp(-g / P.tauDynHours),
        )
    }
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

/// Optional simulation overrides (tolerance, personal MAP parameters, initial multi-day carryover state).
nonisolated struct EffectSimulationOptions: Hashable, Sendable {
    var tMax: Double = 24.0
    var dt: Double = 0.5 / 60.0
    var sampleStride: Int = 2
    var tolerance: EffectToleranceInput = .naive
    var individual: EffectIndividualParams = .population
    var initialDepFast: Double = 0.0
    var initialDepSlow: Double = 0.0
    var initialDepSert: Double = 0.0
    var initialDyn: Double = 0.0
    var keOverridePerHour: Double?
    var vdOverrideL: Double?

    init(
        tMax: Double = 24.0,
        dt: Double = 0.5 / 60.0,
        sampleStride: Int = 2,
        tolerance: EffectToleranceInput = .naive,
        individual: EffectIndividualParams = .population,
        initialDepFast: Double = 0.0,
        initialDepSlow: Double = 0.0,
        initialDepSert: Double = 0.0,
        initialDyn: Double = 0.0,
        carryover: EffectCarryoverState? = nil,
        keOverridePerHour: Double? = nil,
        vdOverrideL: Double? = nil,
    ) {
        self.tMax = tMax
        self.dt = dt
        self.sampleStride = sampleStride
        self.tolerance = tolerance
        self.individual = individual
        self.initialDepFast = carryover?.depFast ?? initialDepFast
        self.initialDepSlow = carryover?.depSlow ?? initialDepSlow
        self.initialDepSert = carryover?.depSert ?? initialDepSert
        self.initialDyn = carryover?.dyn ?? initialDyn
        self.keOverridePerHour = keOverridePerHour
        self.vdOverrideL = vdOverrideL
    }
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
    /// Feeling (hedonic / liking in model units; signed to reflect opponent-process comedowns).
    var eu: [Double] = []
    /// Feeling projected onto 0..100 mm VAS.
    var feelingVAS: [Double] = []
    /// Sustained Focus / Energy (model units; negative on sedation, rebound fatigue, or multi-day deficit).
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
    /// Fast hours-scale vesicular DA reserve deficit.
    var depFast: [Double] = []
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
    /// Acute vesicular serotonin store available (1 = full).
    var storeSert: [Double] = []
    /// Competitive blocker DAT occupancy (0..1, Volkow PET-anchored).
    var oBlock: [Double] = []
    /// Competitive blocker SERT occupancy (0..0.96, Meyer DASB PET-anchored).
    var oSertBlock: [Double] = []
    /// Adenosine A2A receptor occupancy (Caffeine; attenuates Process S in Sleep Horizon).
    var oA2A: [Double] = []
    /// Melatonin MT1/MT2 receptor occupancy (Sleep Horizon chronobiotic shift).
    var oMelatonin: [Double] = []
    /// Sedation drive (opioid + GABA-A + H1 + α2A agonist + CB1).
    var sedation: [Double] = []
    /// Serotonin somatic calming applied to Energy (capped at baseline).
    var htSed: [Double] = []
    /// Opioid/high-dose-stimulant dynorphin state.
    var dyn: [Double] = []
    /// Cardiovascular autonomic strain (0..4 scale).
    var dangerCV: [Double] = []
    /// Opioid/sedative respiratory strain (0..3 scale).
    var dangerResp: [Double] = []
    /// Multi-receptor antagonist occupancies (mirtazapine, trazodone, quetiapine, hydroxyzine).
    var recH1: [Double] = []
    var rec2C: [Double] = []
    var reca2: [Double] = []
    /// Summed total plasma concentration across agents (ng/mL) for diagnostic parity tests.
    var cPlasmaNgMl: [Double] = []
    /// End-of-session reserve and dynorphin state for multi-day chaining.
    var endCarryover: EffectCarryoverState = .fresh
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

    private static func buildAgentPKState(
        spec: SubstanceModelParams,
        doses: [EffectDose],
        totalSteps: Int,
        preWindowHours: Double,
        dt: Double,
        individual: EffectIndividualParams,
        keOverridePerHour: Double?,
        vdOverrideL: Double?,
    ) -> AgentPKState {
        let keUnscaled = max(1e-4, keOverridePerHour ?? spec.ke)
        let keBase = max(1e-4, keUnscaled * exp(individual.etaCL))
        let vdF = max(1.0, vdOverrideL ?? spec.vdF_L)
        let vmaxBase = spec.vmaxMgPerHour.map { $0 * exp(individual.etaCL) }
        let lagFactor = exp(individual.etaLag)
        let kaFactor = exp(-0.5 * individual.etaLag)

        struct RouteGroupKey: Hashable {
            let k12Bits: UInt64
            let k21Bits: UInt64
        }
        var groupOrder: [RouteGroupKey] = []
        var groupMap: [RouteGroupKey: RoutePKGroup] = [:]

        for d in doses where d.mg > 0 {
            let k12 = d.route.k12
            let k21 = k12 * d.route.k21Frac
            let distRatio = (k12 > 0 && k21 > 0) ? (1.0 + k12 / k21) : 1.0
            let key = RouteGroupKey(k12Bits: k12.bitPattern, k21Bits: k21.bitPattern)
            if groupMap[key] == nil {
                groupOrder.append(key)
                groupMap[key] = RoutePKGroup(
                    k12: k12,
                    k21: k21,
                    distRatio: distRatio,
                    input: [Double](repeating: 0, count: totalSteps + 1),
                )
            }

            let totalBaseMg = d.mg * spec.freebaseFraction * d.route.fMul
            let mealLag = d.mealLagHours * spec.mealLagScale
            let shiftedT = d.t + preWindowHours
            let intakeSteps = d.durationHours > 0 ? max(1, Int((d.durationHours / dt).rounded())) : 1

            // Case 1: Prodrug (Lisdexamfetamine -> d-amphetamine)
            if spec.isProdrug, d.route.isOralFamily {
                let tLag = ((d.lagOverrideHours ?? spec.prodrugLagHours) + mealLag) * lagFactor
                let kConv = max(0.05, spec.kConvPerHour * kaFactor)
                let startIdx = max(0, Int(((shiftedT + tLag) / dt).rounded()))
                if startIdx <= totalSteps {
                    var pro = 0.0
                    let sliceMg = totalBaseMg / Double(intakeSteps)
                    let decay = exp(-kConv * dt)
                    var inp = groupMap[key]!.input
                    for i in startIdx ... totalSteps {
                        if i < startIdx + intakeSteps { pro += sliceMg }
                        let pNext = pro * decay
                        inp[i] += (pro - pNext) / dt
                        pro = pNext
                    }
                    groupMap[key]!.input = inp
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
            var inp = groupMap[key]!.input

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
                        // Discrete boxcar convolution across `intakeSteps` via difference array.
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
                        }
                    }

                case let .firstOrderHalfLife(halfLifeHours):
                    let kaComp = (log(2.0) / max(halfLifeHours, dt)) * kaFactor
                    var gut = 0.0
                    let sliceMg = compMg / Double(intakeSteps)
                    let i0 = max(0, Int((tStart / dt).rounded()))
                    let decay = exp(-kaComp * dt)
                    if i0 <= totalSteps {
                        for i in i0 ... totalSteps {
                            if i < i0 + intakeSteps { gut += sliceMg }
                            let nxt = gut * decay
                            inp[i] += (gut - nxt) / dt
                            gut = nxt
                        }
                    }
                }
            }
            groupMap[key]!.input = inp
        }

        let groups = groupOrder.compactMap { groupMap[$0] }
        return AgentPKState(keBase: keBase, vdF: vdF, vmaxBase: vmaxBase, groups: groups)
    }

    /// Advance one agent's PK state by one RK2 midpoint step with optional Michaelis-Menten
    /// elimination and live CYP clearance scaling `clMult`. Returns `(cpNgMl, cuNm)` at start of `step`.
    @inline(__always)
    private static func stepAgentPK(
        _ state: inout AgentPKState,
        spec: SubstanceModelParams,
        step: Int,
        totalSteps: Int,
        dt: Double,
        clMult: Double,
    ) -> (cpNgMl: Double, cuNm: Double) {
        let keBase = state.keBase
        let vdF = state.vdF
        let vmaxBase = state.vmaxBase
        let km = spec.kmMgPerL
        let ngPerMgSS = 1000.0 / vdF
        var cpNgMl = 0.0

        for idx in state.groups.indices {
            let k12 = state.groups[idx].k12
            let k21 = state.groups[idx].k21
            let distRatio = state.groups[idx].distRatio
            let ac = state.groups[idx].ac
            let ap = state.groups[idx].ap
            cpNgMl += ac * ngPerMgSS * distRatio

            let u = state.groups[idx].input[step]
            let uNext = step < totalSteps ? state.groups[idx].input[step + 1] : 0.0
            let uMid = 0.5 * (u + uNext)

            let elim1: Double
            if let km, let vmaxBase {
                let cMgL = (ac * distRatio) / vdF
                elim1 = vmaxBase * (cMgL / (km + cMgL)) * clMult
            } else {
                elim1 = (keBase * distRatio * clMult) * ac
            }
            let dac1 = u - elim1 - k12 * ac + k21 * ap
            let dap1 = k12 * ac - k21 * ap
            let acMid = max(0.0, ac + 0.5 * dt * dac1)
            let apMid = max(0.0, ap + 0.5 * dt * dap1)

            let elim2: Double
            if let km, let vmaxBase {
                let cMgL = (acMid * distRatio) / vdF
                elim2 = vmaxBase * (cMgL / (km + cMgL)) * clMult
            } else {
                elim2 = (keBase * distRatio * clMult) * acMid
            }
            let dac2 = uMid - elim2 - k12 * acMid + k21 * apMid
            let dap2 = k12 * acMid - k21 * apMid
            state.groups[idx].ac = max(0.0, ac + dt * dac2)
            state.groups[idx].ap = max(0.0, ap + dt * dap2)
        }

        let cuNm = spec.fu * (cpNgMl / max(spec.mw, 1.0)) * 1000.0
        return (cpNgMl, cuNm)
    }

    /// Compute standalone mass-conserving plasma (ng/mL) and unbound (nM) trajectories for one agent.
    /// Supports pre-window doses (`d.t < 0`), 2-compartment redistribution, prodrugs, XR schedules, and
    /// saturable Michaelis-Menten elimination.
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

        var state = buildAgentPKState(
            spec: spec,
            doses: doses,
            totalSteps: totalSteps,
            preWindowHours: preWindowHours,
            dt: dt,
            individual: options.individual,
            keOverridePerHour: options.keOverridePerHour,
            vdOverrideL: options.vdOverrideL,
        )

        var cPlasma = [Double](repeating: 0, count: n + 1)
        var cUnbound = [Double](repeating: 0, count: n + 1)
        for step in 0 ... totalSteps {
            let res = stepAgentPK(&state, spec: spec, step: step, totalSteps: totalSteps, dt: dt, clMult: 1.0)
            if step >= preSteps {
                let idx = step - preSteps
                cPlasma[idx] = res.cpNgMl
                cUnbound[idx] = res.cuNm
            }
        }
        return PKTrajectory(cPlasmaNgMl: cPlasma, cUnboundNm: cUnbound)
    }

    // MARK: - Single session simulation (v3)

    /// Simulate one multi-substance session on the Effect Engine v3 3-channel homeostatic PopPK-PD controller.
    static func simulate(
        _ P: EffectParams = EffectParams(),
        agents: [EffectAgent],
        options: EffectSimulationOptions = .init(),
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
            let pk = buildAgentPKState(
                spec: agent.params,
                doses: agent.doses,
                totalSteps: totalSteps,
                preWindowHours: preWindowHours,
                dt: dt,
                individual: options.individual,
                keOverridePerHour: idx == 0 ? options.keOverridePerHour : nil,
                vdOverrideL: idx == 0 ? options.vdOverrideL : nil,
            )
            simAgents.append(SimAgent(spec: agent.params, pk: pk))
        }

        let sDAT = max(0.5, options.tolerance.sDAT)
        let sNET = max(0.5, options.tolerance.sNET)
        let sSERT = max(0.5, options.tolerance.sSERT)
        let sAut = max(0.5, options.tolerance.sAutonomic)
        let ec50Scale = exp(options.individual.etaEC50)
        let hasCYPRoles = simAgents.contains { !$0.spec.cypRoles.isEmpty }

        var depFast = options.initialDepFast
        var depSlow = options.initialDepSlow
        var depSert = options.initialDepSert
        var dyn = options.initialDyn
        var cs = 0.0
        var cFast = 0.0
        var cShock = 0.0
        var daCrashSmooth = 0.0
        var ce = 0.0
        var cSert = 0.0
        var cAden = 0.0
        var autWake = 0.0
        var cbp = 0.0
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
        out.autonomic.reserveCapacity(outCap)
        out.deltaHR.reserveCapacity(outCap)
        out.deltaSBP.reserveCapacity(outCap)
        out.content.reserveCapacity(outCap)
        out.liking.reserveCapacity(outCap)
        out.depFast.reserveCapacity(outCap)
        out.depSlow.reserveCapacity(outCap)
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
            var sumWake = 0.0, sumMu = 0.0, maxMuEff = 0.0
            var sumGaba = 0.0, sumAlcDA = 0.0, sumResp = 0.0
            var oH1 = 0.0, oA2Antag = 0.0, oA2Ag = 0.0, oBeta1 = 0.0
            var o2C = 0.0, o2A = 0.0, oD2Blk = 0.0
            var oA1 = 0.0, oA2A = 0.0, oNachr = 0.0, oCb1 = 0.0, oMel = 0.0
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

                let res = stepAgentPK(&simAgents[k].pk, spec: sp, step: step, totalSteps: totalSteps, dt: dt, clMult: clMult)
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
                        let oNext = simAgents[k].oBlock + koff * (xDA * oFree - simAgents[k].oBlock) * dt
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
                        let oNext = simAgents[k].oSertBlock + koff * (xS * oSertFree - simAgents[k].oSertBlock) * dt
                        simAgents[k].oSertBlock = max(0.0, min(0.96, oNext))
                    }
                }

                guard inWindow else { continue }

                if sp.wakeDrive > 0, sp.c50WakeNm < 1e8 {
                    sumWake += sp.wakeDrive * (cu / (cu + sp.c50WakeNm * ec50Scale))
                }
                if sp.mu > 0, sp.c50MuNm < 1e8 {
                    sumMu += (sp.mu * prodrugActMult * cu) / (sp.c50MuNm * ec50Scale)
                    if sp.muEff > maxMuEff { maxMuEff = sp.muEff }
                }
                if sp.gaba > 0, sp.c50GabaNm < 1e8 {
                    sumGaba += (sp.gaba * cu) / (sp.c50GabaNm * ec50Scale)
                }
                if sp.alcoholDA > 0, sp.c50GabaNm < 1e8 {
                    sumAlcDA += sp.alcoholDA * (cu / (cu + sp.c50GabaNm * ec50Scale))
                }
                if sp.resp > 0 {
                    let denom = sp.mu > 0 ? sp.c50MuNm : sp.c50GabaNm
                    if denom > 0, denom < 1e8 {
                        sumResp += (sp.resp * prodrugActMult * cu) / (denom * ec50Scale)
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
                    if let v = r.a1Aden, v > 0 { oA1 += cu / (cu + v) }
                    if let v = r.a2aAden, v > 0 { oA2A += cu / (cu + v) }
                    if let v = r.nachr, v > 0 { oNachr += cu / (cu + v) }
                    if let v = r.cb1, v > 0 { oCb1 += cu / (cu + v) }
                    if let v = r.melatonin, v > 0 { oMel += cu / (cu + v) }
                }
            }

            guard inWindow else { continue }
            let tt = Double(outIdx) * dt

            oH1 = min(1.0, oH1); oA2Antag = min(1.0, oA2Antag); oA2Ag = min(1.0, oA2Ag)
            oBeta1 = min(1.0, oBeta1); o2C = min(1.0, o2C); o2A = min(1.0, o2A)
            oD2Blk = min(1.0, oD2Blk); oA1 = min(1.0, oA1); oA2A = min(1.0, oA2A)
            oNachr = min(1.0, oNachr); oCb1 = min(1.0, oCb1); oMel = min(1.0, oMel)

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

            // 3. Extracellular DA elevation + dynorphin/KOR + D2 blockade
            let dBlock = P.eBlock * (oBlock / (1.0 - P.alphaBlock * oBlock))
            let dRel = (xRelDAT / (xRelDAT + 1.0)) * storeAvail * effGate
            let oMu = maxMuEff * (sumMu / (sumMu + 1.0))
            let oGaba = sumGaba / (sumGaba + 1.0)
            let disinhib = P.gMuDisinhib * oMu + 0.14 * sumAlcDA + 0.16 * oNachr
            let daStim = dBlock + dRel
            let daRaw = daStim + disinhib * storeAvail

            let dynDrive = P.kDynOp * oMu + P.kDynDA * relu(daStim - P.dynDaThreshold, 0.03)
            dyn = max(0.0, dyn + (dynDrive - dyn / P.tauDynHours) * dt)

            let daPostScale = (1.0 + 0.14 * oA2A) / ((1.0 + P.kKorDA * dyn) * (1.0 + 2.4 * oD2Blk))
            let daElev = daRaw * daPostScale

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
            let neAut = (xNETAut + 0.45 * oA2Antag + 0.35 * oA1 + 0.55 * oNachr) * neAlphaScale

            // Competitive Schild shift + carrier gate at SERT (SSRIs blunt MDMA 70–85%)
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
            let sedation = P.sedOp * oMu + P.sedGaba * oGaba + h1NetSed + P.sedA2Ag * oA2Ag + P.sedCb1 * oCb1
            let anxiolysis = 1.0 / (1.0 + P.anxioGaba * oGaba + P.anxio5HT2A * o2A + P.anxioA2Ag * oA2Ag + P.anxioBeta1 * oBeta1)
            let gabaRelief = P.gabaReliefMax * oGaba
            let dangerResp = 3.0 * (sumResp / (sumResp + 0.8))

            // Asymmetric DA rise/fall rate trackers
            let rawRate = outIdx == 0 ? 0.0 : (daElev - daPrev) / dt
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

            // --- Channel 3: Autonomic Arousal (Saturating Baroreflex) ---
            let rawSympRate = outIdx == 0 ? 0.0 : (daStim - sympPrev) / dt
            sympPrev = daStim
            posSympRateSmooth += ((rawSympRate - posSympRateSmooth) / 0.12) * dt
            let posSympRate = relu(posSympRateSmooth, 0.05)

            let sympStim = max(0.0, (neAut + 0.60 * daStim + 3.1 * sertRel + 0.85 * sumWake) * anxiolysis)
            let sympPow = pow(sympStim, 1.45)
            let autTarget = sympPow / (sympPow + kAutPow)
            let tauA = autTarget > autWake ? P.tauAut : P.tauAutRelax
            autWake += ((autTarget - autWake) / tauA) * dt

            let bpTarget = neAut * anxiolysis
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

            // --- Channel 1: Feeling (Liking + Two-Speed Opponent-Process + Onset Shock + Multi-Day Reserve) ---
            let targetS = P.kappaS * daElev
            let tauS = targetS > cs ? P.tauSbuild : P.tauSrelax
            cs += ((targetS - cs) / tauS) * dt

            let targetFast = P.kappaFast * daElev
            let tauF = targetFast > cFast ? P.tauFastBuild : P.tauFastRelax
            cFast += ((targetFast - cFast) / tauF) * dt

            let shockIn = P.kShockBuild * posRate * (posRate / (posRate + 0.65)) * daStim
            cShock = max(0.0, cShock + (shockIn - cShock / P.tauShockRelax) * dt)

            let daGap = relu(daElev - cs, 0.015)
            let rateBoost = P.betaRate * (posRate / (posRate + P.kRate))
            let effluxFrac = daRaw > 1e-6 ? ((dRel + disinhib * storeAvail) / daRaw) : 0.0
            let blockerFrac = daRaw > 1e-6 ? (dBlock / daRaw) : 0.0
            let blockerTonic = P.wBlockTonic * blockerFrac * smoothstep(oBlock, edge0: P.blockOccGateEdge, width: P.blockOccGateWidth)
            let rawRew = daGap * (effluxFrac + blockerTonic + rateBoost)
            let rewardNorm = rawRew / (rawRew + P.kRew)

            let d2AntiCrashScale = 1.0 / (1.0 + 3.0 * oD2Blk)
            let tonicDeficit = relu(cs - daElev, 0.01) * 0.62
            let phasicDeficit = relu(cFast - daElev, 0.01) * smoothstep(negRate, edge0: 0.015, width: 0.08) * d2AntiCrashScale
            let daDeficit = tonicDeficit + 1.15 * phasicDeficit
            let fallFactor = 1.0 + P.gammaFall * (negRate / (negRate + P.kFall))
            let wiredFactor = P.gammaWired * autWake * anxiolysis
            let postPeakGate = smoothstep(0.055 - rewardNorm, edge0: 0.0, width: 0.055) * smoothstep(cs, edge0: 0.06, width: 0.12)
            let slopeStress = 0.40 + 1.15 * (negRate / (negRate + 0.045))
            let wiredExhaust = P.wWiredExhaust * cs * autWake * anxiolysis * postPeakGate * slopeStress
            let shockExhaust = P.wShockCrash * cShock * postPeakGate * (0.45 + 0.55 * anxiolysis)
            let depletionSens = 1.0 + 1.6 * depSlow
            let crashDrive = (daDeficit * (fallFactor + wiredFactor) + wiredExhaust + shockExhaust) * depletionSens
            let cdPow = pow(max(0.0, crashDrive), 1.45)
            let daCrashTarget = P.wDaCrash * (cdPow / (cdPow + kDaCrashPow))
            let tauCr = daCrashTarget > daCrashSmooth ? P.tauCrashRise : P.tauCrashFall
            daCrashSmooth += ((daCrashTarget - daCrashSmooth) / tauCr) * dt
            let daCrash = daCrashSmooth

            let acuteMask = 1.0 - 0.65 * smoothstep(rewardNorm, edge0: 0.12, width: 0.30)
            let multiDayAnhedonia = 0.28 * (depSlow / (depSlow + 0.22)) * acuteMask

            let cb1Mood = (0.14 * oCb1) * (1.0 - 0.9 * autWake * anxiolysis)
            let feelingNormSigned = rewardNorm + sertWarmth + opioidLiking + gabaRelief + cb1Mood - daCrash - sertCrash - multiDayAnhedonia
            let feelingVal = P.feelingMax * feelingNormSigned
            let feelingVAS = max(0.0, min(100.0, P.feelingVASMax * max(0.0, feelingNormSigned)))

            // --- Channel 2: Energy / Focus + Cortical Rebound Fatigue ---
            let daAct = daStim * daPostScale
            let cortex = daAct + P.wNEAct * neDrive + P.wSertCortex * sertRel + P.wWakeEnergy * min(1.0, sumWake) + P.wA2AEnergy * adenNet
            let targetE = P.kappaE * cortex
            let tauE = targetE > ce ? P.tauEbuild : P.tauErelax
            ce += ((targetE - ce) / tauE) * dt

            let netCortex = relu(cortex - ce, 0.015)
            let netPow = pow(netCortex, 1.65)
            let actNorm = netPow / (netPow + kActPow)
            let sertCalm = min(P.sigmaSertCalm * sertRel, actNorm)

            let cortexDeficit = relu(ce - cortex, 0.015)
            let reboundFatigue = P.wCorticalFatigue * (cortexDeficit / (cortexDeficit + P.kCorticalFatigue))
            let adenSlump = 0.25 * adenDeficit
            let multiDayFatigue = 1.6 * depSlow
            let energyVal = P.energyMax * (actNorm - sertCalm) - reboundFatigue - adenSlump - multiDayFatigue - sedation
            let energyVAS = max(0.0, min(100.0, P.energyVASMax * max(0.0, energyVal / P.energyMax)))

            if outIdx % strideStep == 0 {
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
                out.depFast.append(depFast)
                out.depSlow.append(depSlow)
                out.anx.append(multiDayFatigue)
                out.D.append(1.0 + daElev)
                out.adaptedD.append(1.0 + cs)
                out.store.append(storeAvail)
                out.storeSert.append(sertStoreAvail)
                out.oBlock.append(oBlock)
                out.oSertBlock.append(oSertBlock)
                out.oA2A.append(oA2A)
                out.oMelatonin.append(oMel)
                out.sedation.append(sedation)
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
        )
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
