import AppIntents
import Foundation

/// "Check Interactions": what the interaction rules and the measured
/// pharmacokinetic findings say about a substance with the doses active now.
/// Runs the dose simulation through the agent pipeline and saves nothing.
struct CheckInteractionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Interactions"
    static let description = IntentDescription(
        "Checks a substance against what is active now, by the interaction rules and measured findings. Saves nothing.",
        categoryName: "Substances",
    )
    // Never `.alwaysAllowed`: the check reads what is active, which is health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Substance")
    var substance: SubstanceEntity

    @Parameter(title: "Amount", description: "Leave empty to check without an amount.")
    var amount: Double?

    @Parameter(title: "Route", description: "Uses the substance's usual route if left empty.")
    var route: RouteOfAdministration?

    static var parameterSummary: some ParameterSummary {
        Summary("Check interactions of \(\.$substance) with what is active") {
            \.$amount
            \.$route
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(substance: substance.typedName, amount: amount, route: route)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(
        substance: String, amount: Double?, route: RouteOfAdministration?, enforcer: AgentPolicyEnforcer = .shared,
    ) async -> ShortcutsAgent.Answer {
        var arguments: [String: AgentJSON] = [
            "substance": .string(substance),
            // Asked for by name, so a policy without the active scope refuses
            // the check rather than answering an empty one.
            "againstActiveSession": .bool(true),
            "includeTolerance": .bool(false),
        ]
        if let amount { arguments["amount"] = .number(amount) }
        if let route { arguments["route"] = .string(route.rawValue) }
        switch await ShortcutsAgent.read(AgentSimulateDose.tool.name, arguments, as: AgentSimulateDose.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            let report = read.output.interactions ?? .empty
            let name = read.output.doses.first?.substance ?? substance
            let lines = ["# Piru: \(name) with what is active", "As of \(ShortcutsAgentText.stamp(read.meta?.generatedAt ?? .now)).", ""]
                + ShortcutsAgentText.interactionLines(report, heading: "## Interactions") + ShortcutsAgentText.footer()
            return ShortcutsAgent.Answer(value: lines.joined(separator: "\n"), dialog: dialog(report, name: name))
        }
    }

    /// The count and strongest severity of the notable warnings; with none,
    /// whether that means no rule matched or no rule covers the substance.
    @MainActor
    static func dialog(_ report: AgentInteractionReport, name: String) -> String {
        if let warnings = ShortcutsAgent.warningSentence(report) { return warnings }
        if !report.classWarnings.isEmpty {
            return String(localized: "Interaction rules match \(name) with what is active, but are unlikely to matter at these doses and times.")
        }
        if report.substancesWithoutInteractionClass.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return String(localized: "No interaction rule covers \(name), so Piru has no data on it.")
        }
        return String(localized: "No interaction rule matches \(name) with what is active.")
    }
}
