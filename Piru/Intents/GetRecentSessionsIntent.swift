import AppIntents
import Foundation

/// "Get Recent Sessions": the latest sessions and their doses, read through
/// the agent pipeline under the Shortcuts policy, which also sets how far
/// back it reaches.
struct GetRecentSessionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Recent Sessions"
    static let description = IntentDescription(
        "Reads your recent sessions and their doses, without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: the journal is health data.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    private enum Limits {
        static let sessions = 20
        /// Read when one substance is asked for, so enough sessions remain
        /// once the others are left out.
        static let sessionsToFilter = 50
    }

    @Parameter(title: "Days", default: 7, inclusiveRange: (1, 365))
    var days: Int

    @Parameter(title: "Substance", description: "Only sessions with a dose of this substance.")
    var substance: SubstanceEntity?

    @Parameter(
        title: "Include Notes",
        description: "Adds session titles, summaries and notes when Settings ▸ AI & Agents lets Shortcuts read notes.",
        default: false,
    )
    var includeNotes: Bool

    @Parameter(title: "Format", default: .summary)
    var format: ShortcutsAgentFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Get sessions from the last \(\.$days) days") {
            \.$substance
            \.$includeNotes
            \.$format
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        let answer = await Self.answer(days: days, substance: substance?.name, includeNotes: includeNotes, format: format)
        return .result(value: answer.value, dialog: answer.intentDialog)
    }

    /// `substance` is a canonical or custom substance name.
    @MainActor
    static func answer(
        days: Int, substance: String?, includeNotes: Bool, format: ShortcutsAgentFormat,
        enforcer: AgentPolicyEnforcer = .shared,
    ) async -> ShortcutsAgent.Answer {
        let days = min(max(days, 1), AgentGrant.lookbackDaysRange.upperBound)
        let arguments: [String: AgentJSON] = [
            "sinceDays": .integer(days),
            "limit": .integer(substance == nil ? Limits.sessions : Limits.sessionsToFilter),
        ]
        let read: ShortcutsAgent.Read<AgentRecentSessions.Output>
        switch await ShortcutsAgent.read(AgentRecentSessions.tool.name, arguments, as: AgentRecentSessions.Output.self, enforcer: enforcer) {
        case let .failure(error): return .refused(error)
        case let .success(answer): read = answer
        }
        let output = narrowed(read.output, to: substance, includeNotes: includeNotes)
        let now = read.meta?.generatedAt ?? .now
        let value = format == .json
            ? ShortcutsAgent.json(output, meta: read.json[AgentTool.metaMember])
            : ShortcutsAgentText.sessions(output, days: days, notes: includeNotes, format: format, now: now)
        var sentences = [
            output.sessions.isEmpty
                ? String(inflecting: "No sessions in the last ^[\(days) day](inflect: true).")
                : String(inflecting: "^[\(output.sessions.count) session](inflect: true) in the last ^[\(days) day](inflect: true)."),
        ]
        if let cut = ShortcutsAgent.lookbackSentence(truncated: output.truncatedByPolicy, windowStart: output.windowStart, now: now) {
            sentences.append(cut)
        }
        return ShortcutsAgent.Answer(value: value, dialog: sentences.joined(separator: " "))
    }

    /// The sessions with a dose of `substance` alone, at most
    /// ``Limits/sessions`` of them, and without the titles, summaries,
    /// notes and dose notes unless `includeNotes` is set. The policy has
    /// already left out what it withholds; this leaves out what the shortcut
    /// did not ask for.
    @MainActor
    static func narrowed(_ output: AgentRecentSessions.Output, to substance: String?, includeNotes: Bool) -> AgentRecentSessions.Output {
        var sessions = output.sessions
        if let substance {
            let wanted = (SubstanceLibrary.lookup(substance)?.name ?? substance).lowercased()
            sessions = sessions.filter { session in session.doses.contains { $0.substance.lowercased() == wanted } }
        }
        sessions = Array(sessions.prefix(Limits.sessions))
        if !includeNotes {
            sessions = sessions.map { session in
                AgentRecentSessions.SessionRow(
                    id: session.id, start: session.start, lastDoseAt: session.lastDoseAt, isMaintenance: session.isMaintenance,
                    doses: session.doses.map(withoutNotes), title: nil, summary: nil, notes: nil,
                )
            }
        }
        return AgentRecentSessions.Output(sessions: sessions, windowStart: output.windowStart, truncatedByPolicy: output.truncatedByPolicy)
    }

    private static func withoutNotes(_ dose: AgentDoseRow) -> AgentDoseRow {
        AgentDoseRow(
            id: dose.id, substance: dose.substance, productName: dose.productName, saltForm: dose.saltForm, amount: dose.amount,
            unit: dose.unit, isApproximate: dose.isApproximate, route: dose.route, time: dose.time, endTime: dose.endTime,
            doseTier: dose.doseTier, sessionId: dose.sessionId, note: nil, tags: nil, place: dose.place,
        )
    }
}
