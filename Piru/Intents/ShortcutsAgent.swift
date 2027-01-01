import AppIntents
import Foundation

/// The one way a Shortcuts action reads the journal: a tool call through
/// ``AgentPolicyEnforcer`` as the Shortcuts caller. The Shortcuts policy
/// (on or off, scopes, lookback, notes, vitals, places), Piru's lock and the
/// rate limit apply exactly as they do to an agent, and every call lands in
/// the activity log. No read action fetches from the store itself.
@MainActor
enum ShortcutsAgent {
    /// What a read action hands back: the text a shortcut passes on, and the
    /// line Siri says or Shortcuts shows. A refusal has a line and no value.
    struct Answer: Equatable {
        let value: String?
        let dialog: String

        static func refused(_ error: AgentError) -> Answer {
            Answer(value: nil, dialog: ShortcutsAgent.refusalDialog(for: error))
        }

        var intentDialog: IntentDialog {
            IntentDialog(LocalizedStringResource(stringLiteral: dialog))
        }
    }

    /// A tool's answer: its result decoded, the JSON it came as, and its `_meta`.
    struct Read<Output> {
        let output: Output
        let json: AgentJSON
        let meta: AgentMeta?

        /// What the Shortcuts policy withheld from this answer.
        var redactions: Set<AgentRedaction> {
            Set(meta?.redactionsApplied ?? [])
        }
    }

    /// Call `tool` as the Shortcuts caller.
    static func call(_ tool: String, _ arguments: [String: AgentJSON] = [:], enforcer: AgentPolicyEnforcer) async -> AgentToolResult {
        await enforcer.call(tool, arguments: .object(arguments), caller: .shortcuts)
    }

    /// Call `tool` as the Shortcuts caller and decode its result as `Output`.
    static func read<Output: Decodable>(
        _ tool: String, _ arguments: [String: AgentJSON] = [:], as _: Output.Type, enforcer: AgentPolicyEnforcer,
    ) async -> Result<Read<Output>, AgentError> {
        switch await call(tool, arguments, enforcer: enforcer) {
        case let .failure(error):
            return .failure(error)
        case let .success(json):
            guard let output = try? json.decoded(as: Output.self) else { return .failure(.internalError) }
            let meta = try? json[AgentTool.metaMember]?.decoded(as: AgentMeta.self)
            return .success(Read(output: output, json: json, meta: meta))
        }
    }

    /// `output` as JSON text with the tool's `_meta` beside it: the result of
    /// an action that narrowed the tool's answer before handing it on.
    static func json(_ output: some Encodable, meta: AgentJSON?) -> String {
        guard case var .object(members) = (try? AgentJSON.encoding(output)) ?? .null else { return "{}" }
        members[AgentTool.metaMember] = meta
        return AgentJSON.object(members).text
    }

    // MARK: Refusals

    /// The scope a refusal names, when it is a missing scope.
    static func deniedScope(in error: AgentError) -> AgentScope? {
        guard error.code == .scopeDenied else { return nil }
        return AgentScope.allCases.first { error == AgentError.scopeDenied($0) }
    }

    /// What the action says when the pipeline refuses it. Nothing about the
    /// journal's contents: the same line whatever it holds.
    static func refusalDialog(for error: AgentError) -> String {
        switch error.code {
        case .journalLocked:
            return String(localized: "Piru is locked. Unlock Piru and run the shortcut again.")
        case .unauthorized, .agentsPaused:
            return String(localized: "Shortcuts may not read your journal. Allow it in Piru under Settings ▸ AI & Agents.")
        case .scopeDenied:
            guard let scope = deniedScope(in: error) else {
                return String(localized: "Shortcuts may not read this. Allow it in Piru under Settings ▸ AI & Agents.")
            }
            return scopeRefusal(scope)
        case .rateLimited:
            return String(localized: "Piru answered many shortcuts in the last minute. Try again in a minute.")
        case .substanceUnknown:
            return String(localized: "Piru's catalog has no substance by that name.")
        case .invalidArguments:
            return String(localized: "Piru could not answer with the values this shortcut gave it.")
        default:
            return String(localized: "Piru could not answer this shortcut.")
        }
    }

    private static func scopeRefusal(_ scope: AgentScope) -> String {
        switch scope {
        case .reference:
            String(localized: "Shortcuts may not read the substance catalog. Allow it in Piru under Settings ▸ AI & Agents.")
        case .active:
            String(localized: "Shortcuts may not read what is active now. Allow it in Piru under Settings ▸ AI & Agents.")
        case .history:
            String(localized: "Shortcuts may not read your history. Allow it in Piru under Settings ▸ AI & Agents.")
        case .tolerance:
            String(localized: "Shortcuts may not read the tolerance model. Allow it in Piru under Settings ▸ AI & Agents.")
        case .insights:
            String(localized: "Shortcuts may not read your usage insights. Allow it in Piru under Settings ▸ AI & Agents.")
        case .notes:
            String(localized: "Shortcuts may not read your notes. Allow it in Piru under Settings ▸ AI & Agents.")
        case .inventory:
            String(localized: "Shortcuts may not read your inventory. Allow it in Piru under Settings ▸ AI & Agents.")
        case .vitals:
            String(localized: "Shortcuts may not read your vitals. Allow it in Piru under Settings ▸ AI & Agents.")
        case .locations:
            String(localized: "Shortcuts may not read your places. Allow it in Piru under Settings ▸ AI & Agents.")
        }
    }

    // MARK: Dialog pieces

    /// "Shortcuts may read only the last 30 days.", when the policy's
    /// lookback cut the window an action asked for.
    static func lookbackSentence(truncated: Bool, windowStart: Date?, now: Date) -> String? {
        guard truncated, let windowStart else { return nil }
        let days = max(1, Int((now.timeIntervalSince(windowStart) / 86_400).rounded()))
        return String(inflecting: "Shortcuts may read only the last ^[\(days) day](inflect: true).")
    }

    /// The interaction warnings worth saying aloud: every one the rules do
    /// not mark as unlikely to matter, and every dangerous one.
    static func notableWarnings(_ report: AgentInteractionReport) -> [AgentInteractionReport.Warning] {
        report.classWarnings.filter { !$0.isLowRelevance || $0.severity == AgentInteractionReport.severityNames[2] }
    }

    /// "2 interaction warnings with what is active. Strongest: Caution.",
    /// or `nil` when nothing notable matched.
    static func warningSentence(_ report: AgentInteractionReport, against counterpart: Counterpart = .active) -> String? {
        let notable = notableWarnings(report)
        let other = counterpart.phrase
        if let strongest = notable.compactMap({ InteractionSeverity(bundledName: $0.severity) }).max() {
            let word = String(localized: strongest.label)
            return String(inflecting: "^[\(notable.count) interaction warning](inflect: true) with \(other). Strongest: \(word).")
        }
        guard !report.pkFindings.isEmpty else { return nil }
        return String(inflecting: "^[\(report.pkFindings.count) measured pharmacokinetic interaction](inflect: true) with \(other).")
    }

    /// What an interaction check compared a dose with.
    enum Counterpart: Equatable {
        /// The doses active at the time.
        case active
        /// A substance taken alongside it, by the name the person gave.
        case named(String)
        /// Both.
        case namedAndActive(String)

        /// The words after "with" in a dialog line: "what is active",
        /// "Tramadol", "Tramadol and what is active".
        var phrase: String {
            switch self {
            case .active: String(localized: "what is active")
            case let .named(name): name
            case let .namedAndActive(name): String(localized: "\(name) and what is active")
            }
        }
    }
}

/// How a read action returns its answer.
nonisolated enum ShortcutsAgentFormat: String, AppEnum {
    /// A few plain sentences.
    case summary
    case markdown
    /// The tool's structured result, as an agent receives it.
    case json

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"

    static let caseDisplayRepresentations: [ShortcutsAgentFormat: DisplayRepresentation] = [
        .summary: "Summary",
        .markdown: "Markdown",
        .json: "JSON",
    ]
}
