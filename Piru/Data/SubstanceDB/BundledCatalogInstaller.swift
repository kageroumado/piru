import Foundation
import GRDB
import os

/// The tables whose readers are `nonisolated` code with no store reference (a computed property on
/// `Substance`, the off-main tolerance replay, the effect builder), read from the bundled database and
/// handed to each reader's catalog once, when ``SubstanceStore`` opens.
enum BundledCatalogInstaller {
    /// Hands every table read from `nonisolated` code its rows from `substancesDB`.
    static func install(db substancesDB: DatabaseQueue) {
        // Which spelling to display per region. Installed here because `displayTitle` reads it from
        // `nonisolated` code with no store reference — see `RegionalSubstanceName`.
        RegionalSubstanceName.load(regionalNames(db: substancesDB))
        // Curated regional flagship brands shown first in Medical mode — see `LocalBrandName`.
        LocalBrandName.load(localBrands(db: substancesDB))
        // Each substance's name in the app language, for the same reason — see `LocalizedSubstanceName`.
        LocalizedSubstanceName.load(localizedNames(db: substancesDB))
        // Which substances take a by-volume dose input. Installed here for the same reason:
        // `Substance.byVolumeDosing` is a computed property with no store reference.
        ByVolumeCatalog.load(byVolumeCapabilities(db: substancesDB))
        // The tolerance replay reads these from `nonisolated` off-main code with no store
        // reference, so they are installed once here — see `ToleranceModulation`.
        ToleranceModulation.load(toleranceModulationEdges(db: substancesDB))
        // Three more tables whose readers are `nonisolated` types with no store reference, installed
        // for the same reason and on the same connection.
        CompetingTransporter.load(attenuationBands(db: substancesDB))
        ActiveIngredient.load(activeIngredients(db: substancesDB))
        SubstanceModelDatabase.loadCalibrated(
            flaggedNames(
                PharmacologyParameters.Flag.modelCalibrated, db: substancesDB,
            ),
        )
        // The mechanistic engine's override layer + PD-inheritance relation, and the mechanism
        // category floor, all relocated from Swift literals into the bundled DB. Installed here
        // for the same reason as the calibrated set: they are read from `nonisolated` code with
        // no store reference (the effect builder, the elimination gate, the off-main Pharma seed).
        SubstanceModelDatabase.loadOverrides(modelOverrides(db: substancesDB))
        SubstanceModelDatabase.loadModelAliases(modelAliases(db: substancesDB))
        SubstanceModelDatabase.loadCYPRoles(modelCYPRoles(db: substancesDB))
        let floor = categoryFloor(db: substancesDB)
        MechanismOfActionDatabase.loadCategoryFloor(prose: floor.prose, bindings: floor.bindings)
        let commonMeds = SubstanceReadModel.loadCommonMedicationsByCountry(db: substancesDB)
        if !commonMeds.isEmpty {
            CountryCommonMedicationsCatalog.load(commonMeds)
        }
    }

    /// The whole `tolerance_modulation` table — which receptor class, while onboard, scales another
    /// class's tolerance development and by how much. Read once at index build; see
    /// ``ToleranceModulation`` for why it is held rather than queried per call.
    private nonisolated static func toleranceModulationEdges(
        db queue: DatabaseQueue,
    ) -> [ReceptorClasses.ReceptorClass: [ToleranceModulation.Edge]] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT modulator_class, affected_class, mu_factor
                  FROM tolerance_modulation
                 ORDER BY modulator_class, affected_class
            """)
        }) ?? []
        var out: [ReceptorClasses.ReceptorClass: [ToleranceModulation.Edge]] = [:]
        for row in rows {
            guard let modulatorRaw: String = row["modulator_class"],
                  let affectedRaw: String = row["affected_class"],
                  let modulator = ReceptorClasses.ReceptorClass(rawValue: modulatorRaw),
                  let affected = ReceptorClasses.ReceptorClass(rawValue: affectedRaw),
                  let muFactor: Double = row["mu_factor"] else { continue }
            out[modulator, default: []].append(
                ToleranceModulation.Edge(affectedClass: affected, muFactor: muFactor),
            )
        }
        return out
    }

    /// The whole `attenuation_bands` table, keyed by transporter — how far a releaser's effect is
    /// blunted by a blocker competing for the same transporter. Read once at index build; see
    /// ``CompetingTransporter`` for why it is held rather than queried per call.
    private nonisolated static func attenuationBands(db queue: DatabaseQueue) -> [String: CompetingTransporter.Band] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT transporter, reduction_low, reduction_high FROM attenuation_bands",
            )
        }) ?? []
        var out: [String: CompetingTransporter.Band] = [:]
        for row in rows {
            guard let key: String = row["transporter"], let low: Double = row["reduction_low"],
                  let high: Double = row["reduction_high"] else { continue }
            out[key] = CompetingTransporter.Band(low: low, high: high)
        }
        return out
    }

    /// Preparation → the molecule its pharmacology is measured on, both lowercased canonical names.
    /// Read once at index build; see ``ActiveIngredient`` for why it is held rather than queried.
    private nonisolated static func activeIngredients(db queue: DatabaseQueue) -> [String: String] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS preparation, i.canonical_name AS ingredient
                  FROM substances s
                  JOIN substances i ON i.id = s.active_ingredient_substance_id
            """)
        }) ?? []
        var out: [String: String] = [:]
        for row in rows {
            guard let preparation: String = row["preparation"],
                  let ingredient: String = row["ingredient"] else { continue }
            out[preparation.lowercased()] = ingredient
        }
        return out
    }

    /// One `model_overrides` row, verbatim from the DB — the engine's folded lookup key, the isomer
    /// the row models, and the nullable override fields. Converted to
    /// ``SubstanceModelDatabase/Overrides`` by that type's loader, which owns the
    /// felt-half-life → per-hour-ke conversion.
    nonisolated struct ModelOverrideRow: Sendable {
        let modelKey: String
        /// The stereo code the row models (`"D"`, `"S"`), or empty for the substance's default form.
        let isomer: String
        /// Lowercased `substances.canonical_name` when linked by `substance_id`.
        let canonicalSubstanceName: String?
        let feltHalfLifeMinutes: Double?
        let kaPerHour: Double?
        let referenceDoseMg: Double?
        let deplete: Double?
        let depleteSert: Double?
        let koff: Double?
        let mu: Double?
        let muEff: Double?
        let c50MuNm: Double?
        let gaba: Double?
        let c50GabaNm: Double?
        let alcoholDA: Double?
        let wakeDrive: Double?
        let c50WakeNm: Double?
        let cae: Double?
        let resp: Double?
        let recH1: Double?
        let recA2: Double?
        let recA2Ag: Double?
        let recBeta1: Double?
        let rec2C: Double?
        let rec2A: Double?
        let recD2: Double?
        let recA1Aden: Double?
        let recA2aAden: Double?
        let recNachr: Double?
        let recCb1: Double?
        let recMel: Double?
        let activeMW: Double?
        let freebaseFraction: Double?
        let fu: Double?
        let vdF_L: Double?
        let tLagHours: Double?
        let mealLagScale: Double?
        let isProdrug: Bool?
        let prodrugLagHours: Double?
        let kConvPerHour: Double?
        let c50DaNm: Double?
        let c50SertNm: Double?
        let c50CypNm: Double?
        let wDAT: Double?
        let wNET: Double?
        let wSERT: Double?
        let releaser: Bool?
        let kmMgPerL: Double?
        let vmaxMgPerHour: Double?
        let cypRolesJSON: String?
        let omegaCL: Double?
        let omegaLag: Double?
        let omegaEC50: Double?
    }

    /// The whole `model_overrides` table, one row per (folded lookup name, isomer). Read once at index
    /// build and installed into ``SubstanceModelDatabase``, which resolves it from `nonisolated` code
    /// with no store reference (the elimination gate runs there).
    private nonisolated static func modelOverrides(db queue: DatabaseQueue) -> [ModelOverrideRow] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.model_key, m.isomer, lower(s.canonical_name) AS canonical_substance_name,
                       m.felt_half_life_minutes, m.ka_per_hour, m.reference_dose_mg,
                       m.deplete, m.deplete_sert, m.koff,
                       m.mu, m.mu_eff, m.c50_mu_nm,
                       m.gaba, m.c50_gaba_nm, m.alcohol_da,
                       m.wake_drive, m.c50_wake_nm, m.cae, m.resp,
                       m.rec_h1, m.rec_a2, m.rec_a2_ag, m.rec_beta1,
                       m.rec_2c, m.rec_2a, m.rec_d2,
                       m.rec_a1_aden, m.rec_a2a_aden, m.rec_nachr, m.rec_cb1, m.rec_mel,
                       m.active_mw, m.freebase_fraction, m.fu, m.vdf_l, m.t_lag_hours, m.meal_lag_scale,
                       m.is_prodrug, m.prodrug_lag_hours, m.k_conv_per_hour,
                       m.c50_da_nm, m.c50_sert_nm, m.c50_cyp_nm,
                       m.w_dat, m.w_net, m.w_sert, m.releaser,
                       m.km_mg_per_l, m.vmax_mg_per_hour, m.cyp_roles_json,
                       m.omega_cl, m.omega_lag, m.omega_ec50
                  FROM model_overrides m
                  LEFT JOIN substances s ON s.id = m.substance_id
            """)
        }) ?? []
        var out: [ModelOverrideRow] = []
        for row in rows {
            guard let key: String = row["model_key"] else { continue }
            let isProdrugInt: Int? = row["is_prodrug"]
            let releaserInt: Int? = row["releaser"]
            out.append(ModelOverrideRow(
                modelKey: key,
                isomer: row["isomer"] ?? "",
                canonicalSubstanceName: row["canonical_substance_name"],
                feltHalfLifeMinutes: row["felt_half_life_minutes"],
                kaPerHour: row["ka_per_hour"],
                referenceDoseMg: row["reference_dose_mg"],
                deplete: row["deplete"],
                depleteSert: row["deplete_sert"],
                koff: row["koff"],
                mu: row["mu"],
                muEff: row["mu_eff"],
                c50MuNm: row["c50_mu_nm"],
                gaba: row["gaba"],
                c50GabaNm: row["c50_gaba_nm"],
                alcoholDA: row["alcohol_da"],
                wakeDrive: row["wake_drive"],
                c50WakeNm: row["c50_wake_nm"],
                cae: row["cae"],
                resp: row["resp"],
                recH1: row["rec_h1"],
                recA2: row["rec_a2"],
                recA2Ag: row["rec_a2_ag"],
                recBeta1: row["rec_beta1"],
                rec2C: row["rec_2c"],
                rec2A: row["rec_2a"],
                recD2: row["rec_d2"],
                recA1Aden: row["rec_a1_aden"],
                recA2aAden: row["rec_a2a_aden"],
                recNachr: row["rec_nachr"],
                recCb1: row["rec_cb1"],
                recMel: row["rec_mel"],
                activeMW: row["active_mw"],
                freebaseFraction: row["freebase_fraction"],
                fu: row["fu"],
                vdF_L: row["vdf_l"],
                tLagHours: row["t_lag_hours"],
                mealLagScale: row["meal_lag_scale"],
                isProdrug: isProdrugInt.map { $0 != 0 },
                prodrugLagHours: row["prodrug_lag_hours"],
                kConvPerHour: row["k_conv_per_hour"],
                c50DaNm: row["c50_da_nm"],
                c50SertNm: row["c50_sert_nm"],
                c50CypNm: row["c50_cyp_nm"],
                wDAT: row["w_dat"],
                wNET: row["w_net"],
                wSERT: row["w_sert"],
                releaser: releaserInt.map { $0 != 0 },
                kmMgPerL: row["km_mg_per_l"],
                vmaxMgPerHour: row["vmax_mg_per_hour"],
                cypRolesJSON: row["cyp_roles_json"],
                omegaCL: row["omega_cl"],
                omegaLag: row["omega_lag"],
                omegaEC50: row["omega_ec50"],
            ))
        }
        return out
    }

    /// CYP enzyme substrate/inhibitor/inducer roles keyed by lowercased canonical substance name,
    /// read once from `enzyme_transporter_roles` at index build so `EffectEngine` applies live
    /// multi-agent PK-DDI scaling from Schema v7 data without hardcoding tables in Swift.
    private nonisolated static func modelCYPRoles(db queue: DatabaseQueue) -> [String: [EffectCYPRole]] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT lower(s.canonical_name) AS name,
                       r.pathway, r.role, r.tier, r.is_prodrug_activation, r.fm
                  FROM enzyme_transporter_roles r
                  JOIN substances s ON s.id = r.substance_id
                 WHERE r.pathway LIKE 'CYP%'
            """)
        }) ?? []
        var out: [String: [EffectCYPRole]] = [:]
        for row in rows {
            guard let name: String = row["name"],
                  let pathway: String = row["pathway"],
                  let roleRaw: String = row["role"],
                  let role = EffectCYPRole.Role(rawValue: roleRaw)
            else { continue }
            let tierRaw: String = row["tier"] ?? "moderate"
            let tier: EffectCYPRole.Tier = switch tierRaw {
            case "strong", "sensitive", "narrow_ti": .strong
            case "weak", "substrate": .weak
            default: .moderate
            }
            let isProdrugInt: Int = row["is_prodrug_activation"] ?? 0
            let fm: Double = row["fm"] ?? 0.0
            let entry = EffectCYPRole(
                pathway: pathway,
                role: role,
                tier: tier,
                fm: fm,
                isProdrugActivation: isProdrugInt != 0,
            )
            let folded = PharmacologyNameKey.fold(name)
            if !(out[folded]?.contains(entry) ?? false) {
                out[folded, default: []].append(entry)
            }
        }
        return out
    }

    /// The override row a name inherits (`model_alias`): the folded canonical key and, for a name
    /// that is one enantiomer of it (`focalin`), that enantiomer's stereo code.
    nonisolated struct ModelAliasTarget: Sendable {
        let canonicalKey: String
        /// Empty for the canonical substance's default form.
        let isomer: String
    }

    /// The `model_alias` PD-inheritance relation, folded alias key → the row it inherits. A separate
    /// relation from the naming `aliases` table (lisdexamfetamine is its own substance for naming but
    /// amphetamine for the model); never merge the two.
    private nonisolated static func modelAliases(db queue: DatabaseQueue) -> [String: ModelAliasTarget] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: "SELECT alias_key, canonical_key, canonical_isomer FROM model_alias")
        }) ?? []
        var out: [String: ModelAliasTarget] = [:]
        for row in rows {
            guard let alias: String = row["alias_key"], let canonical: String = row["canonical_key"] else { continue }
            out[alias] = ModelAliasTarget(canonicalKey: canonical, isomer: row["canonical_isomer"] ?? "")
        }
        return out
    }

    /// One `category_mechanisms` prose row — the per-(category, language) mechanism floor.
    nonisolated struct CategoryFloorProse: Sendable {
        let category: String
        let language: String
        let summary: String
        let description: String
    }

    /// One `category_mechanism_bindings` row — a molecular target the category itself names.
    nonisolated struct CategoryFloorBinding: Sendable {
        let category: String
        let target: String
        let action: String
        let tier: Int
    }

    /// The category floor — prose in every shipped language plus the targets a category names — read
    /// once at index build and installed into ``MechanismOfActionDatabase``, which composes it at
    /// runtime (the summary-vs-floor and language choices are the reader's, not the build's).
    private nonisolated static func categoryFloor(db queue: DatabaseQueue)
        -> (prose: [CategoryFloorProse], bindings: [CategoryFloorBinding]) {
        let proseRows = (try? queue.read { db in
            try Row.fetchAll(db, sql: "SELECT category, language, summary, description FROM category_mechanisms")
        }) ?? []
        let bindingRows = (try? queue.read { db in
            try Row.fetchAll(db, sql: "SELECT category, target, action, affinity_tier FROM category_mechanism_bindings")
        }) ?? []
        let prose = proseRows.compactMap { row -> CategoryFloorProse? in
            guard let c: String = row["category"], let l: String = row["language"],
                  let s: String = row["summary"], let d: String = row["description"] else { return nil }
            return CategoryFloorProse(category: c, language: l, summary: s, description: d)
        }
        let bindings = bindingRows.compactMap { row -> CategoryFloorBinding? in
            guard let c: String = row["category"], let t: String = row["target"],
                  let a: String = row["action"], let tier: Int = row["affinity_tier"] else { return nil }
            return CategoryFloorBinding(category: c, target: t, action: a, tier: tier)
        }
        return (prose, bindings)
    }

    /// The lowercased canonical names carrying one `substance_flags` flag — the whole-table read a
    /// gate needs when it asks "is this substance in the set", rather than "does this id have the
    /// flag". `nonisolated static` so it can run at index build off the main actor.
    private nonisolated static func flaggedNames(_ flag: String, db queue: DatabaseQueue) -> Set<String> {
        let names = (try? queue.read { db in
            try String.fetchAll(db, sql: """
                SELECT s.canonical_name
                  FROM substance_flags f
                  JOIN substances s ON s.id = f.substance_id
                 WHERE f.flag = ?
            """, arguments: [flag])
        }) ?? []
        return Set(names.map { $0.lowercased() })
    }

    /// The whole `regional_names` table, keyed by lowercased canonical name — which spelling of a
    /// substance to display in which regions. Read once at index build; see ``RegionalSubstanceName``
    /// for why it is held rather than queried per call.
    nonisolated static func regionalNames(db queue: DatabaseQueue) -> [String: RegionalSubstanceName.Variant] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, r.base_name, r.alternate_name, r.alternate_regions
                  FROM regional_names r
                  JOIN substances s ON s.id = r.substance_id
            """)
        }) ?? []
        var out: [String: RegionalSubstanceName.Variant] = [:]
        for row in rows {
            guard let name: String = row["name"],
                  let base: String = row["base_name"],
                  let alternate: String = row["alternate_name"],
                  let regions: String = row["alternate_regions"] else { continue }
            out[name.lowercased()] = RegionalSubstanceName.Variant(
                base: base,
                alternate: alternate,
                alternateRegions: Set(regions.split(separator: ",").map(String.init)),
            )
        }
        return out
    }

    /// Curated flagship brands (`aliases.brand_rank = 0`) with their marketed
    /// countries, keyed by lowercased canonical name — see ``LocalBrandName``.
    private nonisolated static func localBrands(db queue: DatabaseQueue) -> [String: [LocalBrandName.Entry]] {
        let rows: [Row] = (try? queue.read { db in
            let cols = try Set(
                Row.fetchAll(db, sql: "PRAGMA table_info(aliases)")
                    .compactMap { $0["name"] as String? },
            )
            guard cols.contains("brand_rank") else { return [] }
            let countryExpr = cols.contains("country_codes") ? "a.country_codes" : "NULL"
            return try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, a.alias AS brand, \(countryExpr) AS countries
                  FROM aliases a
                  JOIN substances s ON s.id = a.substance_id
                 WHERE a.kind = 'brand'
                   AND a.brand_rank = 0
                   AND (a.isomer IS NULL OR a.isomer = '')
                   AND (a.release_form IS NULL OR a.release_form = '')
                 ORDER BY s.canonical_name, a.alias
            """)
        }) ?? []
        var out: [String: [LocalBrandName.Entry]] = [:]
        for row in rows {
            guard let name: String = row["name"],
                  let brand: String = row["brand"], !brand.isEmpty else { continue }
            let rawCountries = (row["countries"] as String?) ?? ""
            let countries = Set(
                rawCountries
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                    .filter { !$0.isEmpty },
            )
            out[name.lowercased(), default: []].append(LocalBrandName.Entry(brand: brand, countries: countries))
        }
        return out
    }

    /// The whole `localized_names` table, keyed by lowercased canonical name then app language tag.
    /// Read once at index build; see ``LocalizedSubstanceName``. A DB built before the table existed
    /// fails the query and yields only ``JapaneseSubstanceNames``, which win over the table's rows.
    private nonisolated static func localizedNames(db queue: DatabaseQueue) -> [String: [String: String]] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, l.lang, l.name AS localized
                  FROM localized_names l
                  JOIN substances s ON s.id = l.substance_id
            """)
        }) ?? []
        var out: [String: [String: String]] = [:]
        for row in rows {
            guard let name: String = row["name"],
                  let lang: String = row["lang"],
                  let localized: String = row["localized"] else { continue }
            out[name.lowercased(), default: [:]][lang] = localized
        }
        for (name, japanese) in JapaneseSubstanceNames.names {
            out[name, default: [:]]["ja"] = japanese
        }
        return out
    }

    /// The whole `by_volume_dosing` + `drink_presets` pair as capabilities keyed by lowercased
    /// canonical name **and** by every alias, so a substance logged as "Ethanol" finds the row
    /// written against "Alcohol". Read once at index build; see ``ByVolumeCatalog`` for why it is
    /// held rather than queried per call.
    ///
    /// Resolved by the sources' own `default_priority` rather than the user's enabled order: this is
    /// the dose *input* the app offers, not a pharmacological claim a reader would want to attribute,
    /// and it is read during index build before the user's source preferences are loaded.
    private nonisolated static func byVolumeCapabilities(db queue: DatabaseQueue) -> [String: ByVolumeDosing] {
        let (rows, presetRows): ([Row], [Row]) = (try? queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT b.substance_id AS sid, s.canonical_name AS name, b.concentration_kind,
                       b.canonical_unit, b.density_g_per_ml, b.standard_unit_mass, b.standard_unit_label
                  FROM (
                    SELECT bv.*, ROW_NUMBER() OVER (
                        PARTITION BY bv.substance_id
                        ORDER BY src.default_priority ASC) AS rn
                      FROM by_volume_dosing bv
                      JOIN sources src ON src.id = bv.source_id
                  ) b
                  JOIN substances s ON s.id = b.substance_id
                 WHERE b.rn = 1
            """)
            let presetRows = try Row.fetchAll(db, sql: """
                SELECT p.substance_id AS sid, p.kind, p.volume_ml, p.default_strength
                  FROM drink_presets p
                  JOIN sources src ON src.id = p.source_id
                 ORDER BY src.default_priority ASC, p.rank ASC
            """)
            return (rows, presetRows)
        }) ?? ([], [])

        var presets: [Int64: [DrinkPreset]] = [:]
        for row in presetRows {
            guard let sid: Int64 = row["sid"],
                  let raw: String = row["kind"],
                  // A kind this build has no label or symbol for is dropped: the presets are
                  // emoji-and-label chips, and a raw "kind" string is not one.
                  let kind = DrinkPreset.Kind(rawValue: raw),
                  let volume: Double = row["volume_ml"],
                  let strength: Double = row["default_strength"] else { continue }
            presets[sid, default: []].append(DrinkPreset(
                kind: kind,
                volume: Measurement(value: volume, unit: .milliliters),
                defaultABV: strength,
            ))
        }

        var byID: [Int64: ByVolumeDosing] = [:]
        var out: [String: ByVolumeDosing] = [:]
        for row in rows {
            guard let sid: Int64 = row["sid"], let name: String = row["name"],
                  let kind: String = row["concentration_kind"],
                  let unit: String = row["canonical_unit"] else { continue }
            let concentration: ByVolumeDosing.Concentration
            switch kind {
            case "percent_by_volume":
                // Alcohol: density is required — the conversion is undefined without it.
                guard let density: Double = row["density_g_per_ml"], density > 0 else { continue }
                concentration = .percentByVolume(densityGramsPerML: density)
            case "mass_per_volume":
                // Injectable esters: mg = volume x concentration, no density term.
                concentration = .massPerVolume
            default:
                continue
            }
            var substancePresets = presets[sid] ?? []
            if name.caseInsensitiveCompare("Caffeine") == .orderedSame {
                let existingKinds = Set(substancePresets.map(\.kind))
                for extra in DrinkPreset.supplementalCaffeinePresets where !existingKinds.contains(extra.kind) {
                    substancePresets.append(extra)
                }
            }
            let capability = ByVolumeDosing(
                concentration: concentration,
                canonicalUnit: unit,
                standardUnitMass: row["standard_unit_mass"] ?? 0,
                standardUnitLabel: row["standard_unit_label"] ?? "",
                drinkPresets: substancePresets,
            )
            byID[sid] = capability
            out[name.lowercased()] = capability
        }
        guard !byID.isEmpty else { return out }
        let aliasRows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT substance_id AS sid, alias FROM aliases
                 WHERE substance_id IN (\(byID.keys.map(String.init).joined(separator: ",")))
            """)
        }) ?? []
        for row in aliasRows {
            guard let sid: Int64 = row["sid"], let alias: String = row["alias"],
                  let capability = byID[sid] else { continue }
            out[alias.lowercased()] = capability
        }
        return out
    }
}
