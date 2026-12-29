import Foundation
import GRDB

/// A substance's metabolites for its detail page, deduplicated across naming variants.
enum DetailMetaboliteReads {
    static func loadMetabolites(db: Database, substanceID: Int) -> [DetailMetaboliteInsight] {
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
}
