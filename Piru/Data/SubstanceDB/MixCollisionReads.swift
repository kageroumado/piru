import Foundation
import GRDB

/// The "mix with care" collisions of a detail page: each body system two drugs load together,
/// with its plain reason and example drugs.
enum MixCollisionReads {
    static func loadBodyCollisions(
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

    /// A period inside a number ("0.4 mg/L") does not end the sentence.
    static func firstSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let end = trimmed.indices.first { index in
            guard trimmed[index] == "." else { return false }
            let next = trimmed.index(after: index)
            return next == trimmed.endIndex || trimmed[next].isWhitespace
        }
        if let end {
            let s = String(trimmed[...end])
            if s.count >= 25 { return s }
        }
        return trimmed
    }
}
