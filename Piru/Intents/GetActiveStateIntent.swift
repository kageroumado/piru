import AppIntents
import Foundation

/// "Get Active State": what is active now, read through the agent pipeline
/// under the Shortcuts policy. Piru stays in the background.
struct GetActiveStateIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Active State"
    static let description = IntentDescription(
        "Reads what is active now: each dose's phase, modeled elimination and interactions, without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: what is active is health data, and this must
    // not answer from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Format", default: .summary)
    var format: ShortcutsAgentFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Get what is active now as \(\.$format)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(format: format)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(format: ShortcutsAgentFormat, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        switch await ShortcutsAgent.read(AgentActiveState.tool.name, as: AgentActiveState.Output.self, enforcer: enforcer) {
        case let .failure(error):
            .refused(error)
        case let .success(read):
            ShortcutsAgent.Answer(value: ShortcutsAgentText.activeState(read, format: format), dialog: dialog(read.output))
        }
    }

    /// "2 doses active: Caffeine, Sertraline." and, when the rules flag a
    /// pair, how many and the strongest.
    @MainActor
    static func dialog(_ output: AgentActiveState.Output) -> String {
        guard output.isActive else { return String(localized: "Nothing logged is active right now.") }
        let names = ShortcutsAgentText.substanceNames(output.doses.map(\.dose))
        var sentences = [String(inflecting: "^[\(output.doses.count) dose](inflect: true) active: \(names).")]
        if let warnings = ShortcutsAgent.warningSentence(output.interactions) { sentences.append(warnings) }
        return sentences.joined(separator: " ")
    }
}
