import Foundation
import GRDB

/// The receptor targets of a detail page, calibrated against the mechanism headline, plus the
/// off-targets worth a warning.
enum ReceptorTargetReads {
    static func loadUnifiedTargets(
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

    static func loadOffTargets(db: Database, substanceID: Int) -> [DetailOffTargetInsight] {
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
}
