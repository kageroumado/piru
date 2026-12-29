import Foundation

/// Canonical Effect Engine v3.2 catalog of 63 CNS substances, 85 brand/common aliases,
/// 12 FDA/SmPC formulation release schedules, and therapeutic escalation ceilings.
///
/// Mirrors `piru-effect-model/v3/substances.js` (commit `2b75434`) 1:1 so multi-target
/// code (`Piru`, `PiruWidget`, `PiruLiveActivityExtension`, Android) and standalone parity
/// tests can resolve every v3.2 CNS agent cleanly without requiring SQLite.
nonisolated enum EffectSubstanceCatalog {
    struct Resolved: Equatable, Sendable {
        let id: String
        let activeId: String
        let displayName: String
        let params: SubstanceModelParams
        let releaseInputs: [EffectReleaseInput]?
        let therapeuticCeilingMg: Double
    }

    private struct ProductReleaseSpec: Sendable {
        let parent: String
        let inputs: [EffectReleaseInput]
    }

    private struct ProdrugSpec: Sendable {
        let displayName: String
        let prodrugOf: String
        let freebaseFraction: Double
        let prodrugLagHours: Double
        let kConvPerHour: Double
        let mealLagScale: Double?
        let refDoseMg: Double
        let iiv: InterIndividualVariability
    }

    private static let ln2 = log(2.0)

    static let mealLagHours: [String: Double] = [
        "fasted": 0.0,
        "light": 0.4,
        "full": 0.9,
    ]

    static let therapeuticCeilingMg: [String: Double] = [
        "amphetamine": 40,
        "adderall": 40,
        "amphetamine_racemic": 40,
        "lisdexamfetamine": 70,
        "methylphenidate": 60,
        "dexmethylphenidate": 30,
        "3-mmc": 100,
        "2-mmc": 200,
        "mephedrone": 150,
        "mdma": 120,
        "methamphetamine": 25,
        "4-fa": 120,
        "cocaine": 60,
        "mdpv": 10,
        "modafinil": 400,
    ]

    /// All 63 canonical v3.2 CNS substance identifiers.
    static var allCanonicalKeys: [String] {
        (Array(directSpecs.keys) + Array(prodrugSpecs.keys)).sorted()
    }

    /// The 17 CNS substances newly added in v3.2.
    static let v32AddedKeys: Set<String> = [
        "oxazepam", "gabapentin", "pregabalin", "ghb", "l_theanine",
        "buspirone", "aripiprazole", "ketamine", "2-fxipr", "memantine",
        "psilocin", "lsd", "4-ho-met", "4-pro-met", "5-meo-mipt", "dmt", "kanna",
    ]

    private static let productReleases: [String: ProductReleaseSpec] = [
        "concerta": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.22, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.78, lagHours: 0, kind: .zeroOrder(durationHours: 7.0, ascending: true)),
            ],
        ),
        "ritalin la": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.5, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.5, lagHours: 4.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "focalin xr": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.5, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.5, lagHours: 5.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "metadate cd": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.3, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.7, lagHours: 3.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "equasym xl": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.3, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.7, lagHours: 3.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "medikinet xl": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 0.5, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.5, lagHours: 3.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "jornay pm": ProductReleaseSpec(
            parent: "methylphenidate",
            inputs: [
                EffectReleaseInput(fraction: 1.0, lagHours: 10.0, kind: .firstOrder(tmaxHours: 4.0)),
            ],
        ),
        "adderall xr": ProductReleaseSpec(
            parent: "amphetamine",
            inputs: [
                EffectReleaseInput(fraction: 0.5, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.5, lagHours: 4.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "mydayis": ProductReleaseSpec(
            parent: "amphetamine",
            inputs: [
                EffectReleaseInput(fraction: 0.3333, lagHours: 0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.3333, lagHours: 4.0, kind: .firstOrder(tmaxHours: nil)),
                EffectReleaseInput(fraction: 0.3333, lagHours: 8.0, kind: .firstOrder(tmaxHours: nil)),
            ],
        ),
        "wellbutrin sr": ProductReleaseSpec(
            parent: "bupropion",
            inputs: [
                EffectReleaseInput(fraction: 1.0, lagHours: 0, kind: .firstOrder(tmaxHours: 3.0)),
            ],
        ),
        "wellbutrin xl": ProductReleaseSpec(
            parent: "bupropion",
            inputs: [
                EffectReleaseInput(fraction: 1.0, lagHours: 0, kind: .firstOrder(tmaxHours: 5.0)),
            ],
        ),
        "forfivo xl": ProductReleaseSpec(
            parent: "bupropion",
            inputs: [
                EffectReleaseInput(fraction: 1.0, lagHours: 0, kind: .firstOrder(tmaxHours: 5.0)),
            ],
        ),
    ]

    private static let aliases: [String: String] = [
        "amp": "amphetamine",
        "d-amphetamine": "amphetamine",
        "dextroamphetamine": "amphetamine",
        "dexedrine": "amphetamine",
        "attentin": "amphetamine",
        "amfexa": "amphetamine",
        "adderall xr": "adderall",
        "mydayis": "adderall",
        "mixed amphetamine salts": "adderall",
        "speed": "amphetamine_racemic",
        "dl-amphetamine": "amphetamine_racemic",
        "racemic amphetamine": "amphetamine_racemic",
        "eurospeed": "amphetamine_racemic",
        "ldx": "lisdexamfetamine",
        "vyvanse": "lisdexamfetamine",
        "elvanse": "lisdexamfetamine",
        "mph": "methylphenidate",
        "ritalin": "methylphenidate",
        "ritalin la": "methylphenidate",
        "concerta": "methylphenidate",
        "metadate cd": "methylphenidate",
        "equasym xl": "methylphenidate",
        "medikinet xl": "methylphenidate",
        "jornay pm": "methylphenidate",
        "focalin": "dexmethylphenidate",
        "focalin xr": "dexmethylphenidate",
        "d-mph": "dexmethylphenidate",
        "mmc3": "3-mmc",
        "3mmc": "3-mmc",
        "mmc2": "2-mmc",
        "2mmc": "2-mmc",
        "meph": "mephedrone",
        "4-mmc": "mephedrone",
        "4mmc": "mephedrone",
        "molly": "mdma",
        "meth": "methamphetamine",
        "coke": "cocaine",
        "coffee": "caffeine",
        "ethanol": "alcohol",
        "xanax": "alprazolam",
        "valium": "diazepam",
        "ativan": "lorazepam",
        "klonopin": "clonazepam",
        "ambien": "zolpidem",
        "lexomil": "bromazepam",
        "zoloft": "sertraline",
        "prozac": "fluoxetine",
        "paxil": "paroxetine",
        "lexapro": "escitalopram",
        "luvox": "fluvoxamine",
        "cymbalta": "duloxetine",
        "wellbutrin": "bupropion",
        "wellbutrin xl": "bupropion",
        "strattera": "atomoxetine",
        "seroquel": "quetiapine",
        "remeron": "mirtazapine",
        "inderal": "propranolol",
        "intuniv": "guanfacine",
        "cannabis": "thc",
        "weed": "thc",
        "seresta": "oxazepam",
        "neurontin": "gabapentin",
        "lyrica": "pregabalin",
        "sodium oxybate": "ghb",
        "xyrem": "ghb",
        "l-theanine": "l_theanine",
        "theanine": "l_theanine",
        "buspar": "buspirone",
        "abilify": "aripiprazole",
        "ket": "ketamine",
        "2fxipr": "2-fxipr",
        "namenda": "memantine",
        "psilocybin": "psilocin",
        "psilocybin mushrooms": "psilocin",
        "shrooms": "psilocin",
        "mushrooms": "psilocin",
        "acid": "lsd",
        "1p-lsd": "lsd",
        "metocin": "4-ho-met",
        "4homet": "4-ho-met",
        "4promet": "4-pro-met",
        "moxy": "5-meo-mipt",
        "5meomipt": "5-meo-mipt",
        "n,n-dmt": "dmt",
        "sceletium": "kanna",
        "sceletium tortuosum": "kanna",
        "mesembrine": "kanna",
    ]

    private static let prodrugSpecs: [String: ProdrugSpec] = [
        "lisdexamfetamine": ProdrugSpec(
            displayName: "Lisdexamfetamine",
            prodrugOf: "amphetamine",
            freebaseFraction: 0.296,
            prodrugLagHours: 0.95,
            kConvPerHour: 0.82,
            mealLagScale: 1.0,
            refDoseMg: 50.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.22, omegaEC50: 0.28),
        ),
        "4-pro-met": ProdrugSpec(
            displayName: "4-PrO-MET",
            prodrugOf: "4-ho-met",
            freebaseFraction: 0.70,
            prodrugLagHours: 0.35,
            kConvPerHour: 2.2,
            mealLagScale: 0.5,
            refDoseMg: 25.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.28, omegaEC50: 0.30),
        ),
    ]

    private static func opioidFromMME(
        mmePerMg: Double,
        tHalfHours: Double,
        tmaxHours: Double = 1.0,
        mw: Double,
        fu: Double,
        vdF_L: Double,
        muEff: Double = 0.95,
        resp: Double = 1.0,
        wSERT: Double = 0,
        c50SertNm: Double? = nil,
        wNET: Double = 0,
        c50DaNm: Double = 1e9,
        cypRoles: [EffectCYPRole] = [],
    ) -> SubstanceModelParams {
        let refMg = 30.0 / max(mmePerMg, 0.05)
        let baseCu = (refMg * 0.80 / vdF_L) * 1000.0 * 0.65 * (fu / mw) * 1000.0
        let ke = ln2 / tHalfHours
        return SubstanceModelParams(
            ke: ke,
            ka: EffectEngine.kaFromTmax(tmaxHours, ke: ke),
            refDoseMg: refMg,
            mw: mw,
            freebaseFraction: 0.80,
            fu: fu,
            vdF_L: vdF_L,
            tLagHours: 0.2,
            mealLagScale: 0.5,
            c50DaNm: c50DaNm,
            c50SertNm: c50SertNm,
            wDAT: 0,
            wNET: wNET,
            wSERT: wSERT,
            deplete: 0,
            depleteSert: 0,
            releaser: false,
            koff: 18.0,
            mu: 1.0,
            muEff: muEff,
            c50MuNm: max(1.0, baseCu),
            gaba: 0,
            resp: resp,
            cypRoles: cypRoles,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.30),
        )
    }

    private static func benzoFromDiazepamEq(
        mgPer10MgDiazepam: Double,
        tHalfHours: Double,
        tmaxHours: Double = 1.5,
        mw: Double,
        fu: Double,
        vdF_L: Double,
        cypRoles: [EffectCYPRole] = [],
    ) -> SubstanceModelParams {
        let refMg = mgPer10MgDiazepam
        let baseCu = (refMg * 1.0 / vdF_L) * 1000.0 * 0.65 * (fu / mw) * 1000.0
        let ke = ln2 / tHalfHours
        return SubstanceModelParams(
            ke: ke,
            ka: EffectEngine.kaFromTmax(tmaxHours, ke: ke),
            refDoseMg: refMg,
            mw: mw,
            freebaseFraction: 1.0,
            fu: fu,
            vdF_L: vdF_L,
            tLagHours: 0.2,
            mealLagScale: 0.4,
            c50DaNm: 1e9,
            wDAT: 0,
            wNET: 0,
            wSERT: 0,
            deplete: 0,
            depleteSert: 0,
            releaser: false,
            koff: 18.0,
            mu: 0,
            muEff: 1.0,
            gaba: 1.0,
            c50GabaNm: max(1.0, baseCu),
            resp: 0.25,
            cypRoles: cypRoles,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        )
    }

    private static let directSpecs: [String: (name: String, params: SubstanceModelParams)] = {
        var map: [String: (String, SubstanceModelParams)] = [:]

        // 1. Calibrated triggers & amphetamine enantiomers
        map["amphetamine"] = ("Amphetamine (d-amph)", SubstanceModelParams(
            ke: ln2 / 8.5, ka: 1.35, refDoseMg: 40.0, mw: 135.21, freebaseFraction: 0.734, fu: 0.80, vdF_L: 195.0,
            tLagHours: 0.35, mealLagScale: 1.0, c50DaNm: 520.0, wDAT: 1.0, wNET: 24.8 / 7.2, wSERT: 24.8 / 1765.0,
            deplete: 1.0, depleteSert: 0.0, releaser: true, koff: 18.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .weak, fm: 0.28)],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["adderall"] = ("Adderall (75:25 d:l)", SubstanceModelParams(
            ke: ln2 / 9.0, ka: 1.35, refDoseMg: 40.0, mw: 135.21, freebaseFraction: 0.625, fu: 0.80, vdF_L: 195.0,
            tLagHours: 0.35, mealLagScale: 1.0, c50DaNm: 520.0 / 0.82, wDAT: 1.0, wNET: (24.8 / 7.2) * 1.21, wSERT: 24.8 / 1765.0,
            deplete: 0.90, depleteSert: 0.0, releaser: true, koff: 18.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .weak, fm: 0.28)],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["amphetamine_racemic"] = ("Amphetamine (50:50 racemic)", SubstanceModelParams(
            ke: ln2 / 9.5, ka: 1.35, refDoseMg: 40.0, mw: 135.21, freebaseFraction: 0.734, fu: 0.80, vdF_L: 195.0,
            tLagHours: 0.35, mealLagScale: 1.0, c50DaNm: 520.0 / 0.65, wDAT: 1.0, wNET: (24.8 / 7.2) * 1.54, wSERT: 24.8 / 1765.0,
            deplete: 0.80, depleteSert: 0.0, releaser: true, koff: 18.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .weak, fm: 0.28)],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["methylphenidate"] = ("Methylphenidate", SubstanceModelParams(
            ke: ln2 / 3.0, ka: 1.15, refDoseMg: 20.0, mw: 233.31, freebaseFraction: 0.4325, fu: 0.85, vdF_L: 750.0,
            tLagHours: 0.20, mealLagScale: 0.1, c50DaNm: 28.0, wDAT: 1.0, wNET: 0.80, wSERT: 0.0008,
            deplete: 0.0, depleteSert: 0.0, releaser: false, koff: 8.0,
            iiv: InterIndividualVariability(omegaCL: 0.26, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["dexmethylphenidate"] = ("Dexmethylphenidate", SubstanceModelParams(
            ke: ln2 / 3.0, ka: 1.15, refDoseMg: 10.0, mw: 233.31, freebaseFraction: 0.865, fu: 0.85, vdF_L: 750.0,
            tLagHours: 0.20, mealLagScale: 0.1, c50DaNm: 28.0, wDAT: 1.0, wNET: 0.80, wSERT: 0.0008,
            deplete: 0.0, depleteSert: 0.0, releaser: false, koff: 8.0,
            iiv: InterIndividualVariability(omegaCL: 0.26, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["3-mmc"] = ("3-MMC", SubstanceModelParams(
            ke: ln2 / 3.0, ka: 1.30, refDoseMg: 100.0, mw: 177.24, freebaseFraction: 0.829, fu: 0.80, vdF_L: 310.0,
            tLagHours: 0.25, mealLagScale: 0.8, c50DaNm: 1200.0, wDAT: 1.0, wNET: 433.0 / 84.0, wSERT: 433.0 / 4500.0,
            deplete: 0.20, depleteSert: 0.35, releaser: true, koff: 18.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.30, omegaEC50: 0.28),
        ))
        map["2-mmc"] = ("2-MMC", SubstanceModelParams(
            ke: ln2 / 2.15, ka: 1.75, refDoseMg: 100.0, mw: 177.24, freebaseFraction: 0.829, fu: 0.80, vdF_L: 340.0,
            tLagHours: 0.25, mealLagScale: 0.8, c50DaNm: 3471.43, wDAT: 1.0, wNET: 7.596, wSERT: 0.165,
            deplete: 0.15, depleteSert: 0.25, releaser: true, koff: 18.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.30, omegaEC50: 0.30),
        ))
        map["mephedrone"] = ("Mephedrone", SubstanceModelParams(
            ke: ln2 / 2.15, ka: 1.75, refDoseMg: 150.0, mw: 177.24, freebaseFraction: 0.829, fu: 0.80, vdF_L: 720.0,
            tLagHours: 0.20, mealLagScale: 0.8, c50DaNm: 280.0, wDAT: 1.0, wNET: 49.1 / 62.7, wSERT: 49.1 / 118.3,
            deplete: 0.22, depleteSert: 0.65, releaser: true, koff: 18.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.30, omegaEC50: 0.28),
        ))

        // 2. High-frequency stimulants, entactogens & eugeroics
        map["mdma"] = ("MDMA", SubstanceModelParams(
            ke: ln2 / 8.0, ka: 1.25, refDoseMg: 100.0, mw: 193.25, freebaseFraction: 0.841, fu: 0.65, vdF_L: 340.0,
            tLagHours: 0.30, mealLagScale: 1.2, c50DaNm: 2400.0, wDAT: 1.0, wNET: 6.2, wSERT: 14.5,
            deplete: 0.15, depleteSert: 1.35, releaser: true, koff: 18.0,
            cypRoles: [
                EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .moderate, fm: 0.45),
                EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .strong, fm: 0),
            ],
            c50CypNm: 150.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["methamphetamine"] = ("Methamphetamine", SubstanceModelParams(
            ke: ln2 / 10.5, ka: 1.25, refDoseMg: 30.0, mw: 149.24, freebaseFraction: 0.803, fu: 0.85, vdF_L: 280.0,
            tLagHours: 0.30, mealLagScale: 1.0, c50DaNm: 340.0, wDAT: 1.0, wNET: 2.6, wSERT: 24.5 / 736.0,
            deplete: 1.25, depleteSert: 0.15, releaser: true, koff: 18.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .weak, fm: 0.25)],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["4-fa"] = ("4-FA", SubstanceModelParams(
            ke: ln2 / 8.5, ka: 1.35, refDoseMg: 120.0, mw: 153.20, freebaseFraction: 0.81, fu: 0.80, vdF_L: 310.0,
            tLagHours: 0.30, mealLagScale: 0.9, c50DaNm: 1050.0, wDAT: 1.0, wNET: 51.5 / 28.0, wSERT: 0.55,
            deplete: 0.35, depleteSert: 0.65, releaser: true, koff: 18.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["cocaine"] = ("Cocaine", SubstanceModelParams(
            ke: ln2 / 1.1, ka: 1.8, refDoseMg: 60.0, mw: 303.35, freebaseFraction: 0.892, fu: 0.09, vdF_L: 240.0,
            tLagHours: 0.15, mealLagScale: 0.5, c50DaNm: 20.0, c50SertNm: 28.0, wDAT: 1.0, wNET: 0.60, wSERT: 0.90,
            deplete: 0.0, depleteSert: 0.0, releaser: false, koff: 14.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["mdpv"] = ("MDPV", SubstanceModelParams(
            ke: ln2 / 4.5, ka: 1.6, refDoseMg: 10.0, mw: 275.34, freebaseFraction: 0.88, fu: 0.70, vdF_L: 260.0,
            tLagHours: 0.20, mealLagScale: 0.5, c50DaNm: 18.0, wDAT: 1.0, wNET: 1.15, wSERT: 0.01,
            deplete: 0.0, depleteSert: 0.0, releaser: false, koff: 3.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["modafinil"] = ("Modafinil", SubstanceModelParams(
            ke: ln2 / 13.0, ka: 1.4, refDoseMg: 200.0, mw: 273.36, freebaseFraction: 1.0, fu: 0.40, vdF_L: 66.0,
            tLagHours: 0.30, mealLagScale: 0.6, c50DaNm: 4800.0, wDAT: 1.0, wNET: 0.18, wSERT: 0.0,
            releaser: false, koff: 8.0, wakeDrive: 1.05, c50WakeNm: 4200.0,
            cypRoles: [EffectCYPRole(pathway: "CYP3A4", role: .inducer, tier: .moderate, fm: 0)],
            c50CypNm: 5000.0,
            iiv: InterIndividualVariability(omegaCL: 0.26, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["bupropion"] = ("Bupropion", SubstanceModelParams(
            ke: ln2 / 21.0, ka: 0.70, refDoseMg: 300.0, mw: 239.74, freebaseFraction: 0.87, fu: 0.16, vdF_L: 1400.0,
            tLagHours: 0.30, mealLagScale: 0.2, c50DaNm: 460.0, wDAT: 1.0, wNET: 0.45, wSERT: 0.0,
            releaser: false, koff: 8.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .strong, fm: 0)],
            c50CypNm: 10.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["atomoxetine"] = ("Atomoxetine", SubstanceModelParams(
            ke: ln2 / 5.2, ka: 1.4, refDoseMg: 40.0, mw: 255.36, freebaseFraction: 0.875, fu: 0.02, vdF_L: 95.0,
            tLagHours: 0.25, mealLagScale: 0.4, c50DaNm: 42.0, wDAT: 0.003, wNET: 1.0, wSERT: 0.065,
            releaser: false, koff: 8.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .strong, fm: 0.85)],
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["caffeine"] = ("Caffeine", SubstanceModelParams(
            ke: ln2 / 5.0, ka: 2.8, refDoseMg: 100.0, mw: 194.19, freebaseFraction: 1.0, fu: 0.65, vdF_L: 48.3,
            tLagHours: 0.12, mealLagScale: 0.4, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(a1Aden: 10700.0, a2aAden: 9560.0),
            cypRoles: [EffectCYPRole(pathway: "CYP1A2", role: .substrate, tier: .strong, fm: 0.95)],
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.22, omegaEC50: 0.25),
        ))
        map["nicotine"] = ("Nicotine", SubstanceModelParams(
            ke: ln2 / 2.0, ka: 3.5, refDoseMg: 2.0, mw: 162.23, freebaseFraction: 1.0, fu: 0.95, vdF_L: 220.0,
            tLagHours: 0.05, mealLagScale: 0.0, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(nachr: 45.0),
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.20, omegaEC50: 0.25),
        ))

        // 3. SSRIs & SNRIs
        map["sertraline"] = ("Sertraline", SubstanceModelParams(
            ke: ln2 / 26.0, ka: 0.45, refDoseMg: 50.0, mw: 306.23, freebaseFraction: 0.893, fu: 0.02, vdF_L: 2500.0,
            tLagHours: 0.50, mealLagScale: 0.0, c50DaNm: 180.0, c50SertNm: 0.12, wDAT: 0.01, wNET: 0.002, wSERT: 1.0,
            releaser: false, koff: 6.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .weak, fm: 0)],
            c50CypNm: 1.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["fluoxetine"] = ("Fluoxetine", SubstanceModelParams(
            ke: ln2 / 72.0, ka: 0.50, refDoseMg: 20.0, mw: 309.33, freebaseFraction: 0.895, fu: 0.06, vdF_L: 2450.0,
            tLagHours: 0.50, mealLagScale: 0.0, c50DaNm: 1e9, c50SertNm: 0.16, wSERT: 1.0,
            releaser: false, koff: 5.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .strong, fm: 0)],
            c50CypNm: 0.5,
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["paroxetine"] = ("Paroxetine", SubstanceModelParams(
            ke: ln2 / 21.0, ka: 0.55, refDoseMg: 20.0, mw: 329.37, freebaseFraction: 0.88, fu: 0.05, vdF_L: 1800.0,
            tLagHours: 0.40, mealLagScale: 0.0, c50DaNm: 1e9, c50SertNm: 0.13, wSERT: 1.0,
            releaser: false, koff: 5.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .strong, fm: 0)],
            c50CypNm: 0.4,
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["escitalopram"] = ("Escitalopram", SubstanceModelParams(
            ke: ln2 / 30.0, ka: 0.70, refDoseMg: 10.0, mw: 324.40, freebaseFraction: 0.78, fu: 0.44, vdF_L: 1050.0,
            tLagHours: 0.35, mealLagScale: 0.0, c50DaNm: 1e9, c50SertNm: 1.1, wSERT: 1.0,
            releaser: false, koff: 5.0,
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["fluvoxamine"] = ("Fluvoxamine", SubstanceModelParams(
            ke: ln2 / 15.6, ka: 0.60, refDoseMg: 100.0, mw: 318.34, freebaseFraction: 0.73, fu: 0.23, vdF_L: 3300.0,
            tLagHours: 0.40, mealLagScale: 0.0, c50DaNm: 1e9, c50SertNm: 2.5, wSERT: 1.0,
            releaser: false, koff: 5.0,
            cypRoles: [EffectCYPRole(pathway: "CYP1A2", role: .inhibitor, tier: .strong, fm: 0)],
            c50CypNm: 3.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["duloxetine"] = ("Duloxetine", SubstanceModelParams(
            ke: ln2 / 12.0, ka: 0.50, refDoseMg: 60.0, mw: 297.42, freebaseFraction: 0.89, fu: 0.10, vdF_L: 1640.0,
            tLagHours: 1.0, mealLagScale: 0.5, c50DaNm: 120.0, c50SertNm: 1.8, wNET: 0.25, wSERT: 1.0,
            releaser: false, koff: 6.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .inhibitor, tier: .moderate, fm: 0)],
            c50CypNm: 3.0,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))

        // 4. Benzodiazepines, Z-drugs & Alcohol
        map["bromazepam"] = ("Bromazepam", benzoFromDiazepamEq(mgPer10MgDiazepam: 6.0, tHalfHours: 17.0, tmaxHours: 1.5, mw: 316.16, fu: 0.30, vdF_L: 84.0))
        map["alprazolam"] = ("Alprazolam", benzoFromDiazepamEq(mgPer10MgDiazepam: 0.5, tHalfHours: 11.2, tmaxHours: 1.5, mw: 308.77, fu: 0.20, vdF_L: 65.0))
        map["diazepam"] = ("Diazepam", benzoFromDiazepamEq(mgPer10MgDiazepam: 10.0, tHalfHours: 36.0, tmaxHours: 1.0, mw: 284.74, fu: 0.02, vdF_L: 80.0))
        map["lorazepam"] = ("Lorazepam", benzoFromDiazepamEq(mgPer10MgDiazepam: 1.0, tHalfHours: 14.0, tmaxHours: 2.0, mw: 321.16, fu: 0.09, vdF_L: 91.0))
        map["clonazepam"] = ("Clonazepam", benzoFromDiazepamEq(mgPer10MgDiazepam: 0.5, tHalfHours: 35.0, tmaxHours: 2.0, mw: 315.71, fu: 0.14, vdF_L: 210.0))
        map["zolpidem"] = ("Zolpidem", benzoFromDiazepamEq(mgPer10MgDiazepam: 10.0, tHalfHours: 2.6, tmaxHours: 1.2, mw: 307.40, fu: 0.08, vdF_L: 54.0))
        map["alcohol"] = ("Alcohol", SubstanceModelParams(
            ke: 0.15, ka: 2.2, refDoseMg: 28000.0, mw: 46.07, freebaseFraction: 1.0, fu: 1.0, vdF_L: 38.5,
            tLagHours: 0.10, mealLagScale: 0.6, kmMgPerL: 27.0, vmaxMgPerHour: 5700.0, c50DaNm: 1e9,
            releaser: false, koff: 18.0, gaba: 1.0, c50GabaNm: 18_000_000.0, alcoholDA: 1.0,
            resp: 0.45, respiratoryClass: .alcoholOrGabab,
            iiv: InterIndividualVariability(omegaCL: 0.22, omegaLag: 0.25, omegaEC50: 0.25),
        ))

        // 5. Sleep, comedown & cardiovascular adjuncts
        map["mirtazapine"] = ("Mirtazapine", SubstanceModelParams(
            ke: ln2 / 24.0, ka: 1.4, refDoseMg: 30.0, mw: 265.36, freebaseFraction: 1.0, fu: 0.15, vdF_L: 320.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(h1: 1.2, a2: 25.0, c2C: 25.0, c2A: 38.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["trazodone"] = ("Trazodone", SubstanceModelParams(
            ke: ln2 / 7.2, ka: 1.6, refDoseMg: 50.0, mw: 371.87, freebaseFraction: 0.91, fu: 0.11, vdF_L: 85.0,
            tLagHours: 0.25, mealLagScale: 0.5, c50DaNm: 1e9, c50SertNm: 260.0, wSERT: 1.0,
            releaser: false, koff: 8.0,
            rec: ReceptorAffinities(h1: 40.0, c2A: 35.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["quetiapine"] = ("Quetiapine", SubstanceModelParams(
            ke: ln2 / 6.5, ka: 1.6, refDoseMg: 50.0, mw: 383.51, freebaseFraction: 0.87, fu: 0.17, vdF_L: 700.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(h1: 12.0, c2A: 40.0, d2: 450.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["hydroxyzine"] = ("Hydroxyzine", SubstanceModelParams(
            ke: ln2 / 20.0, ka: 1.3, refDoseMg: 25.0, mw: 374.91, freebaseFraction: 0.84, fu: 0.07, vdF_L: 1120.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(h1: 1.5, c2A: 12.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["propranolol"] = ("Propranolol", SubstanceModelParams(
            ke: ln2 / 4.0, ka: 1.6, refDoseMg: 40.0, mw: 259.35, freebaseFraction: 0.88, fu: 0.10, vdF_L: 900.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(beta1: 6.0),
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .moderate, fm: 0.60)],
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["clonidine"] = ("Clonidine", SubstanceModelParams(
            ke: ln2 / 12.0, ka: 1.5, refDoseMg: 0.1, mw: 230.09, freebaseFraction: 0.86, fu: 0.60, vdF_L: 196.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(a2Ag: 0.85),
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["guanfacine"] = ("Guanfacine", SubstanceModelParams(
            ke: ln2 / 17.0, ka: 0.8, refDoseMg: 2.0, mw: 246.10, freebaseFraction: 0.87, fu: 0.30, vdF_L: 440.0,
            tLagHours: 0.40, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(a2Ag: 7.5),
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["melatonin"] = ("Melatonin", SubstanceModelParams(
            ke: ln2 / 0.8, ka: 2.5, refDoseMg: 3.0, mw: 232.28, freebaseFraction: 1.0, fu: 0.35, vdF_L: 1800.0,
            tLagHours: 0.15, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(melatonin: 0.8),
            cypRoles: [EffectCYPRole(pathway: "CYP1A2", role: .substrate, tier: .strong, fm: 0.90)],
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["thc"] = ("THC", SubstanceModelParams(
            ke: ln2 / 2.2, ka: 1.5, refDoseMg: 10.0, mw: 314.47, freebaseFraction: 1.0, fu: 0.03, vdF_L: 700.0,
            tLagHours: 0.25, mealLagScale: 0.5, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(cb1: 0.55),
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.30, omegaEC50: 0.30),
        ))

        // 6. Opioids & Kratom
        map["morphine"] = ("Morphine", opioidFromMME(mmePerMg: 1.0, tHalfHours: 2.8, tmaxHours: 1.0, mw: 285.34, fu: 0.65, vdF_L: 700.0, muEff: 0.95, resp: 1.0))
        map["oxycodone"] = ("Oxycodone", opioidFromMME(mmePerMg: 1.5, tHalfHours: 3.5, tmaxHours: 1.4, mw: 315.37, fu: 0.55, vdF_L: 240.0, muEff: 0.92, resp: 0.95))
        map["codeine"] = ("Codeine", opioidFromMME(
            mmePerMg: 0.15, tHalfHours: 2.8, tmaxHours: 1.0, mw: 299.37, fu: 0.75, vdF_L: 315.0, muEff: 0.75, resp: 0.60,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .strong, fm: 0.85, isProdrugActivation: true)],
        ))
        map["tramadol"] = ("Tramadol", opioidFromMME(
            mmePerMg: 0.20, tHalfHours: 6.0, tmaxHours: 2.0, mw: 263.38, fu: 0.80, vdF_L: 260.0, muEff: 0.70, resp: 0.45,
            wSERT: 1.0, c50SertNm: 650.0, wNET: 0.35, c50DaNm: 1800.0,
            cypRoles: [EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .strong, fm: 0.80, isProdrugActivation: true)],
        ))
        map["kratom"] = ("Kratom", SubstanceModelParams(
            ke: ln2 / 4.5, ka: 1.6, refDoseMg: 3000.0, mw: 398.50, freebaseFraction: 0.015, fu: 0.10, vdF_L: 1200.0,
            tLagHours: 0.25, mealLagScale: 0.6, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.24, c50WakeNm: 3.5, mu: 0.55, muEff: 0.50, c50MuNm: 9.5, resp: 0.15,
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.30, omegaEC50: 0.35),
        ))

        // 7. v3.2 Additions: Gabapentinoids, GHB, Non-sedating anxiolytics, Partial D2, NMDA & 5-HT2A
        map["oxazepam"] = ("Oxazepam", benzoFromDiazepamEq(mgPer10MgDiazepam: 20.0, tHalfHours: 8.0, tmaxHours: 2.5, mw: 286.71, fu: 0.04, vdF_L: 60.0))
        map["gabapentin"] = ("Gabapentin", SubstanceModelParams(
            ke: ln2 / 6.0, ka: 0.9, refDoseMg: 300.0, mw: 171.24, freebaseFraction: 0.60, fu: 0.97, vdF_L: 95.0,
            tLagHours: 0.35, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            gaba: 0.45, c50GabaNm: 9500.0, resp: 0.22,
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.28, omegaEC50: 0.28),
        ))
        map["pregabalin"] = ("Pregabalin", SubstanceModelParams(
            ke: ln2 / 6.3, ka: 2.0, refDoseMg: 150.0, mw: 159.23, freebaseFraction: 0.90, fu: 1.0, vdF_L: 40.0,
            tLagHours: 0.25, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            gaba: 0.72, c50GabaNm: 12000.0, resp: 0.28,
            iiv: InterIndividualVariability(omegaCL: 0.25, omegaLag: 0.22, omegaEC50: 0.25),
        ))
        map["ghb"] = ("GHB", SubstanceModelParams(
            ke: ln2 / 0.75, ka: 3.2, refDoseMg: 2000.0, mw: 104.10, freebaseFraction: 0.85, fu: 1.0, vdF_L: 28.0,
            tLagHours: 0.15, mealLagScale: 0.6, c50DaNm: 1e9, releaser: false, koff: 18.0,
            gaba: 1.25, c50GabaNm: 350_000.0, alcoholDA: 0.45, resp: 0.85, respiratoryClass: .alcoholOrGabab,
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.28),
        ))
        map["l_theanine"] = ("L-Theanine", SubstanceModelParams(
            ke: ln2 / 1.2, ka: 2.2, refDoseMg: 200.0, mw: 174.20, freebaseFraction: 0.90, fu: 0.95, vdF_L: 55.0,
            tLagHours: 0.20, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(calmAnxio: 12000.0),
            iiv: InterIndividualVariability(omegaCL: 0.28, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["buspirone"] = ("Buspirone", SubstanceModelParams(
            ke: ln2 / 2.5, ka: 2.4, refDoseMg: 10.0, mw: 385.50, freebaseFraction: 0.91, fu: 0.05, vdF_L: 370.0,
            tLagHours: 0.20, mealLagScale: 0.4, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(calmAnxio: 2.0),
            cypRoles: [EffectCYPRole(pathway: "CYP3A4", role: .substrate, tier: .strong, fm: 0.85)],
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["aripiprazole"] = ("Aripiprazole", SubstanceModelParams(
            ke: ln2 / 75.0, ka: 0.8, refDoseMg: 10.0, mw: 448.39, freebaseFraction: 1.0, fu: 0.01, vdF_L: 340.0,
            tLagHours: 0.30, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            rec: ReceptorAffinities(c2A: 3.4, d2Partial: 0.35),
            cypRoles: [
                EffectCYPRole(pathway: "CYP2D6", role: .substrate, tier: .moderate, fm: 0.45),
                EffectCYPRole(pathway: "CYP3A4", role: .substrate, tier: .moderate, fm: 0.45),
            ],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["ketamine"] = ("Ketamine", SubstanceModelParams(
            ke: ln2 / 2.5, ka: 2.0, refDoseMg: 50.0, mw: 237.73, freebaseFraction: 0.45, fu: 0.53, vdF_L: 220.0,
            tLagHours: 0.15, mealLagScale: 0.4, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.15, c50WakeNm: 180.0, resp: 0.08, nmdaDissoc: 1.0,
            rec: ReceptorAffinities(nmda: 160.0),
            cypRoles: [EffectCYPRole(pathway: "CYP3A4", role: .substrate, tier: .moderate, fm: 0.55)],
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.30),
        ))
        map["2-fxipr"] = ("2-FXiPr", SubstanceModelParams(
            ke: ln2 / 3.2, ka: 1.8, refDoseMg: 40.0, mw: 255.70, freebaseFraction: 0.55, fu: 0.50, vdF_L: 200.0,
            tLagHours: 0.18, mealLagScale: 0.4, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.16, c50WakeNm: 160.0, resp: 0.08, nmdaDissoc: 1.0,
            rec: ReceptorAffinities(nmda: 140.0),
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.25, omegaEC50: 0.32),
        ))
        map["memantine"] = ("Memantine", SubstanceModelParams(
            ke: ln2 / 65.0, ka: 0.7, refDoseMg: 10.0, mw: 179.31, freebaseFraction: 0.83, fu: 0.55, vdF_L: 700.0,
            tLagHours: 0.30, mealLagScale: 0.3, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.18, c50WakeNm: 28.0, nmdaDissoc: 0.10,
            rec: ReceptorAffinities(nmda: 25.0),
            iiv: InterIndividualVariability(omegaCL: 0.25, omegaLag: 0.25, omegaEC50: 0.25),
        ))
        map["psilocin"] = ("Psilocin", SubstanceModelParams(
            ke: ln2 / 2.5, ka: 1.8, refDoseMg: 15.0, mw: 204.27, freebaseFraction: 0.72, fu: 0.60, vdF_L: 280.0,
            tLagHours: 0.25, mealLagScale: 0.5, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.20, c50WakeNm: 65.0,
            rec: ReceptorAffinities(c2AAgonist: 60.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.30),
        ))
        map["lsd"] = ("LSD", SubstanceModelParams(
            ke: ln2 / 3.6, ka: 1.5, refDoseMg: 0.10, mw: 323.43, freebaseFraction: 0.70, fu: 0.20, vdF_L: 40.0,
            tLagHours: 0.35, mealLagScale: 0.4, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.32, c50WakeNm: 0.55,
            rec: ReceptorAffinities(c2AAgonist: 0.70),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.30),
        ))
        map["4-ho-met"] = ("4-HO-MET", SubstanceModelParams(
            ke: ln2 / 2.6, ka: 1.9, refDoseMg: 20.0, mw: 218.30, freebaseFraction: 0.80, fu: 0.60, vdF_L: 260.0,
            tLagHours: 0.22, mealLagScale: 0.5, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.20, c50WakeNm: 100.0,
            rec: ReceptorAffinities(c2AAgonist: 95.0),
            iiv: InterIndividualVariability(omegaCL: 0.30, omegaLag: 0.25, omegaEC50: 0.30),
        ))
        map["5-meo-mipt"] = ("5-MeO-MiPT", SubstanceModelParams(
            ke: ln2 / 3.8, ka: 1.8, refDoseMg: 8.0, mw: 246.35, freebaseFraction: 0.85, fu: 0.55, vdF_L: 250.0,
            tLagHours: 0.25, mealLagScale: 0.5, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.26, c50WakeNm: 28.0,
            rec: ReceptorAffinities(c2AAgonist: 32.0),
            iiv: InterIndividualVariability(omegaCL: 0.32, omegaLag: 0.25, omegaEC50: 0.32),
        ))
        map["dmt"] = ("DMT", SubstanceModelParams(
            ke: ln2 / 0.25, ka: 8.0, refDoseMg: 25.0, mw: 188.27, freebaseFraction: 0.90, fu: 0.65, vdF_L: 240.0,
            tLagHours: 0.02, mealLagScale: 0.1, c50DaNm: 1e9, releaser: false, koff: 18.0,
            wakeDrive: 0.22, c50WakeNm: 180.0,
            rec: ReceptorAffinities(c2AAgonist: 180.0),
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.25, omegaEC50: 0.32),
        ))
        map["kanna"] = ("Kanna", SubstanceModelParams(
            ke: ln2 / 2.5, ka: 2.0, refDoseMg: 50.0, mw: 289.37, freebaseFraction: 0.05, fu: 0.50, vdF_L: 200.0,
            tLagHours: 0.18, mealLagScale: 0.3, c50DaNm: 1e9, c50SertNm: 15.0, wSERT: 1.0,
            releaser: false, koff: 12.0, wakeDrive: 0.14, c50WakeNm: 18.0,
            iiv: InterIndividualVariability(omegaCL: 0.35, omegaLag: 0.25, omegaEC50: 0.32),
        ))

        return map
    }()

    /// Package spellings share the local brand's available strengths.
    static func localProductKey(_ name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "コンサータ錠": return "コンサータ"
        case "ビバンセカプセル": return "ビバンセ"
        case "콘서타oros서방정": return "콘서타"
        case "메디키넷리타드", "메디키넷리타드캡슐": return "메디키넷"
        default: return key
        }
    }

    /// The authored kinetic profile shared by equivalent products across markets.
    static func profileKey(_ name: String) -> String {
        let key = localProductKey(name)
        switch key {
        case "コンサータ", "콘서타": return "concerta"
        case "ビバンセ": return "vyvanse"
        default: return key
        }
    }

    /// Resolve any substance, isomer tag, or brand/XR product name into its canonical v3.2 spec
    /// and optional product release schedule. Substance identity takes precedence over a mismatched
    /// `explicitProduct` (e.g., `resolve(name: "caffeine", product: "Concerta")` yields caffeine
    /// with `releaseInputs == nil`).
    static func resolve(
        name: String,
        product explicitProduct: String? = nil,
        isomer: String? = nil,
    ) -> Resolved? {
        let key = profileKey(name)
        let keyProduct = productReleases[key]
        let expKey = explicitProduct.map(profileKey)
        let expProduct = expKey.flatMap { productReleases[$0] }

        var canonical: String = if let mapped = aliases[key] {
            mapped
        } else if directSpecs[key] != nil || prodrugSpecs[key] != nil {
            key
        } else if let keyProduct {
            keyProduct.parent
        } else {
            key
        }

        if canonical == "amphetamine", let iso = isomer?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            if iso == "RAC" || iso == "RACEMIC" || iso == "DL" {
                canonical = "amphetamine_racemic"
            } else if iso == "75:25" || iso == "MAS" {
                canonical = "adderall"
            }
        }
        if canonical == "methylphenidate", let iso = isomer?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            if iso == "D" || iso == "DEX" {
                canonical = "dexmethylphenidate"
            }
        }

        var releaseSpec = keyProduct
        if let expProduct, expProduct.parent == canonical {
            releaseSpec = expProduct
        }

        if let prodrug = prodrugSpecs[canonical], let active = directSpecs[prodrug.prodrugOf] {
            var p = active.params
            p.isProdrug = true
            p.freebaseFraction = prodrug.freebaseFraction
            p.prodrugLagHours = prodrug.prodrugLagHours
            p.kConvPerHour = prodrug.kConvPerHour
            if let ml = prodrug.mealLagScale { p.mealLagScale = ml }
            p.refDoseMg = prodrug.refDoseMg
            p.iiv = prodrug.iiv
            return Resolved(
                id: canonical,
                activeId: prodrug.prodrugOf,
                displayName: prodrug.displayName,
                params: p,
                releaseInputs: releaseSpec?.inputs,
                therapeuticCeilingMg: therapeuticCeilingMg[canonical] ?? p.refDoseMg,
            )
        }

        guard let direct = directSpecs[canonical] else { return nil }
        return Resolved(
            id: canonical,
            activeId: canonical,
            displayName: direct.name,
            params: direct.params,
            releaseInputs: releaseSpec?.inputs,
            therapeuticCeilingMg: therapeuticCeilingMg[canonical] ?? direct.params.refDoseMg,
        )
    }
}
