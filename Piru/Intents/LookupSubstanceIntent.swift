import AppIntents
import Foundation

/// "Look Up Substance": what Piru's catalog records about a substance. Reads
/// nothing from the journal, and goes through the agent pipeline like every
/// read action, so the Shortcuts switch and the lock apply to it too.
struct LookupSubstanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Look Up Substance"
    static let description = IntentDescription(
        "Reads Piru's catalog entry for a substance: names, the dose ranges and durations its sources state, half-life and pharmacology.",
        categoryName: "Substances",
    )
    // The catalog holds nothing personal, but the substance asked about
    // does: this must not answer from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Substance")
    var substance: SubstanceEntity

    @Parameter(title: "Route", description: "Only this route's dose ranges and durations.")
    var route: RouteOfAdministration?

    static var parameterSummary: some ParameterSummary {
        Summary("Look up \(\.$substance)") {
            \.$route
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(substance: substance.typedName, route: route)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(substance: String, route: RouteOfAdministration?, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        let arguments: [String: AgentJSON] = ["query": .string(substance), "includeDeepPharmacology": .bool(true)]
        switch await ShortcutsAgent.read(AgentLookupSubstance.tool.name, arguments, as: AgentLookupSubstance.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            let name = read.output.displayName ?? read.output.name
            return ShortcutsAgent.Answer(
                value: ShortcutsAgentText.substance(read.output, route: route),
                dialog: String(localized: "Piru's catalog entry for \(name)."),
            )
        }
    }
}
