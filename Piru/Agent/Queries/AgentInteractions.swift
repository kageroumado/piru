import Foundation

/// What the interaction engine says about a set of doses, in two lists that
/// never mix: class warnings carry a severity; pharmacokinetic findings carry
/// a citation and no severity, because their sources assign none.
nonisolated struct AgentInteractionReport: Codable, Equatable, Sendable {
    nonisolated struct Warning: Codable, Equatable, Sendable {
        /// `caution`, `unsafe` or `dangerous`.
        let severity: String
        let substanceA: String
        let substanceB: String
        let description: String
        /// `class_rule` for a rule between two drug classes, `mechanistic`
        /// for one derived from enzyme, transporter or receptor data.
        let basis: String
        /// The doses or their timing make the pair unlikely to matter.
        let isLowRelevance: Bool
    }

    nonisolated struct PKFinding: Codable, Equatable, Sendable {
        let pair: String
        let withSubstance: String
        let mechanism: String?
        let labeledEffect: String?
        let kiMicromolar: Double?
        let source: String
        let doi: String?
        let pmid: Int?
        let url: String?
    }

    let classWarnings: [Warning]
    let pkFindings: [PKFinding]
    /// Substances no interaction rule covers: their absence from the lists
    /// above says nothing about them.
    let substancesWithoutInteractionClass: [String]
    let worstSeverity: String?

    static let empty = AgentInteractionReport(
        classWarnings: [], pkFindings: [], substancesWithoutInteractionClass: [], worstSeverity: nil,
    )

    static let severityNames = ["caution", "unsafe", "dangerous"]

    static let schema = AgentSchema.object([
        .required("classWarnings", .list(.object([
            .required("severity", .oneOf(severityNames)),
            .required("substanceA", .anyString),
            .required("substanceB", .anyString),
            .required("description", .anyString),
            .required("basis", .oneOf(["class_rule", "mechanistic"])),
            .required("isLowRelevance", .boolean),
        ])), "Rules between drug classes, each with a severity."),
        .required("pkFindings", .list(.object([
            .required("pair", .anyString),
            .required("withSubstance", .anyString),
            .optional("mechanism", .anyString),
            .optional("labeledEffect", .anyString),
            .optional("kiMicromolar", .anyNumber),
            .required("source", .anyString),
            .optional("doi", .anyString),
            .optional("pmid", .anyInteger),
            .optional("url", .anyString),
        ])), "Measured pharmacokinetic interactions with their citation. They carry no severity."),
        .required(
            "substancesWithoutInteractionClass", .list(.anyString),
            "Substances no interaction rule covers. Nothing listed for them means nothing is known, not that nothing happens.",
        ),
        .optional("worstSeverity", .oneOf(severityNames)),
    ])
}

@MainActor
extension AgentInteractionReport {
    /// The interactions among `active`, the doses on board at `time`.
    @MainActor
    static func among(_ active: [DoseEntry], at time: Date) -> AgentInteractionReport {
        guard !active.isEmpty else { return .empty }
        let names = Array(Set(active.map(\.substance))).sorted()
        let logged = Set(names.map { $0.lowercased() })
        let results = InteractionChecker.checkBatch(names, against: active, policy: .explore, at: time)
            .filter { logged.contains($0.substanceA.lowercased()) && logged.contains($0.substanceB.lowercased()) }
        let findings = names.flatMap { InteractionChecker.pharmacokineticInteractions($0, against: active) }
        return report(results, findings, names: names)
    }

    /// The interactions of `doses`, not yet logged, with `active`, with
    /// `companions` (substances taken alongside them at `time`), and with
    /// each other.
    ///
    /// The companions join the batch, and only pairs that hold one of `doses`
    /// are kept, so the companions' interactions with each other and with
    /// what is active stay out of the report.
    @MainActor
    static func adding(
        _ doses: [InteractionChecker.ProspectiveDose],
        to active: [DoseEntry],
        alongside companions: [InteractionChecker.ProspectiveDose] = [],
        at time: Date,
    ) -> AgentInteractionReport {
        let names = doses.map(\.substanceName)
        var results = InteractionChecker.checkBatch(doses: doses + companions, against: active, policy: .explore, at: time)
        var against = active
        if !companions.isEmpty {
            let proposed = Set(names.map(canonical))
            results = results.filter { proposed.contains(canonical($0.substanceA)) || proposed.contains(canonical($0.substanceB)) }
            // The pharmacokinetic table pairs names, so a companion stands in as
            // a dose that belongs to no journal.
            against += companions.map { companion in
                DoseEntry(substance: companion.substanceName, amount: 0, route: companion.route ?? .oral, timestamp: time, isUnknownDose: true)
            }
        }
        let findings = names.flatMap { InteractionChecker.pharmacokineticInteractions($0, against: against) }
        let covered = names + companions.map(\.substanceName) + active.map(\.substance)
        return report(results, findings, names: Array(Set(covered)).sorted())
    }

    /// A name as the catalog spells it, lowercased, or the name itself when
    /// the catalog does not carry it: the checker reports an enzyme finding
    /// under the modulator's curated name.
    @MainActor
    private static func canonical(_ name: String) -> String {
        (SubstanceLibrary.lookup(name)?.name ?? name).lowercased()
    }

    @MainActor
    private static func report(
        _ results: [InteractionResult], _ findings: [PKInteractionFinding], names: [String],
    ) -> AgentInteractionReport {
        let warnings = results
            .sorted { ($0.severity, $1.substanceA, $1.substanceB) > ($1.severity, $0.substanceA, $0.substanceB) }
            .map { result in
                Warning(
                    severity: name(of: result.severity),
                    substanceA: result.substanceA,
                    substanceB: result.substanceB,
                    description: result.description,
                    basis: Self.mechanisticRulePrefixes.contains { result.ruleKey.hasPrefix($0) } ? "mechanistic" : "class_rule",
                    isLowRelevance: result.isLowRelevance,
                )
            }
        var seen: Set<Int64> = []
        let pkFindings = findings.filter { seen.insert($0.hit.id).inserted }.map { finding in
            PKFinding(
                pair: finding.title,
                withSubstance: finding.hit.withSubstance,
                mechanism: finding.hit.mechanism,
                labeledEffect: finding.hit.labeledEffect,
                kiMicromolar: finding.hit.kiMicromolar?.agentValue,
                source: finding.hit.sourceSlug,
                doi: finding.hit.doi,
                pmid: finding.hit.pmid,
                url: finding.hit.url,
            )
        }
        let unclassed = names.filter { name in
            InteractionChecker.drugClasses(for: name).allSatisfy { DrugClass.unruled.contains($0) }
        }
        return AgentInteractionReport(
            classWarnings: warnings,
            pkFindings: pkFindings,
            substancesWithoutInteractionClass: unclassed,
            worstSeverity: results.map(\.severity).max().map(name(of:)),
        )
    }

    /// The rule keys ``MechanisticDDIEvaluator`` and the enzyme layer mint:
    /// pharmacokinetic, pharmacodynamic and enzyme findings.
    private static let mechanisticRulePrefixes = ["pk:", "pd:", "enzyme:"]

    /// Whether any class warning is `dangerous`, whatever its relevance: a
    /// write the person asked to have checked is stopped on the rule alone.
    var hasDangerousWarning: Bool {
        classWarnings.contains { $0.severity == Self.severityNames[2] }
    }

    private static func name(of severity: InteractionSeverity) -> String {
        switch severity {
        case .caution: severityNames[0]
        case .unsafe: severityNames[1]
        case .dangerous: severityNames[2]
        }
    }
}
