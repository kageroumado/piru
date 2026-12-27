import AppIntents
import Foundation

/// "Get Insights Summary": counts over a window of the journal, the most
/// logged substances, and how the scheduled medications were taken. Counts
/// describe the record; they judge nothing.
struct GetInsightsSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Insights Summary"
    static let description = IntentDescription(
        "Reads counts over the last days: doses, sessions, the substances logged most and scheduled medications, without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: the counts are health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Range", default: .thirtyDays)
    var range: InsightsIntentRange

    static var parameterSummary: some ParameterSummary {
        Summary("Get insights for \(\.$range)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(range: range)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(range: InsightsIntentRange, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        let arguments: [String: AgentJSON] = ["range": .string(range.rawValue)]
        switch await ShortcutsAgent.read(AgentUsageInsights.tool.name, arguments, as: AgentUsageInsights.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            let now = read.meta?.generatedAt ?? .now
            let output = read.output
            var sentences = [
                String(inflecting: "^[\(output.doseCount) dose](inflect: true) on ^[\(output.activeDays) day](inflect: true), ^[\(output.uniqueSubstances) substance](inflect: true)."),
            ]
            if let cut = ShortcutsAgent.lookbackSentence(truncated: output.truncatedByPolicy, windowStart: output.windowStart, now: now) {
                sentences.append(cut)
            }
            return ShortcutsAgent.Answer(value: ShortcutsAgentText.insights(output, now: now), dialog: sentences.joined(separator: " "))
        }
    }
}

/// The windows Get Insights Summary offers, by the usage tool's own names.
nonisolated enum InsightsIntentRange: String, AppEnum {
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case ninetyDays = "90d"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Range"

    static let caseDisplayRepresentations: [InsightsIntentRange: DisplayRepresentation] = [
        .sevenDays: "Last 7 Days",
        .thirtyDays: "Last 30 Days",
        .ninetyDays: "Last 90 Days",
    ]
}
