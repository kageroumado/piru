import AppIntents
import Foundation

/// "Get Piru Brief": one short Markdown page of what is active and, for a
/// longer span, the counts, tolerance model and sessions behind it. Made to
/// be handed to a language model in the next step of a shortcut.
struct GetAgentContextIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Piru Brief"
    static let description = IntentDescription(
        "Makes a short brief of your journal for a language model in the next step of a shortcut, without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: the brief is health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Covers", default: .last7Days)
    var preset: BriefPreset

    @Parameter(
        title: "Include Notes",
        description: "Adds session notes and summaries when Settings ▸ AI & Agents lets Shortcuts read notes.",
        default: false,
    )
    var includeNotes: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Get a Piru brief of \(\.$preset)") {
            \.$includeNotes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(preset: preset, includeNotes: includeNotes)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    @MainActor
    static func answer(preset: BriefPreset, includeNotes: Bool, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        await ShortcutsBrief.build(preset.span, includeNotes: includeNotes, enforcer: enforcer)
    }
}

/// What a Piru Brief covers.
nonisolated enum BriefPreset: String, AppEnum {
    case activeOnly
    case last7Days
    case last30Days

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Brief"

    static let caseDisplayRepresentations: [BriefPreset: DisplayRepresentation] = [
        .activeOnly: "What Is Active Now",
        .last7Days: "The Last 7 Days",
        .last30Days: "The Last 30 Days",
    ]

    @MainActor
    var span: ShortcutsBrief.Span {
        switch self {
        case .activeOnly: .activeOnly
        case .last7Days: .days(7)
        case .last30Days: .days(30)
        }
    }
}
