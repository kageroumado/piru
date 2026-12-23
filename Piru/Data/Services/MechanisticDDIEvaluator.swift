import Foundation

/// Deterministic clinical drug-drug interaction evaluator over the four Schema v7
/// mechanistic tables (`pair_interaction_overrides`, `enzyme_transporter_roles`,
/// `pd_risk_profiles`, and `pd_interaction_rules`).
///
/// Evaluation order mirrors the clinical gold-standard reference in
/// `pipeline/build/tests/test_open_pharma_v7.py`:
///   1. Explicit pair overrides (`pair_interaction_overrides`) win unconditionally,
///      including `suppress` controls that silence false-positive class/PK/PD alerts.
///   2. Mechanistic PK (`enzyme_transporter_roles`) evaluates both directions
///      (`A perpetrator → B victim` and `B perpetrator → A victim`) across CYPs,
///      transporters, UGTs, and MAOs with FDA ICH M12 severity tiers, NTI elevation,
///      and prodrug bioactivation polarity (`efficacyLoss` vs `toxicity`).
///   3. Mechanistic PD (`pd_risk_profiles` ⋈ `pd_interaction_rules`) joins risk
///      traits on both sides against thresholded trait-pair rules.
nonisolated enum MechanisticDDIEvaluator {
    struct Finding: Equatable, Sendable {
        let severity: InteractionSeverity
        let mechanism: InteractionMechanism
        let ruleKey: String
        let description: String
        let isPersistent: Bool
        let isOverride: Bool
    }

    enum Outcome: Equatable, Sendable {
        case none
        case suppressed(note: String)
        case findings([Finding])

        var worstSeverity: InteractionSeverity? {
            guard case let .findings(list) = self else { return nil }
            return list.map(\.severity).max()
        }

        var mechanisms: Set<InteractionMechanism> {
            guard case let .findings(list) = self else { return [] }
            return Set(list.map(\.mechanism))
        }

        var isSuppressed: Bool {
            if case .suppressed = self { return true }
            return false
        }
    }

    /// Evaluate a pair and separate explicit overrides, PD rules, and PK rules so
    /// ``InteractionChecker`` can layer them cleanly alongside Piru's localized
    /// `interaction_rules` without overturning curated adjudications (e.g.
    /// MDMA + SSRI blunting or PDE5 + nitrate localized copy).
    struct LayeredOutcome: Equatable, Sendable {
        let suppressed: Bool
        let overrideFinding: Finding?
        let bestPKFinding: Finding?
        let bestPDFinding: Finding?
    }

    static func evaluateLayered(
        substanceIDA: Int64,
        nameA: String,
        substanceIDB: Int64,
        nameB: String,
        tables: MechanisticDDITables,
    ) -> LayeredOutcome {
        switch evaluate(
            substanceIDA: substanceIDA,
            nameA: nameA,
            substanceIDB: substanceIDB,
            nameB: nameB,
            tables: tables,
        ) {
        case .none:
            return LayeredOutcome(suppressed: false, overrideFinding: nil, bestPKFinding: nil, bestPDFinding: nil)
        case .suppressed:
            return LayeredOutcome(suppressed: true, overrideFinding: nil, bestPKFinding: nil, bestPDFinding: nil)
        case let .findings(list):
            if let ov = list.first(where: \.isOverride) {
                return LayeredOutcome(suppressed: false, overrideFinding: ov, bestPKFinding: nil, bestPDFinding: nil)
            }
            let bestPK = list.filter { $0.ruleKey.hasPrefix("pk:") }.max { $0.severity < $1.severity }
            let bestPD = list.filter { $0.ruleKey.hasPrefix("pd:") }.max { $0.severity < $1.severity }
            return LayeredOutcome(suppressed: false, overrideFinding: nil, bestPKFinding: bestPK, bestPDFinding: bestPD)
        }
    }

    /// Map a Schema v7 mechanism token to ``InteractionMechanism``.
    static func mechanism(from raw: String) -> InteractionMechanism {
        switch raw {
        case "respiratoryDepression": .respiratoryDepression
        case "serotoninToxicity": .serotoninToxicity
        case "cardiovascular": .cardiovascular
        case "seizure": .seizure
        case "sedation": .sedation
        case "bleeding": .bleeding
        case "renal": .renal
        case "absorption": .absorption
        case "myopathy": .myopathy
        case "efficacyLoss": .efficacyLoss
        case "toxicity": .enzymeMetabolic
        default: .generic
        }
    }

    /// Evaluate a canonical `(substanceIDA, substanceIDB)` pair against loaded v7 tables.
    static func evaluate(
        substanceIDA: Int64,
        nameA: String,
        substanceIDB: Int64,
        nameB: String,
        tables: MechanisticDDITables,
    ) -> Outcome {
        guard substanceIDA != substanceIDB, !tables.isEmpty else { return .none }
        let pair = SubstanceIDPair(substanceIDA, substanceIDB)

        // 1. Explicit pair override wins (either suppress or clinical verdict).
        if let override = tables.overridesByPair[pair] {
            if override.verdict == .suppress {
                return .suppressed(note: override.note)
            }
            let severity: InteractionSeverity = switch override.verdict {
            case .dangerous: .dangerous
            case .unsafe: .unsafe
            case .caution, .suppress: .caution
            }
            return .findings([
                Finding(
                    severity: severity,
                    mechanism: mechanism(from: override.mechanism),
                    ruleKey: "override:\(pair.lower)|\(pair.upper)",
                    description: override.note,
                    isPersistent: true,
                    isOverride: true,
                ),
            ])
        }

        var findings: [Finding] = []

        // 2. Mechanistic PK evaluation (both directions).
        let rolesA = tables.rolesBySubstanceID[substanceIDA] ?? []
        let rolesB = tables.rolesBySubstanceID[substanceIDB] ?? []

        let directions: [([EnzymeTransporterRole], String, [EnzymeTransporterRole], String)] = [
            (rolesA, nameA, rolesB, nameB),
            (rolesB, nameB, rolesA, nameA),
        ]
        for (perpRoles, perpName, vicRoles, vicName) in directions {
            for perp in perpRoles where perp.role == .inhibitor || perp.role == .inducer {
                for vic in vicRoles where vic.role == .substrate && vic.pathway == perp.pathway {
                    guard let severity = pkSeverity(perpetrator: perp.tier, victim: vic.tier) else { continue }
                    let isEfficacyLoss: Bool = if vic.isProdrugActivation {
                        perp.role == .inhibitor
                    } else {
                        perp.role == .inducer
                    }
                    let mech: InteractionMechanism = isEfficacyLoss ? .efficacyLoss : .enzymeMetabolic
                    let persistent = perp.role == .inducer
                        || perp.kinetics == "mbi"
                        || (perp.washoutHours ?? 0) >= 24
                    let description = pkDescription(
                        perpetratorName: perpName,
                        perpetrator: perp,
                        victimName: vicName,
                        victim: vic,
                        isEfficacyLoss: isEfficacyLoss,
                    )
                    findings.append(Finding(
                        severity: severity,
                        mechanism: mech,
                        ruleKey: "pk:\(perp.entityKey)|\(vic.entityKey)|\(perp.pathway)",
                        description: description,
                        isPersistent: persistent,
                        isOverride: false,
                    ))
                }
            }
        }

        // 3. Mechanistic PD evaluation.
        let traitsA = tables.pdProfilesBySubstanceID[substanceIDA] ?? [:]
        let traitsB = tables.pdProfilesBySubstanceID[substanceIDB] ?? [:]
        if !traitsA.isEmpty, !traitsB.isEmpty {
            for rule in tables.pdRules {
                let hitFwd = (traitsA[rule.traitA] ?? 0) >= rule.minGradeA
                    && (traitsB[rule.traitB] ?? 0) >= rule.minGradeB
                let hitRev = (traitsB[rule.traitA] ?? 0) >= rule.minGradeA
                    && (traitsA[rule.traitB] ?? 0) >= rule.minGradeB
                if hitFwd || hitRev {
                    findings.append(Finding(
                        severity: rule.severity,
                        mechanism: mechanism(from: rule.mechanism),
                        ruleKey: "pd:\(rule.ruleKey)",
                        description: rule.note,
                        isPersistent: rule.isPersistent,
                        isOverride: false,
                    ))
                }
            }
        }

        guard !findings.isEmpty else { return .none }
        findings.sort { $0.severity > $1.severity }
        return .findings(findings)
    }

    private static func pkSeverity(
        perpetrator: EnzymeTransporterRole.Tier,
        victim: EnzymeTransporterRole.Tier,
    ) -> InteractionSeverity? {
        switch (perpetrator, victim) {
        case (.strong, .narrowTI):
            .dangerous
        case (.strong, .sensitive), (.strong, .moderateSensitive), (.strong, .substrate):
            .unsafe
        case (.moderate, .narrowTI):
            .unsafe
        case (.moderate, .sensitive), (.moderate, .moderateSensitive), (.moderate, .substrate):
            .caution
        default:
            nil
        }
    }

    private static func pkDescription(
        perpetratorName: String,
        perpetrator: EnzymeTransporterRole,
        victimName: String,
        victim: EnzymeTransporterRole,
        isEfficacyLoss: Bool,
    ) -> String {
        let strength = perpetrator.tier == .strong ? "Strong" : "Moderate"
        let actionVerb = perpetrator.role == .inhibitor ? "inhibits" : "induces"
        if victim.isProdrugActivation {
            if isEfficacyLoss {
                return "\(strength) \(perpetrator.pathway) inhibition by \(perpetratorName) reduces bioactivation of \(victimName), risking loss of efficacy."
            }
            return "\(strength) \(perpetrator.pathway) induction by \(perpetratorName) accelerates activation of \(victimName), increasing exposure to active metabolites."
        }
        if isEfficacyLoss {
            return "\(perpetratorName) \(actionVerb) \(perpetrator.pathway) (\(strength.lowercased())), lowering \(victimName) levels and risking reduced efficacy."
        }
        if victim.tier == .narrowTI {
            return "\(perpetratorName) \(actionVerb) \(perpetrator.pathway) (\(strength.lowercased())), raising exposure to the narrow-therapeutic-index drug \(victimName)."
        }
        return "\(perpetratorName) \(actionVerb) \(perpetrator.pathway) (\(strength.lowercased())), increasing \(victimName) plasma exposure and toxicity risk."
    }
}
