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
    let isOralFamily: Bool

    init(
        kaMul: Double,
        k12: Double,
        k21Frac: Double,
        lagMul: Double,
        nTransit: Int,
        fMul: Double,
        isOralFamily: Bool = false,
    ) {
        self.kaMul = kaMul
        self.k12 = k12
        self.k21Frac = k21Frac
        self.lagMul = lagMul
        self.nTransit = nTransit
        self.fMul = fMul
        self.isOralFamily = isOralFamily
    }

    static let oral = Self(kaMul: 1.0, k12: 0.0, k21Frac: 0.22, lagMul: 1.0, nTransit: 2, fMul: 1.0, isOralFamily: true)
    static let oralSolution = Self(kaMul: 0.95, k12: 0.0, k21Frac: 0.22, lagMul: 0.15, nTransit: 1, fMul: 1.0, isOralFamily: true)
    static let oralCapsuleDouble = Self(kaMul: 1.0, k12: 0.0, k21Frac: 0.22, lagMul: 2.2, nTransit: 2, fMul: 1.0, isOralFamily: true)
    static let sublingual = Self(kaMul: 2.2, k12: 0.6, k21Frac: 0.40, lagMul: 0.20, nTransit: 1, fMul: 1.10, isOralFamily: false)
    static let buccal = Self(kaMul: 1.8, k12: 0.5, k21Frac: 0.40, lagMul: 0.25, nTransit: 1, fMul: 1.05, isOralFamily: false)
    static let insufflation = Self(kaMul: 4.0, k12: 1.2, k21Frac: 0.45, lagMul: 0.08, nTransit: 1, fMul: 1.15, isOralFamily: false)
    static let inhalation = Self(kaMul: 12.0, k12: 3.0, k21Frac: 0.45, lagMul: 0.02, nTransit: 1, fMul: 1.20, isOralFamily: false)
    static let intravenous = Self(kaMul: 25.0, k12: 3.5, k21Frac: 0.45, lagMul: 0.0, nTransit: 1, fMul: 1.30, isOralFamily: false)
    static let intramuscular = Self(kaMul: 4.0, k12: 1.0, k21Frac: 0.40, lagMul: 0.15, nTransit: 1, fMul: 1.20, isOralFamily: false)
    static let subcutaneous = Self(kaMul: 3.0, k12: 0.6, k21Frac: 0.40, lagMul: 0.25, nTransit: 1, fMul: 1.15, isOralFamily: false)
    static let transdermal = Self(kaMul: 0.4, k12: 0.0, k21Frac: 0.22, lagMul: 1.50, nTransit: 2, fMul: 1.0, isOralFamily: false)
    static let topical = Self(kaMul: 0.0, k12: 0.0, k21Frac: 0.22, lagMul: 1.0, nTransit: 1, fMul: 0.0, isOralFamily: false)
    static let rectal = Self(kaMul: 3.0, k12: 0.8, k21Frac: 0.45, lagMul: 0.15, nTransit: 1, fMul: 1.15, isOralFamily: false)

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
        case .topical: .topical
        case .rectal: .rectal
        }
    }

    static func named(_ raw: String) -> Self {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "oral_solution": .oralSolution
        case "oral_capsule_double": .oralCapsuleDouble
        case "sublingual": .sublingual
        case "buccal": .buccal
        case "insufflation", "insufflated", "nasal": .insufflation
        case "inhalation", "inhaled", "smoked", "vaped": .inhalation
        case "intravenous", "iv": .intravenous
        case "intramuscular", "im": .intramuscular
        case "subcutaneous", "sc", "subq": .subcutaneous
        case "transdermal": .transdermal
        case "topical", "cutaneous": .topical
        case "rectal": .rectal
        default: .oral
        }
    }
}

// MARK: - Per-substance pharmacology parameters

/// Receptor half-occupancy constants in absolute unbound nanomolar (nM).
nonisolated struct ReceptorAffinities: Equatable, Hashable, Sendable {
    var h1: Double?
    var a2: Double?
    var a2Ag: Double?
    var beta1: Double?
    var c2C: Double?
    var c2A: Double?
    var d2: Double?
    var d2Partial: Double?
    var calmAnxio: Double?
    var a1Aden: Double?
    var a2aAden: Double?
    var nachr: Double?
    var cb1: Double?
    var melatonin: Double?
    var c2AAgonist: Double?
    var nmda: Double?

    init(
        h1: Double? = nil,
        a2: Double? = nil,
        a2Ag: Double? = nil,
        beta1: Double? = nil,
        c2C: Double? = nil,
        c2A: Double? = nil,
        d2: Double? = nil,
        d2Partial: Double? = nil,
        calmAnxio: Double? = nil,
        a1Aden: Double? = nil,
        a2aAden: Double? = nil,
        nachr: Double? = nil,
        cb1: Double? = nil,
        melatonin: Double? = nil,
        c2AAgonist: Double? = nil,
        nmda: Double? = nil,
    ) {
        self.h1 = h1
        self.a2 = a2
        self.a2Ag = a2Ag
        self.beta1 = beta1
        self.c2C = c2C
        self.c2A = c2A
        self.d2 = d2
        self.d2Partial = d2Partial
        self.calmAnxio = calmAnxio
        self.a1Aden = a1Aden
        self.a2aAden = a2aAden
        self.nachr = nachr
        self.cb1 = cb1
        self.melatonin = melatonin
        self.c2AAgonist = c2AAgonist
        self.nmda = nmda
    }

    var isEmpty: Bool {
        h1 == nil && a2 == nil && a2Ag == nil && beta1 == nil && c2C == nil && c2A == nil
            && d2 == nil && d2Partial == nil && calmAnxio == nil && a1Aden == nil
            && a2aAden == nil && nachr == nil && cb1 == nil && melatonin == nil
            && c2AAgonist == nil && nmda == nil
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

/// Pre-Bötzinger respiratory depression synergy bucket.
nonisolated enum EffectRespiratoryClass: String, Equatable, Hashable, Sendable {
    case standard
    case alcoholOrGabab
}

/// Mechanistic PK/PD specification of one substance. Pure data.
nonisolated struct SubstanceModelParams: Equatable, Hashable, Sendable {
    var mw: Double
    var freebaseFraction: Double
    var fu: Double
    var vdF_L: Double
    var ke: Double
    var ka: Double
    var tLagHours: Double
    var mealLagScale: Double
    var refDoseMg: Double

    var kmMgPerL: Double?
    var vmaxMgPerHour: Double?

    var isProdrug: Bool
    var prodrugLagHours: Double
    var kConvPerHour: Double

    var c50DaNm: Double
    var c50SertNm: Double?
    var wDAT: Double
    var wNET: Double
    var wSERT: Double
    var deplete: Double
    var depleteSert: Double
    var releaser: Bool
    var koff: Double?

    var wakeDrive: Double
    var c50WakeNm: Double
    var mu: Double
    var muEff: Double
    var c50MuNm: Double
    var gaba: Double
    var c50GabaNm: Double
    var alcoholDA: Double
    var cae: Double
    var resp: Double
    var respiratoryClass: EffectRespiratoryClass
    var nmdaDissoc: Double
    var rec: ReceptorAffinities?

    var cypRoles: [EffectCYPRole]
    var c50CypNm: Double?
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
        respiratoryClass: EffectRespiratoryClass = .standard,
        nmdaDissoc: Double = 1.0,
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
        self.respiratoryClass = respiratoryClass
        self.nmdaDissoc = nmdaDissoc
        self.rec = rec
        self.cypRoles = cypRoles
        self.c50CypNm = c50CypNm
        self.iiv = iiv
    }
}

// MARK: - Identifiable v3.2 structural PD parameters

/// Effect Engine v3.2 3-axis homeostatic PopPK-PD parameters.
/// Matches `piru-effect-model/v3/engine.js` `CORE_PARAMS` (commit `2b75434`, Option B locked:
/// `slowGateThreshold = 0.13`) and `DISPLAY_SCALES` 1:1.
nonisolated struct EffectParams: Equatable, Sendable {
    var alphaBlock = 0.72
    var eBlock = 0.28
    var wBlockTonic = 0.80
    var blockOccGateEdge = 0.48
    var blockOccGateWidth = 0.22

    var kappaS = 0.89
    var kappaSHighBoost = 0.07
    var tauSbuild = 4.15
    var tauSHighAccel = 1.25
    var tauSrelax = 4.5
    var kappaFast = 0.92
    var tauFastBuild = 0.50
    var tauFastRelax = 2.5
    var kShockBuild = 0.95
    var tauShockRelax = 7.5
    var betaRate = 0.56
    var kRate = 0.95
    var rateRiseTau = 0.08
    var rateDecayTau = 0.14
    var kRew = 0.74

    var wDaCrash = 0.32
    var kDaCrash = 0.108
    var tauCrashRise = 0.95
    var tauCrashFall = 1.65
    var gammaFall = 2.10
    var kFall = 0.12
    var gammaWired = 1.50
    var wWiredExhaust = 0.90
    var wShockCrash = 0.92

    var wNEAct = 0.35
    var kappaE = 0.58
    var kappaEHighBoost = 0.24
    var tauEbuild = 2.60
    var tauErelax = 14.0
    var kAct = 0.45
    var focusOptCortex = 0.88
    var kOverStim = 0.58
    var wOverStimScatter = 1.85
    var wCorticalFatigue = 0.44
    var kCorticalFatigue = 0.28
    var kWearBuild = 0.34
    var tauWearRelax = 14.0
    var wWearFatigue = 1.35
    var wDepFastFatigue = 1.65
    var wCrashFatigue = 3.75

    var tauAut = 0.55
    var tauAutRelax = 2.20
    var kAut = 5.06
    var kCentralWake = 0.45
    var baroMaxAtten = 0.62
    var baroSbpThresh = 24.0
    var baroSbpHalf = 1.5

    var drainRate = 0.022
    var fastRefillRate = 0.20
    var synthSuppr = 0.45
    var slowGateThreshold = 0.13
    var slowGateWidth = 0.08
    var slowBuildRate = 0.008
    var slowRelaxTauHours = 48.0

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

    var gMuDisinhib = 1.4
    var gMuLiking = 1.2
    var kDynOp = 0.14
    var kDynDA = 0.16
    var dynDaThreshold = 0.54
    var tauDynHours = 12.0
    var kKorDA = 0.40
    var gKorDysphoria = 0.72

    var sedOp = 0.85
    var sedGaba = 1.15
    var sedH1 = 1.55
    var sedA2Ag = 0.85
    var sedCb1 = 0.30
    var anxioGaba = 0.65
    var anxio5HT2A = 0.40
    var anxioA2Ag = 0.70
    var anxioBeta1 = 0.45
    var anxioCalm = 0.45
    var gabaReliefMax = 0.08
    var wA2AEnergy = 0.65
    var wWakeEnergy = 0.95

    var feelingMax = 1.5
    var feelingVASMax = 100.0
    var energyMax = 3.6
    var energyVASMax = 44.0
    var bodyMax = 100.0
    var deltaHRMaxBpm = 42.0
    var deltaSBPMaxMmhg = 44.0
}

// MARK: - Session, tolerance, carryover & individual inputs

/// One dose event in real milligrams, with route, optional formulation release profile, and meal lag.
nonisolated struct EffectDose: Hashable, Sendable {
    var t: Double
    var mg: Double
    var route: EffectRouteProfile
    var releaseInputs: [EffectReleaseInput]?
    var mealLagHours: Double
    var lagOverrideHours: Double?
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

/// Per-receptor baseline tolerance multipliers (`exp(sAdaptive + sDeep)` only; never includes `sAcute`).
nonisolated struct EffectToleranceInput: Hashable, Sendable {
    var sDAT: Double = 1.0
    var sNET: Double = 1.0
    var sSERT: Double = 1.0
    var sAutonomic: Double = 1.0
    var sOpioid: Double = 1.0
    var sGaba: Double = 1.0
    var s5HT2A: Double = 1.0
    var sNMDA: Double = 1.0

    static let naive = Self()

    var hasActiveShift: Bool {
        sDAT > 1.05 || sNET > 1.05 || sSERT > 1.05 || sAutonomic > 1.05
            || sOpioid > 1.05 || sGaba > 1.05 || s5HT2A > 1.05 || sNMDA > 1.05
    }
}

/// Cross-session vesicular reserve, dynorphin, and cognitive wear state carried between consecutive days.
nonisolated struct EffectCarryoverState: Equatable, Hashable, Sendable {
    var depFast: Double = 0.0
    var depSlow: Double = 0.0
    var depSert: Double = 0.0
    var dyn: Double = 0.0
    var cogWear: Double = 0.0

    static let fresh = Self()

    func decayed(afterHours gapHours: Double, params P: EffectParams = .init()) -> Self {
        let g = max(0, gapHours)
        return Self(
            depFast: depFast * exp(-P.fastRefillRate * g),
            depSlow: depSlow * exp(-g / P.slowRelaxTauHours),
            depSert: depSert * exp(-P.sertRefillRate * g),
            dyn: dyn * exp(-g / P.tauDynHours),
            cogWear: cogWear * exp(-g / P.tauWearRelax),
        )
    }
}

/// Individual random effects (log-scale shifts around population median + additive baseline offsets).
nonisolated struct EffectIndividualParams: Hashable, Sendable {
    var etaCL: Double = 0.0
    var etaLag: Double = 0.0
    var etaEC50: Double = 0.0
    var etaMoodBase: Double = 0.0
    var etaFocusBase: Double = 0.0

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

/// Optional simulation overrides (tolerance, personal MAP parameters, body weight, carryover state).
nonisolated struct EffectSimulationOptions: Hashable, Sendable {
    var tMax: Double = 24.0
    var dt: Double = 0.5 / 60.0
    var sampleStride: Int = 2
    var tolerance: EffectToleranceInput = .naive
    var individual: EffectIndividualParams = .population
    var bodyWeightKg: Double?
    var initialDepFast: Double = 0.0
    var initialDepSlow: Double = 0.0
    var initialDepSert: Double = 0.0
    var initialDyn: Double = 0.0
    var initialCogWear: Double = 0.0
    var keOverridePerHour: Double?
    var vdOverrideL: Double?

    init(
        tMax: Double = 24.0,
        dt: Double = 0.5 / 60.0,
        sampleStride: Int = 2,
        tolerance: EffectToleranceInput = .naive,
        individual: EffectIndividualParams = .population,
        bodyWeightKg: Double? = nil,
        initialDepFast: Double = 0.0,
        initialDepSlow: Double = 0.0,
        initialDepSert: Double = 0.0,
        initialDyn: Double = 0.0,
        initialCogWear: Double = 0.0,
        carryover: EffectCarryoverState? = nil,
        keOverridePerHour: Double? = nil,
        vdOverrideL: Double? = nil,
    ) {
        self.tMax = tMax
        self.dt = dt
        self.sampleStride = sampleStride
        self.tolerance = tolerance
        self.individual = individual
        self.bodyWeightKg = bodyWeightKg
        self.initialDepFast = carryover?.depFast ?? initialDepFast
        self.initialDepSlow = carryover?.depSlow ?? initialDepSlow
        self.initialDepSert = carryover?.depSert ?? initialDepSert
        self.initialDyn = carryover?.dyn ?? initialDyn
        self.initialCogWear = carryover?.cogWear ?? initialCogWear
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

/// The modeled 3-axis effect timeline on a uniform time grid `t` (hours).
nonisolated struct EffectTimeline: Equatable, Sendable {
    var t: [Double] = []
    /// Axis 1 — Mood (hedonic / liking in model units; signed for opponent-process comedowns).
    var eu: [Double] = []
    /// Mood projected onto 0..100 mm VAS.
    var feelingVAS: [Double] = []
    /// Axis 2 — Focus & Fatigue (Arnsten inverted-U cortical focus; dips into fog, scatter, wear, or sedation).
    var drive: [Double] = []
    /// Focus activation projected onto 0..100 mm Stimulated VAS.
    var energyVAS: [Double] = []
    /// Axis 3 — Body physical stimulation (unsigned 0..100%: Calm / Active / Elevated / Strained).
    var body: [Double] = []
    /// Peripheral sympathetic arousal / cardiovascular wakefulness drive (0..1; powers Sleep Horizon).
    var autonomic: [Double] = []
    /// Lower-EC50 central LC-NE + mesocortical wakefulness drive (0..1; powers Body & therapeutic sleep tails).
    var centralWake: [Double] = []
    /// Estimated Δ heart rate above resting (bpm).
    var deltaHR: [Double] = []
    /// Estimated Δ systolic blood pressure above resting (mmHg).
    var deltaSBP: [Double] = []
    /// Serotonin warmth contribution to Mood.
    var content: [Double] = []
    /// Opioid µ liking minus dynorphin dysphoria.
    var liking: [Double] = []
    /// Fast hours-scale vesicular DA reserve deficit.
    var depFast: [Double] = []
    /// Slow multi-day vesicular reserve deficit (0..0.60; near 0 on single clinical doses).
    var depSlow: [Double] = []
    /// Sustained cognitive/autonomic wear state (clears overnight, τ ≈ 14 h).
    var cogWear: [Double] = []
    /// Multi-day fatigue / strain indicator.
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
    /// Effect-site equilibrated sedation drive (opioid + GABA-A + H1 + α2A agonist + CB1).
    var sedation: [Double] = []
    /// Serotonin somatic calming applied to Focus.
    var htSed: [Double] = []
    /// Opioid / high-dose-stimulant dynorphin state.
    var dyn: [Double] = []
    /// Cardiovascular autonomic strain (0..4 scale).
    var dangerCV: [Double] = []
    /// Pre-Bötzinger opioid/sedative respiratory strain (0..3 scale).
    var dangerResp: [Double] = []
    /// Multi-receptor antagonist occupancies (mirtazapine, trazodone, quetiapine, hydroxyzine).
    var recH1: [Double] = []
    var rec2C: [Double] = []
    var reca2: [Double] = []
    /// Summed total plasma concentration across agents (ng/mL) for diagnostic parity tests.
    var cPlasmaNgMl: [Double] = []
    /// End-of-session reserve, dynorphin, and wear state for multi-day chaining.
    var endCarryover: EffectCarryoverState = .fresh

    var mood: [Double] { eu }
    var moodVAS: [Double] { feelingVAS }
    var focus: [Double] { drive }
}

/// Complete banded simulation output (median trajectory + 80% uncertainty ribbons).
nonisolated struct EffectBandedTimeline: Equatable, Sendable {
    var median: EffectTimeline
    var feeling: EffectBand
    var feelingVAS: EffectBand
    var energy: EffectBand
    var energyVAS: EffectBand
    var body: EffectBand
    var autonomic: EffectBand
    var deltaHR: EffectBand
    var deltaSBP: EffectBand
    var uncertaintySD: EffectUncertaintySD
    var weightedRuns: [(timeline: EffectTimeline, weight: Double)]

    var mood: EffectBand { feeling }
    var focus: EffectBand { energy }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.median == rhs.median
            && lhs.feeling == rhs.feeling
            && lhs.feelingVAS == rhs.feelingVAS
            && lhs.energy == rhs.energy
            && lhs.energyVAS == rhs.energyVAS
            && lhs.body == rhs.body
            && lhs.autonomic == rhs.autonomic
            && lhs.deltaHR == rhs.deltaHR
            && lhs.deltaSBP == rhs.deltaSBP
            && lhs.uncertaintySD == rhs.uncertaintySD
    }
}
