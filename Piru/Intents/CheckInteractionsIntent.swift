import AppIntents
import Foundation

/// "Check Interactions": what the interaction rules and the measured
/// pharmacokinetic findings say about a substance with a second one, with the
/// doses active now, or both. Runs the dose simulation through the agent
/// pipeline and saves nothing.
struct CheckInteractionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Interactions"
    static let description = IntentDescription(
        "Checks a substance against another, against what is active now, or both, by the interaction rules and measured findings. Saves nothing.",
        categoryName: "Substances",
    )
    // Never `.alwaysAllowed`: the check reads what is active, which is health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Substance")
    var substance: SubstanceEntity

    @Parameter(title: "Second Substance", description: "Checked as if taken at the same time.")
    var secondSubstance: SubstanceEntity?

    @Parameter(title: "Include What Is Active", description: "Also checks against the doses active now.", default: true)
    var againstActiveSession: Bool

    @Parameter(title: "Amount", description: "Leave empty to check without an amount.")
    var amount: Double?

    @Parameter(title: "Route", description: "Uses the substance's usual route if left empty.")
    var route: RouteOfAdministration?

    static var parameterSummary: some ParameterSummary {
        Summary("Check interactions of \(\.$substance) with \(\.$secondSubstance)") {
            \.$againstActiveSession
            \.$amount
            \.$route
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(
            substance: substance.typedName, secondSubstance: secondSubstance?.typedName,
            againstActiveSession: againstActiveSession, amount: amount, route: route,
        )
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(
        substance: String,
        secondSubstance: String? = nil,
        againstActiveSession: Bool = true,
        amount: Double?,
        route: RouteOfAdministration?,
        enforcer: AgentPolicyEnforcer = .shared,
    ) async -> ShortcutsAgent.Answer {
        let second = secondSubstance?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let counterpart: ShortcutsAgent.Counterpart
        switch (second, againstActiveSession) {
        case (nil, false):
            return ShortcutsAgent.Answer(
                value: nil, dialog: String(localized: "Choose a second substance, or turn on Include What Is Active."),
            )
        case (nil, true): counterpart = .active
        case let (name?, false): counterpart = .named(name)
        case let (name?, true): counterpart = .namedAndActive(name)
        }
        var arguments: [String: AgentJSON] = [
            "substance": .string(substance),
            // Asked for by name, so a policy without the active scope refuses
            // the check rather than answering without what is active.
            "againstActiveSession": .bool(againstActiveSession),
            "includeTolerance": .bool(false),
        ]
        if let second { arguments["withSubstances"] = .array([.string(second)]) }
        if let amount { arguments["amount"] = .number(amount) }
        if let route { arguments["route"] = .string(route.rawValue) }
        switch await ShortcutsAgent.read(AgentSimulateDose.tool.name, arguments, as: AgentSimulateDose.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            let report = read.output.interactions ?? .empty
            let name = read.output.doses.first?.substance ?? substance
            let heading = switch counterpart {
            case .active: "# Piru: \(name) with what is active"
            case let .named(other): "# Piru: \(name) with \(other)"
            case let .namedAndActive(other): "# Piru: \(name) with \(other) and what is active"
            }
            let lines = [heading, "As of \(ShortcutsAgentText.stamp(read.meta?.generatedAt ?? .now)).", ""]
                + ShortcutsAgentText.interactionLines(report, heading: "## Interactions") + ShortcutsAgentText.footer()
            return ShortcutsAgent.Answer(value: lines.joined(separator: "\n"), dialog: dialog(report, name: name, against: counterpart))
        }
    }

    /// The count and strongest severity of the notable warnings; with none,
    /// whether that means no rule matched or no rule covers the substance.
    @MainActor
    static func dialog(_ report: AgentInteractionReport, name: String, against counterpart: ShortcutsAgent.Counterpart = .active) -> String {
        if let warnings = ShortcutsAgent.warningSentence(report, against: counterpart) { return warnings }
        let other = counterpart.phrase
        if !report.classWarnings.isEmpty {
            return String(localized: "Interaction rules match \(name) with \(other), but are unlikely to matter at these doses and times.")
        }
        if report.substancesWithoutInteractionClass.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return String(localized: "No interaction rule covers \(name), so Piru has no data on it.")
        }
        return String(localized: "No interaction rule matches \(name) with \(other).")
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
