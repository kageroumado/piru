import Foundation

/// The Piru Brief: one short Markdown page, built from the same tool results
/// the other read actions return, sized to hand to a language model in the
/// next step of a shortcut. Each section is one tool call through the
/// pipeline; a section the Shortcuts policy withholds is named, not guessed at.
@MainActor
enum ShortcutsBrief {
    enum Limits {
        /// The most the brief returns, in UTF-8 bytes.
        static let maxBytes = 3_072
        static let substances = 8
        static let sessions = 8
        static let classes = 6
        static let warnings = 6
    }

    /// What the brief covers.
    enum Span: Equatable {
        case activeOnly
        case days(Int)
    }

    static func build(_ span: Span, includeNotes: Bool, enforcer: AgentPolicyEnforcer) async -> ShortcutsAgent.Answer {
        var withheld: Set<AgentScope> = []
        var firstRefusal: AgentError?
        var redactions: Set<AgentRedaction> = []
        var generatedAt: Date?
        /// A section's answer, or `nil` when the policy withholds it. Any
        /// other refusal ends the brief.
        func section<Output: Decodable>(
            _ tool: String, _ arguments: [String: AgentJSON] = [:], as type: Output.Type,
        ) async -> Result<Output?, AgentError> {
            switch await ShortcutsAgent.read(tool, arguments, as: type, enforcer: enforcer) {
            case let .success(read):
                redactions.formUnion(read.redactions)
                generatedAt = generatedAt ?? read.meta?.generatedAt
                return .success(read.output)
            case let .failure(error):
                guard let scope = ShortcutsAgent.deniedScope(in: error) else { return .failure(error) }
                withheld.insert(scope)
                firstRefusal = firstRefusal ?? error
                return .success(nil)
            }
        }

        let active: AgentActiveState.Output?
        switch await section(AgentActiveState.tool.name, as: AgentActiveState.Output.self) {
        case let .failure(error): return .refused(error)
        case let .success(output): active = output
        }
        var insights: AgentUsageInsights.Output?
        var sessions: AgentRecentSessions.Output?
        var tolerance: AgentTolerance.Output?
        if case let .days(days) = span {
            switch await section(AgentUsageInsights.tool.name, ["range": .string(days <= 7 ? "7d" : "30d")], as: AgentUsageInsights.Output.self) {
            case let .failure(error): return .refused(error)
            case let .success(output): insights = output
            }
            switch await section(
                AgentRecentSessions.tool.name, ["sinceDays": .integer(days), "limit": .integer(Limits.sessions)],
                as: AgentRecentSessions.Output.self,
            ) {
            case let .failure(error): return .refused(error)
            case let .success(output): sessions = output
            }
            switch await section(AgentTolerance.tool.name, as: AgentTolerance.Output.self) {
            case let .failure(error): return .refused(error)
            case let .success(output): tolerance = output
            }
        }
        if active == nil, insights == nil, sessions == nil, tolerance == nil, let firstRefusal {
            return .refused(firstRefusal)
        }

        let now = generatedAt ?? .now
        let notes = includeNotes && !redactions.contains(.notes)
        var body = [heading(span), "As of \(ShortcutsAgentText.stamp(now)). Times are ISO 8601, local. Read by Shortcuts.", ""]
        body += ["## Active now"]
        if let active {
            body += ShortcutsAgentText.activeLines(active, notes: notes, maxWarnings: Limits.warnings)
                .map { $0.hasPrefix("## ") ? "#" + $0 : $0 }
        } else {
            body.append("Not shared with Shortcuts.")
        }
        if case let .days(days) = span {
            body += ["", "## The last \(days) days"]
            if let insights {
                if insights.truncatedByPolicy, let start = insights.windowStart {
                    body.append("Shortcuts read back to \(ShortcutsAgentText.stamp(start)) only.")
                }
                body += ShortcutsAgentText.insightLines(insights, maxSubstances: Limits.substances, includeReferences: false)
                    .map { $0.hasPrefix("## ") ? "#" + $0 : $0 }
            } else {
                body.append("Counts are not shared with Shortcuts.")
            }
            body += ["", "## Tolerance (model estimate)"]
            body += tolerance.map { ShortcutsAgentText.toleranceLines($0, maxClasses: Limits.classes) } ?? ["Not shared with Shortcuts."]
            body += ["", "## Sessions"]
            body += sessions.map { ShortcutsAgentText.sessionLines(Array($0.sessions.prefix(Limits.sessions)), notes: notes) }
                ?? ["Not shared with Shortcuts."]
        }
        if !withheld.isEmpty {
            body += ["", "Not shared with Shortcuts: \(withheld.map(\.rawValue).sorted().joined(separator: ", "))."]
        }
        if includeNotes, redactions.contains(.notes) {
            body.append("Notes are off for Shortcuts in Piru's Settings ▸ AI & Agents.")
        }
        return ShortcutsAgent.Answer(value: fit(body), dialog: dialog(span, active: active, insights: insights))
    }

    private static func heading(_ span: Span) -> String {
        switch span {
        case .activeOnly: "# Piru brief: active now"
        case let .days(days): "# Piru brief: the last \(days) days"
        }
    }

    /// The page cut at a line to ``Limits/maxBytes``, the disclaimer kept last.
    static func fit(_ body: [String]) -> String {
        let footer = ShortcutsAgentText.footer()
        let cut = "… (cut to fit; ask the other Piru actions for the rest)"
        var lines = body.map { ShortcutsAgentText.clip($0) }
        var page = (lines + footer).joined(separator: "\n")
        guard page.utf8.count > Limits.maxBytes else { return page }
        repeat {
            lines.removeLast()
            page = (lines + [cut] + footer).joined(separator: "\n")
        } while page.utf8.count > Limits.maxBytes && !lines.isEmpty
        return page
    }

    @MainActor
    static func dialog(_ span: Span, active: AgentActiveState.Output?, insights: AgentUsageInsights.Output?) -> String {
        switch span {
        case .activeOnly:
            guard let active else { return String(localized: "Your Piru brief is ready.") }
            return GetActiveStateIntent.dialog(active)
        case let .days(days):
            guard let insights else { return String(localized: "Your Piru brief is ready.") }
            return String(inflecting: "Your Piru brief covers ^[\(insights.doseCount) dose](inflect: true) in the last ^[\(days) day](inflect: true).")
        }
    }
}
