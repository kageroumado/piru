import AppIntents
import Foundation

/// "Get Tolerance": the tolerance model's state per receptor class, replayed
/// from the doses the Shortcuts policy lets it read.
struct GetToleranceIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Tolerance"
    static let description = IntentDescription(
        "Reads the tolerance model's estimate for each receptor class your logged doses reach, without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: the model is built from health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Substance", description: "Only the classes this substance contributes to.")
    var substance: SubstanceEntity?

    @Parameter(title: "Format", default: .summary)
    var format: ShortcutsAgentFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Get tolerance for \(\.$substance)") {
            \.$format
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(substance: substance?.name, format: format)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(substance: String?, format: ShortcutsAgentFormat, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        var arguments: [String: AgentJSON] = [:]
        if let substance { arguments["substances"] = .array([.string(substance)]) }
        switch await ShortcutsAgent.read(AgentTolerance.tool.name, arguments, as: AgentTolerance.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            return ShortcutsAgent.Answer(value: ShortcutsAgentText.tolerance(read, format: format), dialog: dialog(read.output))
        }
    }

    /// The class the model shifts furthest, as a share of the naive response.
    @MainActor
    static func dialog(_ output: AgentTolerance.Output) -> String {
        guard let first = output.classes.first else {
            return String(localized: "The tolerance model shows no shift.")
        }
        let name = ReceptorClasses.ReceptorClass(rawValue: first.receptorClass).map { String(localized: $0.casualName) } ?? first.receptorClass
        let percent = Int((first.responseFraction * 100).rounded())
        return String(localized: "Tolerance model: \(name) at about \(percent)% of the naive response at a usual dose.")
    }
}
