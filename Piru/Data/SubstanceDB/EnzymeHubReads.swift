import Foundation
import GRDB

/// The enzyme and transporter hubs of a detail page, with each peer drug's co-risk (serotonin,
/// bleeding, kidney) taken from the page's own collisions.
enum EnzymeHubReads {
    static func buildCoRiskIndex(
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

    static func loadEnzymeHubs(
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
}
