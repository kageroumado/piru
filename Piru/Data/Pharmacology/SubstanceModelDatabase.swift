import Foundation
import os

/// Builds the mechanistic effect engine's per-substance ``SubstanceModelParams`` from **hard data**
/// (the bundled pharmacology DB) plus a curated override layer (`data/curated/model-overrides.json`).
///
/// The split:
///   - **PK, saturable elimination, diazepam/MME equivalence, CYP roles, and transporter binding** come
///     from the bundled SQLite DB (`PharmacologyParameters` + `enzyme_transporter_roles`).
///   - **Calibrated PopPK-PD constants** (`model_overrides` + `model_alias`) carry apparent Vd/F,
///     freebase fraction, unbound fraction, in-vivo C50s, enantiomer splits (pure d-amphetamine default,
///     75:25 Adderall, 50:50 racemic speed; racemic vs D-methylphenidate; citalopram vs S-escitalopram),
///     and receptor affinities in absolute unbound nM.
///
/// A substance with neither DB data nor an override is not modelable — the caller falls back to the
/// classic duration timeline (Tier 0).
nonisolated enum SubstanceModelDatabase {
    static func normalize(_ name: String) -> String {
        PharmacologyNameKey.fold(name)
    }

    // MARK: - Curated override layer (loaded from bundled SQLite)

    private static let ln2 = log(2.0)
    private static let maxTransporterWeight = 4.0
    private static let selectivityLimit = 10.0

    private static let adderallProductKeys: Set<String> = [
        "adderall", "adderall xr", "adderall ir", "mydayis",
        "mas", "mas-ir", "mas-xr", "mixed amphetamine salts",
        "adzenys er", "adzenys xr-odt", "dyanavel xr",
    ]
    private static let racemicAmphetamineProductKeys: Set<String> = [
        "speed", "evekeo", "evekeo odt", "benzedrine",
        "dl-amphetamine", "racemic amphetamine", "eurospeed",
    ]

    /// Per-substance overrides applied on top of the DB-derived base. Every field is optional: a `nil`
    /// PK field trusts the DB; receptor affinities and C50s are in absolute unbound nM.
    struct Overrides {
        var canonicalSubstanceName: String?
        var ke: Double?
        var ka: Double?
        var refDose: Measurement<UnitDoseMass>?
        var deplete: Double?
        var depleteSert: Double?
        var koff: Double?
        var mu: Double?
        var muEff: Double?
        var c50MuNm: Double?
        var gaba: Double?
        var c50GabaNm: Double?
        var alcoholDA: Double?
        var wakeDrive: Double?
        var c50WakeNm: Double?
        var cae: Double = 0
        var resp: Double?
        var rec: ReceptorAffinities?
        var activeMW: Double?
        var freebaseFraction: Double?
        var fu: Double?
        var vdF_L: Double?
        var tLagHours: Double?
        var mealLagScale: Double?
        var isProdrug: Bool?
        var prodrugLagHours: Double?
        var kConvPerHour: Double?
        var c50DaNm: Double?
        var c50SertNm: Double?
        var c50CypNm: Double?
        var wDAT: Double?
        var wNET: Double?
        var wSERT: Double?
        var releaser: Bool?
        var kmMgPerL: Double?
        var vmaxMgPerHour: Double?
        var cypRoles: [EffectCYPRole] = []
        var omegaCL: Double?
        var omegaLag: Double?
        var omegaEC50: Double?
    }

    private struct Tables {
        var defaults: [String: Overrides] = [:]
        var isomers: [String: [String: Overrides]] = [:]
        var aliases: [String: String] = [:]
        var aliasIsomers: [String: String] = [:]
        var cypRolesBySubstance: [String: [EffectCYPRole]] = [:]
    }

    private static let tables = OSAllocatedUnfairLock<Tables>(initialState: Tables())

    private static func stereoCode(_ isomer: String?) -> String? {
        guard let code = isomer?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !code.isEmpty else {
            return nil
        }
        return code
    }

    /// Map `(name, isomer, productName)` onto the effective lookup key before reading `model_overrides`.
    /// Default `"Amphetamine"` stays pure d-amphetamine; explicit Adderall/Mydayis products or 75:25/MAS
    /// route to `"adderall"`, and racemic speed/Evekeo or `RAC`/`DL` isomer route to `"speed"`.
    static func effectiveModelKey(name: String, isomer: String? = nil, productName: String? = nil) -> String {
        let folded = PharmacologyNameKey.fold(name)
        if folded == "amphetamine" {
            if let prod = productName.map({ PharmacologyNameKey.fold($0) }), !prod.isEmpty {
                if adderallProductKeys.contains(prod) { return "adderall" }
                if racemicAmphetamineProductKeys.contains(prod) { return "speed" }
            }
            if let code = stereoCode(isomer) {
                if code == "75:25" || code == "MAS" { return "adderall" }
                if code == "RAC" || code == "RACEMIC" || code == "DL" { return "speed" }
            }
        }
        return folded
    }

    /// Install the override rows read from `model_overrides`. Called once per store init.
    static func loadOverrides(_ rows: [SubstanceReadModel.ModelOverrideRow]) {
        var defaults: [String: Overrides] = [:]
        var isomers: [String: [String: Overrides]] = [:]
        let decoder = JSONDecoder()

        for row in rows {
            let candidateRec = ReceptorAffinities(
                h1: row.recH1,
                a2: row.recA2,
                a2Ag: row.recA2Ag,
                beta1: row.recBeta1,
                c2C: row.rec2C,
                c2A: row.rec2A,
                d2: row.recD2,
                a1Aden: row.recA1Aden,
                a2aAden: row.recA2aAden,
                nachr: row.recNachr,
                cb1: row.recCb1,
                melatonin: row.recMel,
            )
            let rec: ReceptorAffinities? = candidateRec.isEmpty ? nil : candidateRec
            let decodedCYP: [EffectCYPRole] = if let raw = row.cypRolesJSON,
                                                 let data = raw.data(using: .utf8),
                                                 let parsed = try? decoder.decode([EffectCYPRole].self, from: data) {
                parsed
            } else {
                []
            }

            let overrides = Overrides(
                canonicalSubstanceName: row.canonicalSubstanceName,
                ke: row.feltHalfLifeMinutes.map { ln2 / ($0 / 60) },
                ka: row.kaPerHour,
                refDose: row.referenceDoseMg.map { .mg($0) },
                deplete: row.deplete,
                depleteSert: row.depleteSert,
                koff: row.koff,
                mu: row.mu,
                muEff: row.muEff,
                c50MuNm: row.c50MuNm,
                gaba: row.gaba,
                c50GabaNm: row.c50GabaNm,
                alcoholDA: row.alcoholDA,
                wakeDrive: row.wakeDrive,
                c50WakeNm: row.c50WakeNm,
                cae: row.cae ?? 0,
                resp: row.resp,
                rec: rec,
                activeMW: row.activeMW,
                freebaseFraction: row.freebaseFraction,
                fu: row.fu,
                vdF_L: row.vdF_L,
                tLagHours: row.tLagHours,
                mealLagScale: row.mealLagScale,
                isProdrug: row.isProdrug,
                prodrugLagHours: row.prodrugLagHours,
                kConvPerHour: row.kConvPerHour,
                c50DaNm: row.c50DaNm,
                c50SertNm: row.c50SertNm,
                c50CypNm: row.c50CypNm,
                wDAT: row.wDAT,
                wNET: row.wNET,
                wSERT: row.wSERT,
                releaser: row.releaser,
                kmMgPerL: row.kmMgPerL,
                vmaxMgPerHour: row.vmaxMgPerHour,
                cypRoles: decodedCYP,
                omegaCL: row.omegaCL,
                omegaLag: row.omegaLag,
                omegaEC50: row.omegaEC50,
            )
            if let code = stereoCode(row.isomer) {
                isomers[row.modelKey, default: [:]][code] = overrides
            } else {
                defaults[row.modelKey] = overrides
            }
        }
        tables.withLock { [defaults, isomers] in
            $0.defaults = defaults
            $0.isomers = isomers
        }
    }

    /// Install the PD-inheritance relation read from `model_alias`. Called once per store init.
    static func loadModelAliases(_ aliases: [String: SubstanceReadModel.ModelAliasTarget]) {
        tables.withLock {
            $0.aliases = aliases.mapValues(\.canonicalKey)
            $0.aliasIsomers = aliases.compactMapValues { stereoCode($0.isomer) }
        }
    }

    /// Install Schema v7 CYP substrate/inhibitor/inducer roles read from `enzyme_transporter_roles`.
    static func loadCYPRoles(_ roles: [String: [EffectCYPRole]]) {
        tables.withLock {
            $0.cypRolesBySubstance = roles
        }
    }

    private struct Resolution {
        let key: String
        let parent: Overrides
        let isomer: (code: String, overrides: Overrides)?

        var overrides: Overrides {
            isomer?.overrides ?? parent
        }
    }

    private static func resolution(for name: String, isomer: String?, productName: String? = nil) -> Resolution? {
        let folded = effectiveModelKey(name: name, isomer: isomer, productName: productName)
        let stated = stereoCode(isomer)
        return tables.withLock { state -> Resolution? in
            let key = state.defaults[folded] != nil ? folded : state.aliases[folded]
            guard let key, let parent = state.defaults[key] else { return nil }
            let code = (key == folded ? nil : state.aliasIsomers[folded]) ?? stated
            let row = code.flatMap { code in state.isomers[key]?[code].map { (code: code, overrides: $0) } }
            return Resolution(key: key, parent: parent, isomer: row)
        }
    }

    /// The stereo code of the enantiomer row a dose of `name` logged as `isomer` is modeled on, or
    /// `nil` when it is modeled on the substance's default form.
    static func modeledIsomer(name: String, isomer: String?, productName: String? = nil) -> String? {
        resolution(for: name, isomer: isomer, productName: productName)?.isomer?.code
    }

    /// Milligrams of the substance's default form that put as much active moiety into the same
    /// volume as one milligram of `isomer` (2 for dexmethylphenidate against racemic methylphenidate).
    static func defaultFormEquivalent(name: String, isomer: String?) -> Double {
        guard let resolved = resolution(for: name, isomer: isomer), let own = resolved.isomer?.overrides,
              let ownFraction = own.freebaseFraction, let ownVolume = own.vdF_L,
              let parentFraction = resolved.parent.freebaseFraction, let parentVolume = resolved.parent.vdF_L,
              ownVolume > 0, parentVolume > 0, parentFraction > 0
        else { return 1 }
        return (ownFraction / ownVolume) / (parentFraction / parentVolume)
    }

    /// Names carrying a curated override, for the elimination-consistency gate.
    static var curatedOverrideNames: [String] {
        Array(tables.withLock { $0.defaults }.keys)
    }

    /// The felt-effect half-life a curated `ke` patch encodes, in **minutes**.
    static func curatedHalfLifeMinutes(for name: String) -> Double? {
        resolution(for: name, isomer: nil)?.overrides.ke.map { 60 * ln2 / $0 }
    }

    // MARK: - DB → params

    private static let transporterSymbols = ["DAT", "NET", "SERT"]

    private struct TransporterHit {
        let symbol: String
        let halfMax: Double
        let kind: PharmacologyParameters.HalfMaxKind
        let confidence: ConfidenceTier
        let assayKey: String
        let species: String?
    }

    private static func transporterHits(_ p: PharmacologyParameters) -> [TransporterHit] {
        p.targets.compactMap { t in
            let up = t.target.uppercased()
            guard let symbol = transporterSymbols.first(where: { up.contains($0) }), t.halfMaxNanomolar > 0 else { return nil }
            let assayKey = t.citationKey ?? "\(t.sourceSlug)|\(t.species ?? "")"
            return TransporterHit(
                symbol: symbol,
                halfMax: t.halfMaxNanomolar,
                kind: t.kind,
                confidence: t.confidence,
                assayKey: assayKey,
                species: t.species,
            )
        }
    }

    private static func transporterProfile(_ p: PharmacologyParameters)
        -> (wDAT: Double, wNET: Double, wSERT: Double, releaser: Bool)? {
        let hits = transporterHits(p)
        guard let mostPotent = hits.min(by: { $0.halfMax < $1.halfMax }) else { return nil }

        let releaser = mostPotent.kind == .ec50
        let mechHits = hits.filter { releaser ? $0.kind == .ec50 : $0.kind != .ec50 }
        let pool = mechHits.isEmpty ? hits : mechHits

        func tightest(_ group: [TransporterHit], _ symbol: String) -> Double? {
            group.filter { $0.symbol == symbol }.map(\.halfMax).min()
        }
        func confidenceWeight(_ tier: ConfidenceTier) -> Double {
            switch tier {
            case .high: 3
            case .medium: 2
            case .low: 1
            case .unverified: 0.5
            }
        }
        func score(_ group: [TransporterHit]) -> Double {
            var presentCount = 0
            var hasDAT = false
            var total = 0.0
            for symbol in transporterSymbols {
                let hitsForSymbol = group.filter { $0.symbol == symbol }
                if let best = hitsForSymbol.map(\.confidence).max() {
                    presentCount += 1
                    if symbol == "DAT" { hasDAT = true }
                    total += confidenceWeight(best)
                }
            }
            if presentCount >= 2, hasDAT { total += 2.0 }
            if group.contains(where: { $0.species?.lowercased() == "human" }) { total += 0.75 }
            return total
        }
        let ranked = Dictionary(grouping: pool, by: \.assayKey)
            .map { key, group -> (key: String, group: [TransporterHit], score: Double, potency: Double) in
                (key, group, score(group), group.map(\.halfMax).min() ?? .infinity)
            }
        let best = ranked.max { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.potency != rhs.potency { return lhs.potency > rhs.potency }
            return lhs.key < rhs.key
        }?.group
        func kd(_ symbol: String) -> Double? {
            best.flatMap { tightest($0, symbol) } ?? tightest(pool, symbol)
        }
        let datKd = kd("DAT"), netKd = kd("NET"), sertKd = kd("SERT")
        let tightestOther = [netKd, sertKd].compactMap(\.self).min()
        let referenceKd: Double
        if !releaser, let datKd, let tightestOther, tightestOther * selectivityLimit < datKd {
            referenceKd = tightestOther
        } else if let anchor = datKd ?? tightestOther {
            referenceKd = anchor
        } else {
            return nil
        }
        func weight(_ value: Double?) -> Double {
            guard let value, value > 0 else { return 0 }
            return Swift.min(referenceKd / value, maxTransporterWeight)
        }
        return (weight(datKd), weight(netKd), weight(sertKd), releaser)
    }

    private static func mergedCYPRoles(for canonicalKeys: [String], overrideRoles: [EffectCYPRole]) -> [EffectCYPRole] {
        let dbRoles: [EffectCYPRole] = tables.withLock { state in
            for key in canonicalKeys {
                if let found = state.cypRolesBySubstance[key], !found.isEmpty {
                    return found
                }
            }
            return []
        }
        if overrideRoles.isEmpty { return dbRoles }
        if dbRoles.isEmpty { return overrideRoles }
        var merged = overrideRoles
        for role in dbRoles {
            let duplicated = merged.contains { $0.pathway == role.pathway && $0.role == role.role }
            if !duplicated { merged.append(role) }
        }
        return merged
    }

    /// Build the engine's parameters for a dose of `name` (optionally with `isomer` and `productName`)
    /// from the bundled pharmacology DB plus the curated `model_overrides` layer. `nil` when the
    /// substance has neither modelable data nor an override.
    static func params(
        name: String,
        isomer: String? = nil,
        productName: String? = nil,
        pharmacology: PharmacologyParameters?,
    ) -> SubstanceModelParams? {
        let resolved = resolution(for: name, isomer: isomer, productName: productName)
        let catalog = EffectSubstanceCatalog.resolve(name: name, product: productName, isomer: isomer)

        // When the bundled SQLite `model_overrides` has no curated row yet (the 17 CNS substances
        // added in v3.2: gabapentinoids, GHB, L-theanine, buspirone, aripiprazole, dissociatives,
        // 5-HT2A psychedelics, oxazepam, kanna), resolve directly from the v3.2 catalog and merge
        // any CYP roles present in the bundled DB.
        if resolved == nil, let catalog {
            var p = catalog.params
            let keys = [catalog.id, PharmacologyNameKey.fold(name)]
            p.cypRoles = mergedCYPRoles(for: keys, overrideRoles: p.cypRoles)
            return p
        }

        let ov = resolved?.overrides
        let sat = pharmacology?.saturableElimination

        // Elimination: curated felt-effect ke wins; else measured half-life; else saturable elimination (Alcohol).
        let ke: Double
        if let keOverride = ov?.ke {
            ke = keOverride
        } else if let hlMinutes = pharmacology?.halfLifeMinutes, hlMinutes > 0 {
            ke = ln2 / (hlMinutes / 60)
        } else if sat != nil || (ov?.kmMgPerL != nil && ov?.vmaxMgPerHour != nil) {
            ke = 0.15 // fallback nominal ke; active clearance is governed by Michaelis-Menten Km/Vmax
        } else {
            return nil
        }

        // Absorption: curated ka wins; else saturable ka; else Tmax-derived; else elimination default.
        let ka: Double = if let kaOverride = ov?.ka {
            kaOverride
        } else if let sat {
            sat.kaPerMin * 60.0
        } else if let tmaxMinutes = pharmacology?.tmaxMinutes, tmaxMinutes > 0 {
            PKModel.estimateKa(timeToPeak: tmaxMinutes / 60, ke: ke)
        } else {
            PKModel.defaultKa(ke: ke)
        }

        // Schema v7 saturable elimination (e.g. Alcohol Km = 27 mg/L, Vmax = 95 mg/min = 5700 mg/h)
        let kmMgPerL = ov?.kmMgPerL ?? sat?.kmMgPerL
        let vmaxMgPerHour: Double? = if let v = ov?.vmaxMgPerHour {
            v
        } else if let sat {
            sat.vmaxMgPerMin * 60.0
        } else {
            nil
        }

        let profile = pharmacology.flatMap { transporterProfile($0) }
        let releaser = ov?.releaser ?? profile?.releaser ?? false
        let wDAT = ov?.wDAT ?? profile?.wDAT ?? 0
        let wNET = ov?.wNET ?? profile?.wNET ?? 0
        let wSERT = ov?.wSERT ?? profile?.wSERT ?? 0

        // Auto-derive GABA-A (diazepam_equivalents) and µ-opioid (opioid_mme) for any DB benzo/opioid
        let derivedGaba: Double = (ov?.gaba == nil && (pharmacology?.diazepamPerMg ?? 0) > 0) ? 1.0 : 0.0
        let derivedMu: Double = (ov?.mu == nil && (pharmacology?.opioidMMEPerMg ?? 0) > 0) ? 1.0 : 0.0
        let gaba = ov?.gaba ?? derivedGaba
        let mu = ov?.mu ?? derivedMu
        let muEff = ov?.muEff ?? (derivedMu > 0 ? 0.92 : 1.0)
        let resp = ov?.resp ?? (derivedMu > 0 ? 0.90 : (derivedGaba > 0 ? 0.25 : 0.0))
        let isKratom = resolved?.key == "kratom"
        let wakeDrive = ov?.wakeDrive ?? (isKratom ? 0.24 : 0.0)
        let alcoholDA = ov?.alcoholDA ?? 0.0
        var rec = ov?.rec
        if let catRec = catalog?.params.rec {
            if var mergedRec = rec {
                mergedRec.d2Partial = mergedRec.d2Partial ?? catRec.d2Partial
                mergedRec.calmAnxio = mergedRec.calmAnxio ?? catRec.calmAnxio
                mergedRec.c2AAgonist = mergedRec.c2AAgonist ?? catRec.c2AAgonist
                mergedRec.nmda = mergedRec.nmda ?? catRec.nmda
                rec = mergedRec
            } else {
                rec = catRec
            }
        }

        let derivedRefDose: Double? = if let dz = pharmacology?.diazepamPerMg, dz > 0, ov?.refDose == nil {
            10.0 / dz
        } else if let mme = pharmacology?.opioidMMEPerMg, mme > 0, ov?.refDose == nil {
            30.0 / mme
        } else {
            nil
        }
        let refDoseMg = ov?.refDose?.value(in: .milligrams) ?? derivedRefDose ?? pharmacology?.referenceDoseMg ?? 50

        let hasMechanism = wDAT > 0 || wNET > 0 || wSERT > 0
            || mu > 0 || gaba > 0 || (ov?.cae ?? 0) > 0
            || wakeDrive > 0 || alcoholDA > 0 || (rec != nil && !(rec?.isEmpty ?? true))
        guard hasMechanism else { return nil }

        let mw = ov?.activeMW ?? pharmacology?.molarMassGramsPerMole ?? 250.0
        let freebaseFraction = ov?.freebaseFraction ?? (derivedGaba > 0 ? 1.0 : (derivedMu > 0 ? 0.80 : 0.85))
        let fu = ov?.fu ?? pharmacology?.fractionUnbound ?? 0.50
        let vdL: Double = if let ovVd = ov?.vdF_L {
            ovVd
        } else if let sat {
            sat.vdLPerKg * 70.0
        } else {
            max(
                35.0,
                (pharmacology?.vdLPerKg ?? 4.0) * 70.0 / max(pharmacology?.bioavailabilityFraction ?? 0.7, 0.05),
            )
        }
        let baseUnboundAtRef = max(
            1.0,
            (refDoseMg * freebaseFraction / vdL) * 1000.0 * 0.65 * (fu / max(mw, 1.0)) * 1000.0,
        )
        let c50DaNm = ov?.c50DaNm ?? baseUnboundAtRef
        let c50SertNm: Double? = if let explicit = ov?.c50SertNm {
            explicit
        } else if !releaser, wSERT > 0, wDAT < 0.1 {
            // Auto-derived selective SERT blocker (e.g. uncurated SSRI)
            pharmacology?.targets.first(where: { $0.target.uppercased().contains("SERT") && $0.halfMaxNanomolar > 0 })?.halfMaxNanomolar
                ?? baseUnboundAtRef
        } else {
            nil
        }

        let canonicalKeys = [
            ov?.canonicalSubstanceName.map(PharmacologyNameKey.fold),
            resolved?.key,
            PharmacologyNameKey.fold(name),
        ].compactMap(\.self)
        let cypRoles = mergedCYPRoles(for: canonicalKeys, overrideRoles: ov?.cypRoles ?? [])

        let iiv = InterIndividualVariability(
            omegaCL: ov?.omegaCL ?? 0.28,
            omegaLag: ov?.omegaLag ?? 0.25,
            omegaEC50: ov?.omegaEC50 ?? 0.28,
        )

        let respiratoryClass: EffectRespiratoryClass = if resolved?.key == "alcohol" || resolved?.key == "ghb" {
            .alcoholOrGabab
        } else {
            catalog?.params.respiratoryClass ?? .standard
        }
        let resolvedC50Mu: Double = if isKratom, ov?.c50MuNm == 6.0 {
            9.5
        } else {
            ov?.c50MuNm ?? baseUnboundAtRef
        }
        let resolvedC50Wake: Double = ov?.c50WakeNm ?? (isKratom ? 3.5 : baseUnboundAtRef)

        return SubstanceModelParams(
            ke: ke,
            ka: ka,
            refDoseMg: refDoseMg,
            mw: mw,
            freebaseFraction: freebaseFraction,
            fu: fu,
            vdF_L: vdL,
            tLagHours: ov?.tLagHours ?? 0.25,
            mealLagScale: ov?.mealLagScale ?? 1.0,
            kmMgPerL: kmMgPerL,
            vmaxMgPerHour: vmaxMgPerHour,
            isProdrug: ov?.isProdrug ?? false,
            prodrugLagHours: ov?.prodrugLagHours ?? 0.0,
            kConvPerHour: ov?.kConvPerHour ?? 0.0,
            c50DaNm: c50DaNm,
            c50SertNm: c50SertNm,
            wDAT: wDAT,
            wNET: wNET,
            wSERT: wSERT,
            deplete: ov?.deplete ?? (releaser ? 0.1 : 0),
            depleteSert: ov?.depleteSert ?? 0,
            releaser: releaser,
            koff: ov?.koff,
            wakeDrive: wakeDrive,
            c50WakeNm: resolvedC50Wake,
            mu: mu,
            muEff: muEff,
            c50MuNm: resolvedC50Mu,
            gaba: gaba,
            c50GabaNm: ov?.c50GabaNm ?? baseUnboundAtRef,
            alcoholDA: alcoholDA,
            cae: ov?.cae ?? 0,
            resp: resp,
            respiratoryClass: respiratoryClass,
            nmdaDissoc: catalog?.params.nmdaDissoc ?? 1.0,
            rec: rec,
            cypRoles: cypRoles,
            c50CypNm: ov?.c50CypNm,
            iiv: iiv,
        )
    }

    /// Whether a built parameter set carries a modelable stimulant (transporter) or opioid (µ)
    /// mechanism — i.e. the engine can *simulate* it as an agent. Pure sedatives/enhancers/antagonists
    /// are adjuncts: modelable alongside a stimulant/opioid, never alone.
    static func triggersMechanisticView(_ params: SubstanceModelParams) -> Bool {
        params.wDAT > 0 || params.wNET > 0 || params.mu > 0 || params.releaser
    }

    private static let calibrated = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    static func loadCalibrated(_ names: Set<String>) {
        calibrated.withLock { $0 = names }
    }

    static var calibratedTriggerSet: Set<String> {
        calibrated.withLock { $0 }
    }

    /// Whether `name` — after normalization, alias resolution, and linked canonical substance lookup —
    /// belongs to the calibrated trigger set (e.g. "Ritalin" → `methylphenidate`, "Adderall" / "Speed" → `amphetamine`).
    static func isCalibratedTrigger(_ name: String) -> Bool {
        let calibratedSet = calibratedTriggerSet
        let folded = PharmacologyNameKey.fold(name)
        if calibratedSet.contains(folded) { return true }
        let resolvedKey: (key: String, canonicalSubstance: String?) = tables.withLock { state in
            let key = state.defaults[folded] != nil ? folded : (state.aliases[folded] ?? folded)
            return (key, state.defaults[key]?.canonicalSubstanceName)
        }
        if calibratedSet.contains(resolvedKey.key) { return true }
        if let canonical = resolvedKey.canonicalSubstance, calibratedSet.contains(canonical) {
            return true
        }
        return false
    }
}
