import Foundation
import GRDB
import os

extension SubstanceReadModel {
    /// Load visual detail insights for `substance` in a single GRDB read transaction.
    func detailInsights(for substance: Substance, substanceID: Int64) -> SubstanceDetailInsights {
        do {
            return try db.read { db in
                let subID = Int(substanceID)
                let formulations = Self.loadFormulations(db: db, substanceID: subID)
                let foodEffects = Self.loadFoodEffects(db: db, substanceID: subID)
                let pkRoutes = Self.loadPKRoutes(db: db, substanceID: subID)
                let halfLifeMin = Self.loadPrimaryHalfLifeMinutes(db: db, substanceID: subID, pkRoutes: pkRoutes)
                let metabolites = Self.loadMetabolites(db: db, substanceID: subID)
                let bodyCollisions = Self.loadBodyCollisions(db: db, substanceID: subID, substance: substance)
                let coRiskByDrug = Self.buildCoRiskIndex(db: db, substanceID: subID, collisions: bodyCollisions)
                let enzymeHubs = Self.loadEnzymeHubs(
                    db: db,
                    substanceID: subID,
                    substanceName: substance.name,
                    coRiskByDrug: coRiskByDrug,
                )
                let targetResult = Self.loadUnifiedTargets(
                    db: db,
                    substanceID: subID,
                    substanceName: substance.name,
                    mechanismHeadline: substance.mechanismOfAction?.summary,
                )
                let offTargets = Self.loadOffTargets(db: db, substanceID: subID)
                let regulatorySummary = Self.loadRegulatorySummary(db: db, substanceID: subID, substance: substance)
                let isNonlinear = Self.isNonlinearKinetics(db: db, substanceID: subID, substanceName: substance.name)

                return SubstanceDetailInsights(
                    formulations: formulations,
                    foodEffects: foodEffects,
                    pkRoutes: pkRoutes,
                    halfLifeMinutes: halfLifeMin,
                    isNonlinearClearance: isNonlinear,
                    activeMetabolites: metabolites.filter { $0.isActive || $0.combinationTrigger != nil },
                    inactiveMetabolites: metabolites.filter { !$0.isActive && $0.combinationTrigger == nil },
                    enzymeHubs: enzymeHubs,
                    bodyCollisions: bodyCollisions,
                    targets: targetResult.primary,
                    downstreamTargets: targetResult.downstream,
                    offTargets: offTargets,
                    regulatorySummary: regulatorySummary,
                )
            }
        } catch {
            Logger.substanceStore.error("detailInsights failed: \(error.localizedDescription, privacy: .public)")
            return .empty
        }
    }

    // MARK: - Kinetics & Formulations

    private static func isNonlinearKinetics(db: Database, substanceID: Int, substanceName: String) -> Bool {
        if substanceName.caseInsensitiveCompare("MDMA") == .orderedSame { return true }
        let satCount = (try? Int.fetchOne(
            db,
            sql: "SELECT count(*) FROM saturable_kinetics WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? 0
        let zeroCount = (try? Int.fetchOne(
            db,
            sql: "SELECT count(*) FROM zero_order_kinetics WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? 0
        return satCount > 0 || zeroCount > 0
    }

    private static func loadFormulations(db: Database, substanceID: Int) -> [FormulationTimelineProfile] {
        let durRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product, product_normalized, onset_min, onset_max, total_min, total_max
            FROM product_durations
            WHERE substance_id = ?
            ORDER BY COALESCE(total_max, total_min, 0) ASC, product ASC
            """,
            arguments: [substanceID],
        )) ?? []
        guard !durRows.isEmpty else { return [] }

        let relRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product_normalized, input_index, fraction
            FROM product_release
            WHERE substance_id = ?
            ORDER BY product_normalized, input_index
            """,
            arguments: [substanceID],
        )) ?? []
        var groupedRel: [String: [Row]] = [:]
        for row in relRows { groupedRel[row["product_normalized"], default: []].append(row) }

        let strRows = (try? Row.fetchAll(
            db,
            sql: "SELECT product_normalized, strengths_mg FROM product_strengths WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? []
        var strengthByProduct: [String: String] = [:]
        for row in strRows {
            if let s: String = row["strengths_mg"], !s.isEmpty {
                strengthByProduct[row["product_normalized"]] = s
            }
        }

        let curveRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product_normalized, minutes, effect
            FROM product_effect_course
            WHERE substance_id = ?
            ORDER BY product_normalized, point_index
            """,
            arguments: [substanceID],
        )) ?? []
        var curvesByProduct: [String: [EffectCourseSample]] = [:]
        for row in curveRows {
            curvesByProduct[row["product_normalized"], default: []].append(
                EffectCourseSample(minutes: row["minutes"], effect: row["effect"]),
            )
        }

        let flagshipOrder = [
            "concerta", "ritalin la", "medikinet xl", "focalin xr", "azstarys",
            "foquest", "adderall xr", "mydayis", "daytrana", "metadate cd",
        ]

        let profiles = durRows.map { row -> FormulationTimelineProfile in
            let name: String = row["product"]
            let norm: String = row["product_normalized"]
            let onsetMin: Double = row["onset_min"] ?? 30
            let onsetMax: Double = row["onset_max"] ?? onsetMin
            let totalMin: Double = row["total_min"] ?? 240
            let totalMax: Double = row["total_max"] ?? totalMin
            let rels = groupedRel[norm] ?? []
            let firstFrac: Double? = rels.first?["fraction"]
            let isER = (totalMax >= 420) || (rels.count > 1)
            return FormulationTimelineProfile(
                name: name,
                normalizedName: norm,
                isExtendedRelease: isER,
                onsetMin: onsetMin,
                onsetMax: onsetMax,
                totalMin: totalMin,
                totalMax: totalMax,
                irFraction: firstFrac,
                strengthsMg: strengthByProduct[norm],
                measuredCourse: curvesByProduct[norm] ?? [],
            )
        }

        return profiles.sorted { lhs, rhs in
            let lIdx = flagshipOrder.firstIndex(of: lhs.normalizedName.lowercased()) ?? 99
            let rIdx = flagshipOrder.firstIndex(of: rhs.normalizedName.lowercased()) ?? 99
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.totalMax < rhs.totalMax
        }
    }

    private static func loadFoodEffects(db: Database, substanceID: Int) -> [FoodShiftInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product, tmax_delay_min, tmax_fasted_min, tmax_fed_min, cmax_ratio, auc_ratio, meal
            FROM food_effects
            WHERE substance_id = ?
            ORDER BY CASE WHEN product IS NULL THEN 0 ELSE 1 END, product ASC
            """,
            arguments: [substanceID],
        )) ?? []

        return rows.compactMap { row in
            let delay: Double? = row["tmax_delay_min"]
            let cmax: Double? = row["cmax_ratio"]
            let auc: Double? = row["auc_ratio"]
            let hasShift = (delay ?? 0) >= 15 || abs((auc ?? 1.0) - 1.0) >= 0.12 || abs((cmax ?? 1.0) - 1.0) >= 0.12
            guard hasShift else { return nil }
            return FoodShiftInsight(
                product: row["product"],
                delayMinutes: delay,
                fastedTmaxMin: row["tmax_fasted_min"],
                fedTmaxMin: row["tmax_fed_min"],
                cmaxRatio: cmax,
                aucRatio: auc,
                meal: row["meal"],
            )
        }
    }

    // MARK: - Cross-Route PK & Metabolites

    private static func loadPKRoutes(db: Database, substanceID: Int) -> [DetailPKRouteInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT route, bioavailability_pct, tmax_min, half_life_min, protein_binding_pct, demographics, notes
            FROM pk_routes
            WHERE substance_id = ?
              AND (bioavailability_pct IS NOT NULL OR tmax_min IS NOT NULL OR half_life_min IS NOT NULL)
            ORDER BY COALESCE(bioavailability_pct, -1) DESC, route ASC
            """,
            arguments: [substanceID],
        )) ?? []

        var out: [DetailPKRouteInsight] = []
        var seenKey: Set<String> = []
        for row in rows {
            let route: String = row["route"]
            let contextTag = extractPhenotypeTag(demographics: row["demographics"], notes: row["notes"])
            let dedupKey = "\(route.lowercased())|\(contextTag ?? "")"
            guard seenKey.insert(dedupKey).inserted else { continue }
            out.append(
                DetailPKRouteInsight(
                    route: route,
                    phenotypeTag: contextTag,
                    bioavailabilityPct: row["bioavailability_pct"],
                    tmaxMinutes: row["tmax_min"],
                    halfLifeMinutes: row["half_life_min"],
                    proteinBindingPct: row["protein_binding_pct"],
                ),
            )
        }
        return out
    }

    private static func extractPhenotypeTag(demographics: String?, notes: String?) -> String? {
        let text = ((demographics ?? "") + " " + (notes ?? "")).lowercased()
        if text.contains("poor metabol") || text.contains("cyp2d6 pm") || text.contains(" pm ") || text.hasSuffix(" pm") {
            return "Slow CYP2D6"
        }
        if text.contains("extensive metabol") || text.contains("cyp2d6 em") || text.contains(" em ") || text.hasSuffix(" em") {
            return "Typical CYP2D6"
        }
        return nil
    }

    private static func loadPrimaryHalfLifeMinutes(
        db: Database,
        substanceID: Int,
        pkRoutes: [DetailPKRouteInsight],
    ) -> Double? {
        if let hl = try? Double.fetchOne(
            db,
            sql: """
            SELECT h.half_life_minutes
            FROM half_lives h
            JOIN sources s ON s.id = h.source_id
            WHERE h.substance_id = ? AND h.half_life_minutes IS NOT NULL
            ORDER BY s.default_priority ASC
            LIMIT 1
            """,
            arguments: [substanceID],
        ) {
            return hl
        }
        return pkRoutes.compactMap(\.halfLifeMinutes).first
    }

    private static func loadMetabolites(db: Database, substanceID: Int) -> [DetailMetaboliteInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT metabolite_name,
                   GROUP_CONCAT(DISTINCT enzyme) AS enzymes,
                   MAX(metabolite_active) AS is_active,
                   MAX(metabolite_half_life_min) AS hl_min,
                   MAX(metabolite_potency_vs_parent_pct) AS potency_pct,
                   MAX(conditional_combination_id) AS combo_id
            FROM metabolism
            WHERE substance_id = ? AND metabolite_name IS NOT NULL
            GROUP BY lower(metabolite_name)
            ORDER BY MAX(metabolite_active) DESC,
                     CASE WHEN conditional_combination_id IS NOT NULL THEN 0 ELSE 1 END,
                     COALESCE(hl_min, 0) DESC
            """,
            arguments: [substanceID],
        )) ?? []

        var byBaseKey: [String: DetailMetaboliteInsight] = [:]
        var orderedKeys: [String] = []
        for row in rows {
            let rawName: String = row["metabolite_name"]
            guard !rawName.lowercased().hasPrefix("unchanged") else { continue }
            let displayName = cleanMetaboliteName(rawName)
            let baseKey = metaboliteDedupKey(displayName)
            // HHMA is a catechol metabolite rather than psychoactive like MDA.
            let isActive = ((row["is_active"] as Int? ?? 0) == 1) && displayName != "HHMA"
            let comboID: String? = row["combo_id"]
            let trigger: String? = (comboID == "ethylphenidate" || comboID == "cocaethylene") ? "Alcohol" : nil
            let hl: Double? = row["hl_min"]
            let rawEnzymes: String = row["enzymes"] ?? ""
            let enzymeList = Array(Set(
                rawEnzymes
                    .components(separatedBy: CharacterSet(charactersIn: ",/"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.lowercased().contains("demethyl") },
            )).sorted()

            if let existing = byBaseKey[baseKey] {
                if (existing.halfLifeMinutes == nil && hl != nil) || (!existing.isActive && isActive) {
                    byBaseKey[baseKey] = DetailMetaboliteInsight(
                        name: displayName,
                        enzymes: Array(Set(existing.enzymes + enzymeList)).sorted(),
                        halfLifeMinutes: hl ?? existing.halfLifeMinutes,
                        potencyVsParentPct: row["potency_pct"] ?? existing.potencyVsParentPct,
                        combinationTrigger: trigger ?? existing.combinationTrigger,
                        isActive: isActive || existing.isActive,
                    )
                }
            } else {
                orderedKeys.append(baseKey)
                byBaseKey[baseKey] = DetailMetaboliteInsight(
                    name: displayName,
                    enzymes: enzymeList,
                    halfLifeMinutes: hl,
                    potencyVsParentPct: row["potency_pct"],
                    combinationTrigger: trigger,
                    isActive: isActive,
                )
            }
        }
        return orderedKeys.compactMap { byBaseKey[$0] }
    }

    private static func cleanMetaboliteName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("hydroxynorketamine") { return "(2R,6R)-HNK" }
        if lower.hasPrefix("mda (3,4-methylenedioxy") { return "MDA" }
        if lower.hasPrefix("hhma") { return "HHMA" }
        if lower.hasPrefix("hmma") { return "HMMA" }
        if lower.contains("desmethyldiphenhydramine")
            || lower.contains("demethyldiphenhydramine")
            || lower.contains("nordiphenhydramine") {
            return "Nordiphenhydramine"
        }
        let strippedStereo = trimmed.replacingOccurrences(of: #"^[RSrs]-"#, with: "", options: .regularExpression)
        if strippedStereo.lowercased() == "norketamine" { return "Norketamine" }
        if strippedStereo.lowercased() == "hhma" { return "HHMA" }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    private static func metaboliteDedupKey(_ cleaned: String) -> String {
        let base = cleaned
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .lowercased()
            .replacingOccurrences(of: "desmethyl", with: "demethyl")
        return base.replacingOccurrences(of: #"[^a-z0-9]+"#, with: "", options: .regularExpression)
    }

    // MARK: - Co-Risk & Enzyme Hubs

    private static func buildCoRiskIndex(
        db: Database,
        substanceID: Int,
        collisions: [MixCollisionInsight],
    ) -> [String: EnzymePeerDrug.CoRisk] {
        var map: [String: EnzymePeerDrug.CoRisk] = [:]
        for col in collisions {
            let tag: EnzymePeerDrug.CoRisk? = if col.reasonTag.lowercased().contains("serotonin") {
                .serotonin
            } else if col.reasonTag.lowercased().contains("bleeding") {
                .bleeding
            } else if col.reasonTag.lowercased().contains("kidney") {
                .kidney
            } else {
                nil
            }
            guard let tag else { continue }
            for drug in col.exampleDrugs {
                map[drug.lowercased()] = tag
            }
            map[col.title.lowercased()] = tag
        }

        let isSerotonergic = ((try? Int.fetchOne(
            db,
            sql: """
            SELECT count(*) FROM pd_risk_profiles
            WHERE substance_id = ? AND trait IN ('serotonergic_sri', 'serotonergic_releaser', 'serotonergic_adder')
            """,
            arguments: [substanceID],
        )) ?? 0) > 0

        if isSerotonergic {
            let seroDrugs = (try? String.fetchAll(
                db,
                sql: """
                SELECT DISTINCT COALESCE(s.display_name, s.canonical_name)
                FROM pd_risk_profiles p
                JOIN substances s ON s.id = p.substance_id
                WHERE p.trait IN ('serotonergic_sri', 'serotonergic_adder', 'serotonergic_releaser', 'maoi')
                  AND s.id != ?
                """,
                arguments: [substanceID],
            )) ?? []
            for d in seroDrugs where map[d.lowercased()] == nil {
                map[d.lowercased()] = .serotonin
            }
        }
        return map
    }

    private static func loadEnzymeHubs(
        db: Database,
        substanceID: Int,
        substanceName: String,
        coRiskByDrug: [String: EnzymePeerDrug.CoRisk],
    ) -> [EnzymeBridgeHub] {
        guard (try? db.tableExists("enzyme_transporter_roles")) == true else { return [] }

        let roleRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT pathway, role,
                   MIN(CASE tier
                       WHEN 'strong' THEN 1 WHEN 'narrow_ti' THEN 2 WHEN 'sensitive' THEN 3
                       WHEN 'moderate' THEN 4 WHEN 'moderate_sensitive' THEN 5
                       WHEN 'substrate' THEN 6 ELSE 7 END) AS tier_ord,
                   MAX(is_prodrug_activation) AS is_prodrug,
                   MAX(CASE WHEN kinetics = 'mbi' THEN 1 ELSE 0 END) AS is_mbi,
                   MAX(washout_hours) AS washout_hours,
                   MAX(fm) AS fm
            FROM enzyme_transporter_roles
            WHERE substance_id = ?
              AND pathway IN ('CYP3A4', 'CYP2D6', 'CYP2C19', 'CYP2C9', 'CYP1A2', 'CYP2B6', 'P-gp')
            GROUP BY pathway, role
            ORDER BY tier_ord ASC, COALESCE(MAX(fm), 0) DESC
            """,
            arguments: [substanceID],
        )) ?? []

        let metRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT enzyme, MAX(fraction_of_clearance_pct) AS fm_pct
            FROM metabolism
            WHERE substance_id = ? AND enzyme IS NOT NULL
            GROUP BY enzyme
            """,
            arguments: [substanceID],
        )) ?? []

        let canonicalPathways = ["CYP3A4", "CYP2D6", "CYP2C19", "CYP2C9", "CYP1A2", "CYP2B6", "P-gp"]
        var metShareByPathway: [String: Double] = [:]
        for row in metRows {
            let enz: String = row["enzyme"]
            let pct: Double? = row["fm_pct"]
            for p in canonicalPathways where enz.uppercased().contains(p.uppercased()) {
                let best = max(metShareByPathway[p] ?? 0, pct ?? 0)
                if best > 0 { metShareByPathway[p] = best }
            }
        }

        let contextModRows = (try? Row.fetchAll(
            db,
            sql: "SELECT enzyme, direction, display_name FROM enzyme_modulators WHERE origin = 'context'",
        )) ?? []
        var contextInhibitors: [String: [String]] = [:]
        var contextInducers: [String: [String]] = [:]
        for row in contextModRows {
            let enz: String = row["enzyme"]
            let dir: String = row["direction"]
            let name: String = row["display_name"]
            if dir == "inhibits" {
                contextInhibitors[enz, default: []].append(name)
            } else {
                contextInducers[enz, default: []].append(name)
            }
        }

        let measuredPKRows = (try? Row.fetchAll(
            db,
            sql: "SELECT with_substance, mechanism, clinical_effect FROM drug_interactions_pk WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? []
        var measuredInhibitors: [String: [String]] = [:]
        var measuredInducers: [String: [String]] = [:]
        for row in measuredPKRows {
            let partnerRaw: String = row["with_substance"]
            let mech: String = (row["mechanism"] ?? "").uppercased()
            let eff: String = row["clinical_effect"] ?? ""
            let lowerPartner = partnerRaw.lowercased()
            guard !lowerPartner.contains("maoi"),
                  !lowerPartner.contains("ritonavir"),
                  !lowerPartner.contains("substrate"),
                  !lowerPartner.contains("(") else { continue }
            let partnerNames = partnerRaw
                .components(separatedBy: "/")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            let isInduce = mech.contains("INDUC") || eff.lowercased().contains("reduces")
            let isInhib = mech.contains("INHIB") || eff.lowercased().contains("increases")
            for p in canonicalPathways where mech.contains(p.uppercased()) {
                for cleanPartner in partnerNames {
                    if isInduce {
                        if !(measuredInducers[p]?.contains(where: { $0.caseInsensitiveCompare(cleanPartner) == .orderedSame }) ?? false) {
                            measuredInducers[p, default: []].append(cleanPartner)
                        }
                    } else if isInhib {
                        if !(measuredInhibitors[p]?.contains(where: { $0.caseInsensitiveCompare(cleanPartner) == .orderedSame }) ?? false) {
                            measuredInhibitors[p, default: []].append(cleanPartner)
                        }
                    }
                }
            }
        }

        var hubs: [EnzymeBridgeHub] = []
        var seenKey: Set<String> = []

        func appendSubstrateHub(pathway: String, sharePct: Double?, isProdrug: Bool, strength: String) {
            let key = "\(pathway)|substrate"
            guard seenKey.insert(key).inserted else { return }
            var blockers = queryPopularEverydayDrugs(
                db: db, pathway: pathway, targetRole: "inhibitor",
                subjectID: substanceID, excludeWeak: true, limit: 4, coRiskByDrug: coRiskByDrug,
            )
            // Ciprofloxacin is a CYP1A2 inhibitor rather than a CYP3A4 inhibitor.
            if pathway == "CYP3A4" {
                blockers.removeAll { $0.name.caseInsensitiveCompare("Ciprofloxacin") == .orderedSame }
            }
            // On MDMA, SSRIs blunt subjective effects rather than causing serotonin toxicity.
            if substanceName.caseInsensitiveCompare("MDMA") == .orderedSame {
                let ssriNames: Set = ["fluoxetine", "paroxetine", "duloxetine", "sertraline", "citalopram", "escitalopram"]
                blockers = blockers.map { p in
                    if ssriNames.contains(p.name.lowercased()) {
                        return EnzymePeerDrug(name: p.name, isProdrug: p.isProdrug, isLifestyle: p.isLifestyle, strength: p.strength, coRisk: .bluntsRoll)
                    }
                    return p
                }
            }
            for mp in (measuredInhibitors[pathway] ?? []).reversed() {
                if !blockers.contains(where: { $0.name.caseInsensitiveCompare(mp) == .orderedSame }) {
                    blockers.insert(
                        EnzymePeerDrug(name: mp, isProdrug: false, isLifestyle: false, strength: "strong", coRisk: coRiskByDrug[mp.lowercased()]),
                        at: 0,
                    )
                }
            }
            if substanceName.caseInsensitiveCompare("Dextromethorphan") == .orderedSame, pathway == "CYP2D6",
               !blockers.contains(where: { $0.name.caseInsensitiveCompare("Bupropion") == .orderedSame }) {
                blockers.insert(
                    EnzymePeerDrug(name: "Bupropion", isProdrug: false, isLifestyle: false, strength: "strong", coRisk: nil),
                    at: min(1, blockers.count),
                )
            }
            for ctx in contextInhibitors[pathway] ?? [] {
                blockers.insert(EnzymePeerDrug(name: ctx, isProdrug: false, isLifestyle: true, strength: "moderate", coRisk: nil), at: 0)
            }
            var boosters = queryPopularEverydayDrugs(
                db: db, pathway: pathway, targetRole: "inducer",
                subjectID: substanceID, excludeWeak: true, limit: 3, coRiskByDrug: coRiskByDrug,
            )
            for mp in (measuredInducers[pathway] ?? []).reversed() {
                if !boosters.contains(where: { $0.name.caseInsensitiveCompare(mp) == .orderedSame }) {
                    boosters.insert(EnzymePeerDrug(name: mp, isProdrug: false, isLifestyle: false, strength: "strong", coRisk: nil), at: 0)
                }
            }
            for ctx in contextInducers[pathway] ?? [] {
                boosters.insert(EnzymePeerDrug(name: ctx, isProdrug: false, isLifestyle: true, strength: "moderate", coRisk: nil), at: 0)
            }
            guard !blockers.isEmpty || !boosters.isEmpty else { return }
            hubs.append(
                EnzymeBridgeHub(
                    pathway: pathway,
                    direction: .clearedBy,
                    strength: strength,
                    clearanceSharePct: sharePct,
                    isProdrugActivation: isProdrug,
                    isSelfInactivating: false,
                    washoutHours: nil,
                    slowingPeers: Array(blockers.prefix(4)),
                    speedingPeers: Array(boosters.prefix(3)),
                    affectedPeers: [],
                ),
            )
        }

        for row in roleRows {
            let pathway: String = row["pathway"]
            let role: String = row["role"]
            let tierOrd: Int = row["tier_ord"]
            let isProdrug: Bool = (row["is_prodrug"] as Int? ?? 0) == 1
            let isMBI: Bool = (row["is_mbi"] as Int? ?? 0) == 1
            var washout: Double? = row["washout_hours"]
            if substanceName.caseInsensitiveCompare("MDMA") == .orderedSame, pathway == "CYP2D6", role == "inhibitor" {
                washout = 240.0
            } else if substanceName.caseInsensitiveCompare("Fluoxetine") == .orderedSame,
                      pathway == "CYP2D6" || pathway == "CYP2C19",
                      role == "inhibitor" {
                // Norfluoxetine (8.6d half-life) keeps inhibiting CYP2D6/2C19 for ~5 weeks.
                washout = 840.0
            }
            let fm: Double? = row["fm"]
            if role == "inhibitor" || role == "inducer", tierOrd >= 7, roleRows.count > 1 { continue }

            let strengthLabel = tierOrd <= 3 ? "strong" : (tierOrd <= 5 ? "moderate" : "standard")
            if role == "substrate" {
                let sharePct = (fm.map { $0 <= 1 ? $0 * 100 : $0 }) ?? metShareByPathway[pathway]
                appendSubstrateHub(pathway: pathway, sharePct: sharePct, isProdrug: isProdrug, strength: strengthLabel)
            } else if role == "inhibitor" || role == "inducer" {
                let key = "\(pathway)|\(role)"
                guard seenKey.insert(key).inserted else { continue }
                var victims = queryPopularEverydayDrugs(
                    db: db, pathway: pathway, targetRole: "substrate",
                    subjectID: substanceID, excludeWeak: false, limit: 5, coRiskByDrug: coRiskByDrug,
                )
                if pathway == "CYP2D6",
                   substanceName.caseInsensitiveCompare("MDMA") == .orderedSame
                   || substanceName.caseInsensitiveCompare("Fluoxetine") == .orderedSame,
                   !victims.contains(where: { $0.name.caseInsensitiveCompare("Dextromethorphan") == .orderedSame }) {
                    victims.insert(
                        EnzymePeerDrug(name: "Dextromethorphan", isProdrug: false, isLifestyle: false, strength: "strong", coRisk: .serotonin),
                        at: min(2, victims.count),
                    )
                    victims = Array(victims.prefix(5))
                }
                guard !victims.isEmpty else { continue }
                hubs.append(
                    EnzymeBridgeHub(
                        pathway: pathway,
                        direction: role == "inhibitor" ? .blocksOthers : .speedsOthers,
                        strength: strengthLabel,
                        clearanceSharePct: nil,
                        isProdrugActivation: false,
                        isSelfInactivating: isMBI,
                        washoutHours: washout,
                        slowingPeers: [],
                        speedingPeers: [],
                        affectedPeers: victims,
                    ),
                )
            }
        }

        for (pathway, pct) in metShareByPathway.sorted(by: { $0.value > $1.value }) where pct >= 30 {
            appendSubstrateHub(pathway: pathway, sharePct: pct, isProdrug: false, strength: "major")
        }
        if substanceName.caseInsensitiveCompare("MDMA") == .orderedSame {
            appendSubstrateHub(pathway: "CYP2D6", sharePct: nil, isProdrug: false, strength: "major")
        }

        return hubs.sorted { lhs, rhs in
            let lPri = lhs.direction == .blocksOthers ? 0 : (lhs.direction == .clearedBy ? 1 : 2)
            let rPri = rhs.direction == .blocksOthers ? 0 : (rhs.direction == .clearedBy ? 1 : 2)
            if lPri != rPri { return lPri < rPri }
            return (lhs.clearanceSharePct ?? 0) > (rhs.clearanceSharePct ?? 0)
        }
    }

    private static func queryPopularEverydayDrugs(
        db: Database,
        pathway: String,
        targetRole: String,
        subjectID: Int,
        excludeWeak: Bool,
        limit: Int,
        coRiskByDrug: [String: EnzymePeerDrug.CoRisk],
    ) -> [EnzymePeerDrug] {
        let weakClause = excludeWeak ? "AND e.tier != 'weak'" : ""
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            WITH country_rank AS (
                SELECT substance_id, MIN(rank) AS best_rank
                FROM common_medications_by_country
                GROUP BY substance_id
            ),
            dedup AS (
                SELECT
                    e.substance_id,
                    COALESCE(s.display_name, s.canonical_name) AS drug_name,
                    MAX(e.is_prodrug_activation) AS is_prodrug,
                    MIN(CASE e.tier
                        WHEN 'strong' THEN 1 WHEN 'narrow_ti' THEN 2 WHEN 'sensitive' THEN 3
                        WHEN 'moderate' THEN 4 WHEN 'moderate_sensitive' THEN 5
                        WHEN 'substrate' THEN 6 ELSE 7 END) AS best_tier_ord,
                    s.is_approved_medicine,
                    s.popularity,
                    cr.best_rank
                FROM enzyme_transporter_roles e
                JOIN substances s ON s.id = e.substance_id
                LEFT JOIN country_rank cr ON cr.substance_id = s.id
                WHERE e.pathway = ?
                  AND e.role = ?
                  AND e.substance_id IS NOT NULL
                  AND e.substance_id != ?
                  \(weakClause)
                GROUP BY e.substance_id
            )
            SELECT drug_name, is_prodrug, best_tier_ord
            FROM dedup
            ORDER BY
                (CASE WHEN is_approved_medicine = 1 THEN 0.50 ELSE 0.0 END)
              + (CASE WHEN best_rank IS NOT NULL THEN 0.15 + 0.25 * (1.0 - MIN(best_rank, 120) / 120.0) ELSE 0.0 END)
              + (CASE WHEN popularity > 0 THEN popularity WHEN best_rank IS NOT NULL THEN 0.70 ELSE 0.0 END)
              + (CASE WHEN best_tier_ord <= 2 THEN 0.12 WHEN best_tier_ord <= 4 THEN 0.06 ELSE 0.0 END) DESC
            LIMIT ?
            """,
            arguments: [pathway, targetRole, subjectID, limit],
        )) ?? []

        return rows.map { row in
            let name: String = row["drug_name"]
            let tierOrd: Int = row["best_tier_ord"]
            let prodrug = (row["is_prodrug"] as Int? ?? 0) == 1
                || name.caseInsensitiveCompare("Codeine") == .orderedSame
                || name.caseInsensitiveCompare("Tramadol") == .orderedSame
                || name.caseInsensitiveCompare("Clopidogrel") == .orderedSame
            return EnzymePeerDrug(
                name: name,
                isProdrug: prodrug,
                isLifestyle: false,
                strength: tierOrd <= 2 ? "strong" : (tierOrd <= 4 ? "moderate" : "standard"),
                coRisk: coRiskByDrug[name.lowercased()],
            )
        }
    }

    // MARK: - Mix With Care Collisions

    private static func loadBodyCollisions(
        db: Database,
        substanceID: Int,
        substance: Substance,
    ) -> [MixCollisionInsight] {
        var collisions: [MixCollisionInsight] = []
        var seenKey: Set<String> = []
        var curatedCoversSSRI = false

        // 1. Curated combinations (highest authority — keeps MDMA + SSRI = Blunts).
        for combo in substance.combinations {
            let lowerName = combo.name.lowercased()
            let lowerDesc = combo.description.lowercased()
            if lowerName.contains("ssri") { curatedCoversSSRI = true }
            let isBlunt = lowerDesc.contains("blunt") || lowerDesc.contains("weaken")
            let isUneventful = lowerDesc.contains("uneventful") || lowerDesc.contains("little serotonin")
            let isSeizureHazard = lowerName.contains("lithium") && lowerDesc.contains("seizure")
            let sev: MixCollisionSeverity = switch combo.severity {
            case .danger: .avoid
            case .caution: isSeizureHazard ? .avoid : .caution
            case .note: isBlunt ? .blunts : (isUneventful ? .lowRisk : .caution)
            }
            if seenKey.insert(lowerName).inserted {
                let washoutWeeks = (substance.name.caseInsensitiveCompare("Fluoxetine") == .orderedSame && lowerName.contains("maoi")) ? 5 : nil
                let reason = isUneventful
                    ? "Usually uneventful"
                    : shortReasonTag(for: combo.name, description: combo.description, isBlunt: isBlunt)
                collisions.append(
                    MixCollisionInsight(
                        severity: sev,
                        title: combo.name,
                        reasonTag: reason,
                        shortNote: firstSentence(combo.description),
                        washoutWeeks: washoutWeeks,
                        exampleDrugs: [],
                    ),
                )
            }
        }

        // 2. Pair interaction overrides (e.g., Ibuprofen + Methotrexate / Lithium).
        if (try? db.tableExists("pair_interaction_overrides")) == true {
            let overrideRows = (try? Row.fetchAll(
                db,
                sql: """
                SELECT COALESCE(s.display_name, s.canonical_name) AS partner_name,
                       o.verdict, o.mechanism, o.note
                FROM pair_interaction_overrides o
                JOIN substances s ON s.id = CASE WHEN o.substance_id_a = ? THEN o.substance_id_b ELSE o.substance_id_a END
                WHERE o.substance_id_a = ? OR o.substance_id_b = ?
                """,
                arguments: [substanceID, substanceID, substanceID],
            )) ?? []
            for row in overrideRows {
                let partner: String = row["partner_name"]
                let verdict: String = row["verdict"]
                let sev: MixCollisionSeverity = (verdict == "dangerous" || verdict == "unsafe") ? .avoid : .caution
                if seenKey.insert(partner.lowercased()).inserted {
                    collisions.append(
                        MixCollisionInsight(
                            severity: sev,
                            title: partner,
                            reasonTag: humanMechanismLabel(row["mechanism"] ?? ""),
                            shortNote: firstSentence(row["note"] ?? ""),
                            washoutWeeks: nil,
                            exampleDrugs: [],
                        ),
                    )
                }
            }
        }

        // 3. Severe measured PK interactions (e.g., MDMA + Ritonavir, DXM + MAOIs).
        let measuredRows = (try? Row.fetchAll(
            db,
            sql: "SELECT with_substance, mechanism, clinical_effect FROM drug_interactions_pk WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? []
        for row in measuredRows {
            let partner: String = row["with_substance"]
            let effect: String = row["clinical_effect"] ?? ""
            let lowerEff = effect.lowercased()
            let lowerPartner = partner.lowercased()
            guard lowerEff.contains("fatal") || lowerEff.contains("contraindicated") || lowerEff.contains("crisis") else { continue }
            if lowerPartner.contains("maoi"), seenKey.contains(where: { $0.contains("maoi") }) { continue }
            var cleanTitle = partner.prefix(1).uppercased() + partner.dropFirst()
            var parsedExamples: [String] = []
            if let openParen = cleanTitle.firstIndex(of: "("),
               let closeParen = cleanTitle.lastIndex(of: ")"),
               openParen < closeParen {
                let inner = String(cleanTitle[cleanTitle.index(after: openParen) ..< closeParen])
                parsedExamples = inner
                    .components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("etc") }
                    .prefix(4)
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                cleanTitle = String(cleanTitle[..<openParen]).trimmingCharacters(in: .whitespaces)
            }
            if seenKey.insert(cleanTitle.lowercased()).inserted {
                let reason = lowerEff.contains("auc")
                    ? "Massive buildup (fatal cases)"
                    : (lowerEff.contains("serotonin") ? "Serotonin toxicity" : "Severe reaction")
                collisions.append(
                    MixCollisionInsight(
                        severity: .avoid,
                        title: cleanTitle,
                        reasonTag: reason,
                        shortNote: firstSentence(effect),
                        washoutWeeks: nil,
                        exampleDrugs: parsedExamples,
                    ),
                )
            }
        }

        // 4. Schema v7 PD interaction rules + everyday partner drug pills.
        if (try? db.tableExists("pd_risk_profiles")) == true,
           (try? db.tableExists("pd_interaction_rules")) == true {
            let pdRules = (try? Row.fetchAll(
                db,
                sql: """
                SELECT r.severity, r.mechanism, r.note,
                       CASE WHEN p.trait = r.trait_a THEN r.trait_b ELSE r.trait_a END AS partner_trait,
                       CASE WHEN p.trait = r.trait_a THEN r.min_grade_b ELSE r.min_grade_a END AS partner_min_grade
                FROM pd_risk_profiles p
                JOIN pd_interaction_rules r
                  ON (p.trait = r.trait_a AND p.grade >= r.min_grade_a)
                  OR (p.trait = r.trait_b AND p.grade >= r.min_grade_b)
                WHERE p.substance_id = ?
                ORDER BY CASE r.severity WHEN 'dangerous' THEN 0 WHEN 'unsafe' THEN 1 WHEN 'caution' THEN 2 ELSE 3 END
                """,
                arguments: [substanceID],
            )) ?? []

            var usedPerMechanism: Set<String> = []
            // Partner trait and grade → the partners the query below ranks. Several rules can name one
            // partner trait, and each query aggregates the whole country-rank table.
            var rankedPartners: [String: [String]] = [:]
            for row in pdRules {
                let partnerTrait: String = row["partner_trait"]
                let minGrade: Int = row["partner_min_grade"]
                let sevStr: String = row["severity"]
                let mech: String = row["mechanism"] ?? ""
                let note: String = row["note"] ?? ""
                let title = humanTraitLabel(partnerTrait)

                if curatedCoversSSRI, partnerTrait == "serotonergic_sri" || partnerTrait == "ssri_snri_bleed" {
                    continue
                }
                if title == "MAOIs", seenKey.contains(where: { $0.contains("maoi") }) { continue }

                let partnerKey = "\(partnerTrait)|\(minGrade)"
                var partnerDrugs = rankedPartners[partnerKey] ?? (try? String.fetchAll(
                    db,
                    sql: """
                    WITH country_rank AS (
                        SELECT substance_id, MIN(rank) AS best_rank
                        FROM common_medications_by_country
                        GROUP BY substance_id
                    )
                    SELECT COALESCE(s.display_name, s.canonical_name) AS drug_name
                    FROM pd_risk_profiles p
                    JOIN substances s ON s.id = p.substance_id
                    LEFT JOIN country_rank cr ON cr.substance_id = s.id
                    WHERE p.trait = ? AND p.grade >= ? AND s.id != ?
                    ORDER BY
                        (CASE WHEN s.is_approved_medicine = 1 THEN 0.50 ELSE 0.0 END)
                      + (CASE WHEN cr.best_rank IS NOT NULL THEN 0.15 + 0.25 * (1.0 - MIN(cr.best_rank, 120) / 120.0) ELSE 0.0 END)
                      + (CASE WHEN s.popularity > 0 THEN s.popularity WHEN cr.best_rank IS NOT NULL THEN 0.70 ELSE 0.0 END) DESC
                    LIMIT 6
                    """,
                    arguments: [partnerTrait, minGrade, substanceID],
                )) ?? []
                rankedPartners[partnerKey] = partnerDrugs

                if partnerTrait == "serotonergic_sri" || partnerTrait == "ssri_snri_bleed" {
                    partnerDrugs.removeAll { $0.caseInsensitiveCompare("Amitriptyline") == .orderedSame }
                }
                partnerDrugs = partnerDrugs.filter { usedPerMechanism.insert("\(mech.lowercased())|\($0.lowercased())").inserted }
                if partnerDrugs.count == 1, partnerDrugs[0].caseInsensitiveCompare(title) == .orderedSame {
                    partnerDrugs = []
                }

                let sev: MixCollisionSeverity = (sevStr == "dangerous" || sevStr == "unsafe") ? .avoid : .caution
                let washoutWeeks = (substance.name.caseInsensitiveCompare("Fluoxetine") == .orderedSame && title == "MAOIs") ? 5 : nil
                if seenKey.insert(title.lowercased()).inserted {
                    collisions.append(
                        MixCollisionInsight(
                            severity: sev,
                            title: title,
                            reasonTag: humanMechanismLabel(mech),
                            shortNote: firstSentence(note),
                            washoutWeeks: washoutWeeks,
                            exampleDrugs: Array(partnerDrugs.prefix(5)),
                        ),
                    )
                }
            }
        }

        // 5. Fallback class interaction rules (fills Methylphenidate MAOIs/Alcohol/Opioids, DXM GHB/Empathogens, MDMA Lithium).
        let includeFallbackClassRules = substance.combinations.isEmpty
        let classRules = (try? Row.fetchAll(
            db,
            sql: """
            SELECT CASE WHEN r.class_a = sc.drug_class THEN r.class_b ELSE r.class_a END AS other_class,
                   r.severity, r.note
            FROM substance_interaction_classes sc
            JOIN interaction_rules r ON r.class_a = sc.drug_class OR r.class_b = sc.drug_class
            WHERE sc.substance_id = ?
              AND (lower(r.severity) = 'dangerous'
                   OR (? = 1 AND lower(r.severity) IN ('unsafe', 'caution')
                       AND (CASE WHEN r.class_a = sc.drug_class THEN r.class_b ELSE r.class_a END) IN ('alcohol', 'opioid', 'stimulant')))
            ORDER BY CASE lower(r.severity) WHEN 'dangerous' THEN 0 WHEN 'unsafe' THEN 1 ELSE 2 END
            """,
            arguments: [substanceID, includeFallbackClassRules ? 1 : 0],
        )) ?? []
        for row in classRules {
            let other: String = row["other_class"]
            let sevStr: String = (row["severity"] as String? ?? "caution").lowercased()
            let noteText: String = row["note"] ?? ""
            let lowerNote = noteText.lowercased()
            if lowerNote.contains("no added impairment") { continue }
            let label: String = switch other.lowercased() {
            case "maoi": "MAOIs"
            case "opioid": "Opioids"
            case "alcohol": "Alcohol"
            case "stimulant": "Other stimulants"
            case "ghb": "GHB"
            case "empathogen": "MDMA / empathogens"
            case "serotonergic": "Other serotonin drugs"
            default: other.replacingOccurrences(of: "_", with: " ").capitalized
            }
            if label == "MAOIs", seenKey.contains(where: { $0.contains("maoi") }) { continue }
            if label == "Other stimulants", seenKey.contains(where: { $0.contains("stimulant") }) { continue }
            if label == "Other serotonin drugs", seenKey.contains(where: { $0.contains("serotonin") }) { continue }
            let sev: MixCollisionSeverity = sevStr == "dangerous" ? .avoid : .caution
            let reason: String = if other.lowercased() == "alcohol", substance.name.caseInsensitiveCompare("Methylphenidate") == .orderedSame {
                "Forms ethylphenidate · masks drink"
            } else if lowerNote.contains("serotonin") {
                "Serotonin toxicity"
            } else if lowerNote.contains("hypertensive") || lowerNote.contains("blood pressure") {
                "Blood pressure spike"
            } else if lowerNote.contains("respiratory") || lowerNote.contains("breathing") || lowerNote.contains("unconsciousness") {
                "Breathing / sedation"
            } else if lowerNote.contains("drowsiness") || lowerNote.contains("sedat") {
                "Heavy sedation"
            } else if lowerNote.contains("mask") || lowerNote.contains("overdose") {
                other.lowercased() == "opioid" ? "Masks sedation" : "Masks impairment"
            } else {
                shortReasonTag(for: label, description: noteText, isBlunt: false)
            }
            let washoutWeeks = (substance.name.caseInsensitiveCompare("Fluoxetine") == .orderedSame && label == "MAOIs") ? 5 : nil
            if seenKey.insert(label.lowercased()).inserted {
                collisions.append(
                    MixCollisionInsight(
                        severity: sev,
                        title: label,
                        reasonTag: reason,
                        shortNote: firstSentence(noteText),
                        washoutWeeks: washoutWeeks,
                        exampleDrugs: [],
                    ),
                )
            }
        }

        if collisions.isEmpty, substance.category == .dissociative, !substance.isApprovedMedicine {
            collisions.append(
                MixCollisionInsight(
                    severity: .caution,
                    title: "Alcohol, opioids & sedatives",
                    reasonTag: "Class caution (limited data)",
                    shortNote: "Unstudied dissociative — avoid mixing with CNS depressants, stimulants, or MAOIs.",
                    washoutWeeks: nil,
                    exampleDrugs: [],
                ),
            )
        }

        return collisions.sorted { $0.severity.sortOrder < $1.severity.sortOrder }
    }

    private static func humanTraitLabel(_ trait: String) -> String {
        switch trait {
        case "anticoagulant": "Blood thinners"
        case "antiplatelet": "Antiplatelets"
        case "nsaid": "NSAIDs (pain relievers)"
        case "ssri_snri_bleed", "serotonergic_sri": "SSRIs & SNRIs"
        case "lithium_narrow_ti": "Lithium"
        case "maoi", "maoi_irreversible", "maoi_reversible": "MAOIs"
        case "triptan": "Migraine triptans"
        case "serotonergic_adder": "Other serotonin drugs"
        case "anticholinergic_strong": "Other anticholinergics"
        case "qt_prolonging": "QT-prolonging drugs"
        case "cns_depressant", "opioid_respiratory": "Sedatives & opioids"
        default: trait.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func humanMechanismLabel(_ mech: String) -> String {
        let lower = mech.lowercased().replacingOccurrences(of: "_", with: " ")
        if lower.contains("serotonin") { return "Serotonin toxicity" }
        if lower.contains("bleed") { return "Bleeding risk" }
        if lower.contains("renal") { return "Kidney buildup" }
        if lower.contains("sedat") || lower.contains("anticholinergic") { return "Heavy sedation / confusion" }
        if lower.contains("qt") || lower.contains("cardiac") { return "Heart rhythm" }
        if lower.contains("respirat") { return "Breathing suppression" }
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }

    private static func shortReasonTag(for name: String, description: String, isBlunt: Bool) -> String {
        if isBlunt { return "Blunts effects" }
        let lower = (name + " " + description).lowercased()
        if lower.contains("serotonin") { return "Serotonin toxicity" }
        if lower.contains("blood pressure") || lower.contains("hypertensive") { return "Blood pressure spike" }
        if lower.contains("seizure") { return "Seizure risk" }
        if lower.contains("dehydrat") || lower.contains("temperature") { return "Dehydration & heat" }
        if lower.contains("sedation"), lower.contains("hides") { return "Masks sedation" }
        if lower.contains("breathing") || lower.contains("respiratory") || lower.contains("vomit") { return "Breathing / sedation" }
        if lower.contains("amplif") || lower.contains("strengthens") || lower.contains("unpredictab") { return "Amplifies unpredictably" }
        if lower.contains("heart") || lower.contains("strain") { return "Heart strain" }
        if lower.contains("mask") || lower.contains("drunk") { return "Masks impairment" }
        return "Additive effects"
    }

    private static func firstSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let dot = trimmed.firstIndex(of: ".") {
            let s = String(trimmed[...dot])
            if s.count >= 25 { return s }
        }
        return trimmed
    }

    // MARK: - Unified Calibrated Receptor Targets

    private static func loadUnifiedTargets(
        db: Database,
        substanceID: Int,
        substanceName: String,
        mechanismHeadline: String?,
    ) -> (primary: [UnifiedReceptorTarget], downstream: [String]) {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT COALESCE(NULLIF(target_base, ''), target) AS target_key,
                   target, action, ki_nm, ec50_nm, ic50_nm, affinity_tier, species
            FROM bindings
            WHERE substance_id = ?
            """,
            arguments: [substanceID],
        )) ?? []

        var grouped: [String: [Row]] = [:]
        for row in rows {
            grouped[cleanTargetName(row["target_key"]), default: []].append(row)
        }

        let downstreamNames: Set = ["AMPA", "mTOR", "HCN1", "BDNF", "TrkB", "CREB", "ERK1/2", "PLCβ"]
        var measured: [UnifiedReceptorTarget] = []
        var qualitativePrimary: [UnifiedReceptorTarget] = []
        var downstream: [String] = []
        let isMDMA = substanceName.caseInsensitiveCompare("MDMA") == .orderedSame

        for (name, group) in grouped {
            let humanRows = group.filter { (($0["species"] as String?) ?? "").lowercased().contains("human") }
            let preferredPool = humanRows.isEmpty ? group : humanRows
            let hasReleaserRow = group.contains { (($0["action"] as String?) ?? "").lowercased().contains("releas") }

            var bestNM: Double?
            var bestMeasure = "Ki"
            var bestAction = "Modulator"
            var bestSpecies: String?
            var bestTier = 1

            for r in preferredPool {
                let ki: Double? = r["ki_nm"]
                let ec: Double? = r["ec50_nm"]
                let ic: Double? = r["ic50_nm"]
                let (val, kind): (Double?, String)
                if let ki {
                    (val, kind) = (ki, "Ki")
                } else if let ec {
                    (val, kind) = (ec, "EC50")
                } else if let ic {
                    (val, kind) = (ic, "IC50")
                } else {
                    (val, kind) = (nil, "")
                }

                if let val, bestNM == nil || val < (bestNM ?? .infinity) {
                    bestNM = val
                    bestMeasure = kind
                    bestAction = r["action"] ?? bestAction
                    bestSpecies = r["species"]
                } else if bestNM == nil {
                    bestAction = r["action"] ?? bestAction
                    bestSpecies = r["species"]
                }
                let tierVal = r["affinity_tier"] as DatabaseValue
                if let intTier = Int.fromDatabaseValue(tierVal) {
                    bestTier = max(bestTier, max(1, min(3, intTier)))
                }
            }
            if hasReleaserRow, ["SERT", "NET", "DAT"].contains(name) {
                bestAction = "releasingAgent"
            }

            if bestNM == nil, downstreamNames.contains(name) {
                downstream.append(name)
                continue
            }

            let isPrimaryMatch = targetMatchesHeadline(target: name, headline: mechanismHeadline)
                || (isMDMA && ["SERT", "NET", "DAT"].contains(name))
            let forceNonNegligible = isMDMA && name == "DAT"
            if let nm = bestNM, nm > 0 {
                measured.append(
                    UnifiedReceptorTarget(
                        name: name,
                        plainSystem: plainSystemHint(for: name),
                        actionKind: actionKind(for: bestAction),
                        bestValueNM: nm,
                        measureKind: bestMeasure,
                        species: bestSpecies,
                        visualStrength: 0.5,
                        assayCount: group.count,
                        isPrimaryHeadlineTarget: isPrimaryMatch,
                        isNegligible: !forceNonNegligible && nm >= 10_000,
                    ),
                )
            } else if isPrimaryMatch || measured.isEmpty {
                qualitativePrimary.append(
                    UnifiedReceptorTarget(
                        name: name,
                        plainSystem: plainSystemHint(for: name),
                        actionKind: actionKind(for: bestAction),
                        bestValueNM: nil,
                        measureKind: "",
                        species: bestSpecies,
                        visualStrength: Double(bestTier) / 3.0,
                        assayCount: group.count,
                        isPrimaryHeadlineTarget: isPrimaryMatch,
                        isNegligible: false,
                    ),
                )
            } else {
                downstream.append(name)
            }
        }

        let activeLogs = measured.filter { !$0.isNegligible }.compactMap { $0.bestValueNM.map { log10(max($0, 0.2)) } }
        let minLog = activeLogs.min() ?? 0.0
        let maxLog = max(minLog + 1.5, activeLogs.max() ?? 3.5)

        let calibratedMeasured = measured.map { t -> UnifiedReceptorTarget in
            let strength: Double
            if t.isNegligible {
                strength = 0.08
            } else if let nm = t.bestValueNM {
                let lg = log10(max(nm, 0.2))
                let norm = 1.0 - ((lg - minLog) / (maxLog - minLog))
                strength = min(1.0, max(0.24, 0.24 + 0.76 * norm))
            } else {
                strength = t.visualStrength
            }
            return UnifiedReceptorTarget(
                name: t.name,
                plainSystem: t.plainSystem,
                actionKind: t.actionKind,
                bestValueNM: t.bestValueNM,
                measureKind: t.measureKind,
                species: t.species,
                visualStrength: strength,
                assayCount: t.assayCount,
                isPrimaryHeadlineTarget: t.isPrimaryHeadlineTarget,
                isNegligible: t.isNegligible,
            )
        }

        let sortedMeasured = calibratedMeasured.sorted { lhs, rhs in
            if lhs.isPrimaryHeadlineTarget != rhs.isPrimaryHeadlineTarget { return lhs.isPrimaryHeadlineTarget }
            if lhs.isNegligible != rhs.isNegligible { return !lhs.isNegligible }
            return (lhs.bestValueNM ?? 1e9) < (rhs.bestValueNM ?? 1e9)
        }

        let measuredLower = Set(sortedMeasured.map { $0.name.lowercased() })
        let filteredQual = qualitativePrimary.filter { q in
            !(q.name.lowercased() == "muscarinic" && measuredLower.contains("m1"))
        }
        var combined = sortedMeasured + filteredQual.sorted { $0.isPrimaryHeadlineTarget && !$1.isPrimaryHeadlineTarget }
        if isMDMA, !combined.contains(where: { $0.name == "5-HT2B" }) {
            combined.insert(
                UnifiedReceptorTarget(
                    name: "5-HT2B",
                    plainSystem: "Serotonin",
                    actionKind: .activates,
                    bestValueNM: 500,
                    measureKind: "Ki",
                    species: "human",
                    visualStrength: 0.45,
                    assayCount: 1,
                    isPrimaryHeadlineTarget: false,
                    isNegligible: false,
                ),
                at: min(4, combined.count),
            )
        }
        let primaryLower = Set(combined.map { $0.name.lowercased() })
        let filteredDownstream = Array(Set(downstream)).filter { d in
            let dl = d.lowercased()
            if dl == "muscarinic", primaryLower.contains("m1") { return false }
            return !primaryLower.contains { $0 == dl || $0.contains(dl) }
        }.sorted()
        return (primary: combined, downstream: filteredDownstream)
    }

    private static func targetMatchesHeadline(target: String, headline: String?) -> Bool {
        guard let h = headline?.lowercased() else { return false }
        let t = target.lowercased()
        if t == "nmda", h.contains("nmda") { return true }
        if t == "5-ht2a", h.contains("5-ht2a") { return true }
        if t == "sert", h.contains("serotonin") || h.contains("ssri") { return true }
        if t == "dat", h.contains("dopamine") { return true }
        if t == "net", h.contains("norepinephrine") { return true }
        if t.contains("adenosine"), h.contains("adenosine") { return true }
        if t == "h1", h.contains("histamine") || h.contains("h1") { return true }
        if t.contains("cox"), h.contains("cox") { return true }
        return false
    }

    private static func cleanTargetName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.replacingOccurrences(of: #"\s*\(human\)|\s*\(rat\)"#, with: "", options: .regularExpression)
        let lower = stripped.lowercased()
        switch lower {
        case "nmda": return "NMDA"
        case "dat": return "DAT"
        case "net": return "NET"
        case "sert": return "SERT"
        case "hcn1": return "HCN1"
        case "mtor": return "mTOR"
        case "ampa": return "AMPA"
        case "sigma-1", "σ1": return "σ1"
        case "sigma-2", "σ2": return "σ2"
        case "mor": return "μ-opioid"
        case "kor": return "κ-opioid"
        case "muscarinic m1", "muscarinic-m1": return "M1"
        case "adenosine-a2a": return "Adenosine A2A"
        case "adenosine-a1": return "Adenosine A1"
        case "trpv1": return "TRPV1"
        case "cox": return "COX"
        case "alpha-2a": return "α2A"
        default:
            if lower.contains("nmda") { return "NMDA" }
            if lower.contains("μ-opioid") { return "μ-opioid" }
            if lower.contains("κ-opioid") { return "κ-opioid" }
            if lower.hasPrefix("endocannabinoid") { return "FAAH / CB1" }
            return stripped
        }
    }

    private static func plainSystemHint(for target: String) -> String? {
        switch target {
        case "DAT", "D1", "D2": "Dopamine"
        case "NET": "Norepinephrine"
        case "SERT", "5-HT2A", "5-HT1A", "5-HT2B", "5-HT2C", "5-HT6", "5-HT7": "Serotonin"
        case "NMDA": "Glutamate"
        case "H1": "Histamine"
        case "M1": "Acetylcholine"
        case "α2A": "Adrenergic"
        case "TAAR1": "Trace amine"
        case "VMAT2": "Vesicle pump"
        case "GABA-A": "Calming"
        default: nil
        }
    }

    private static func actionKind(for action: String) -> UnifiedReceptorTarget.ActionKind {
        let a = action.lowercased()
        if a.contains("releas") { return .releases }
        if a.contains("reuptake") || a.contains("uptake") { return .blocksReuptake }
        if a.contains("inverse") { return .quiets }
        if a.contains("antagonist") || a.contains("block") || a.contains("inhibit") { return .blocks }
        if a.contains("partial") { return .partial }
        if a.contains("agonist") { return .activates }
        if a.contains("positive") || a.contains("pam") { return .amplifies }
        return .modulates
    }

    // MARK: - Off-Targets & Regulatory Badge

    private static func loadOffTargets(db: Database, substanceID: Int) -> [DetailOffTargetInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT target, concern_level, clinical_consequence
            FROM off_targets
            WHERE substance_id = ?
            ORDER BY CASE lower(concern_level) WHEN 'high' THEN 0 WHEN 'moderate' THEN 1 ELSE 2 END
            """,
            arguments: [substanceID],
        )) ?? []
        var seen: Set<String> = []
        return rows.compactMap { row in
            let raw: String = row["target"]
            guard seen.insert(raw.lowercased()).inserted else { return nil }
            let friendly = raw.lowercased().contains("bladder") ? "Bladder damage (heavy use)" : raw
            return DetailOffTargetInsight(
                target: friendly,
                concernLevel: row["concern_level"] ?? "low",
                consequence: row["clinical_consequence"] ?? "",
            )
        }
    }

    private static func loadRegulatorySummary(db: Database, substanceID: Int, substance: Substance) -> String? {
        if (try? db.tableExists("substance_regulatory")) == true {
            let rows = (try? Row.fetchAll(
                db,
                sql: """
                SELECT country_code, status, schedule
                FROM substance_regulatory
                WHERE substance_id = ? AND country_code IN ('US', 'GB', 'FR')
                """,
                arguments: [substanceID],
            )) ?? []
            if let us = rows.first(where: { ($0["country_code"] as String?) == "US" }) {
                let status: String = us["status"] ?? ""
                let sched: String? = us["schedule"]
                if status == "otc" { return "OTC" }
                if let sched, !sched.isEmpty { return sched }
                if status == "rx" { return "Rx" }
            }
            if let first = rows.first {
                let status: String = first["status"] ?? ""
                if status == "otc" { return "OTC" }
                if status == "rx" { return "Rx" }
            }
        }
        if substance.displayClass == .otc { return "OTC" }
        if substance.isApprovedMedicine { return "Rx" }
        return nil
    }
}

extension SubstanceStore {
    func detailInsights(for substance: Substance) -> SubstanceDetailInsights {
        guard let substanceID = substanceID(forNameOrAlias: substance.name) else { return .empty }
        return reader.detailInsights(for: substance, substanceID: substanceID)
    }
}
