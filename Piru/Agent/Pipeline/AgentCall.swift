import Foundation
import SwiftData

/// What a handler is given: the grant it answers under, the journal it reads,
/// and the clock. Every question a handler has about what it may read goes
/// through here, so a scope or the lookback is checked in one place.
@MainActor
final class AgentCall {
    let grant: AgentGrant
    let now: Date
    /// The journal the call is answered from.
    let container: ModelContainer
    let environment: AgentEnvironment
    /// What the grant withheld from this answer, for `_meta.redactionsApplied`.
    private(set) var redactions: Set<AgentRedaction> = []
    /// The rows a write added, recorded once the handler returns.
    private(set) var written: (tool: AgentWriteTool, entryIDs: [UUID])?
    /// Writes the grant has made in the last 24 hours, with those waiting
    /// for approval and those other calls are making: what its daily quota
    /// is checked against.
    let writesUsed: Int
    /// The doses the grant has proposed that are still waiting: a new dose
    /// is checked for interactions with them as if they were taken.
    let proposedDoses: [AgentProposedDose]
    /// Whether the call commits a proposal the person approved, so whatever
    /// it refuses reaches the person and never the agent.
    let isApproval: Bool
    /// Holds a write for the person's yes and answers with the proposal.
    /// `nil` where nothing may be staged: a read, or an approval being committed.
    let stage: (@MainActor (AgentProposedWrite, String, AgentInteractionReport?, [AgentResolvedDose]?) -> AgentPendingAction)?

    /// Whether the call may only go on while Piru is unlocked: every write,
    /// and every read of a grant that does not answer while locked.
    let requiresOpenJournal: Bool

    init(
        grant: AgentGrant, now: Date, container: ModelContainer, environment: AgentEnvironment,
        writesUsed: Int = 0, proposedDoses: [AgentProposedDose] = [], isApproval: Bool = false, requiresOpenJournal: Bool = true,
        stage: (@MainActor (AgentProposedWrite, String, AgentInteractionReport?, [AgentResolvedDose]?) -> AgentPendingAction)? = nil,
    ) {
        self.grant = grant
        self.now = now
        self.container = container
        self.environment = environment
        self.writesUsed = writesUsed
        self.proposedDoses = proposedDoses
        self.isApproval = isApproval
        self.requiresOpenJournal = requiresOpenJournal
        self.stage = stage
    }

    var context: ModelContext {
        container.mainContext
    }

    /// Refuse to read on when, across the await before it, the journal this
    /// call answers from stopped being readable: Piru locked, the store was
    /// sealed or stood in for, or another journal took the screen. A handler
    /// calls it after every await that precedes a read of the journal.
    func checkpoint() throws {
        guard environment.readJournal() === container, !environment.journalIsStandIn(container) else {
            throw AgentError.journalLocked
        }
        if requiresOpenJournal, !DoseIntentLogger.journalIsOpen(lock: environment.lock) {
            throw AgentError.journalLocked
        }
    }

    // MARK: Scopes

    func has(_ scope: AgentScope) -> Bool {
        grant.scopes.contains(scope)
    }

    /// Refuse the call unless the grant holds `scope`.
    func require(_ scope: AgentScope) throws {
        guard has(scope) else { throw AgentError.scopeDenied(scope) }
    }

    /// Whether the grant holds an optional `scope`. When it does not, the
    /// answer is marked as redacted of it whether or not the journal held any.
    func includes(_ scope: AgentScope, redacting redaction: AgentRedaction) -> Bool {
        if has(scope) { return true }
        redactions.insert(redaction)
        return false
    }

    /// Note that `redaction` was applied to this answer.
    func markRedacted(_ redaction: AgentRedaction) {
        redactions.insert(redaction)
    }

    // MARK: Lookback

    /// The part of the journal a read may cover.
    struct Window: Equatable {
        /// The earliest moment read; `nil` reads from the journal's start.
        let since: Date?
        let until: Date
        /// Whether the grant's lookback cut the window asked for.
        let truncatedByPolicy: Bool
    }

    /// The window from `requested` to `until`, cut to the grant's lookback. A
    /// fetch is built from the result alone, so a row older than the lookback
    /// is never read.
    func window(since requested: Date?, until: Date? = nil) -> Window {
        let until = min(until ?? now, now)
        guard let earliest = grant.earliestReadable(at: now) else {
            return Window(since: requested, until: until, truncatedByPolicy: false)
        }
        guard let requested, requested >= earliest else {
            redactions.insert(.lookback)
            return Window(since: earliest, until: until, truncatedByPolicy: true)
        }
        return Window(since: requested, until: until, truncatedByPolicy: false)
    }

    /// The doses logged in `window`, oldest first.
    func entries(in window: Window, limit: Int? = nil, newestFirst: Bool = false) -> [DoseEntry] {
        let until = window.until
        var descriptor: FetchDescriptor<DoseEntry> = if let since = window.since {
            FetchDescriptor(predicate: #Predicate { $0.timestamp >= since && $0.timestamp <= until })
        } else {
            FetchDescriptor(predicate: #Predicate { $0.timestamp <= until })
        }
        descriptor.sortBy = [SortDescriptor(\.timestamp, order: newestFirst ? .reverse : .forward)]
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: Writes

    /// Note the rows a write added, for the write ledger.
    func recordWrite(_ tool: AgentWriteTool, entryIDs: [UUID]) {
        written = (tool, entryIDs)
    }
}

/// Something a grant's policy kept out of an answer.
nonisolated enum AgentRedaction: String, Codable, CaseIterable, Sendable, Comparable {
    /// Notes, summaries, a dose's note, descriptors and tags.
    case notes
    case vitals
    case locations
    /// Rows older than the grant's lookback.
    case lookback

    static func < (lhs: AgentRedaction, rhs: AgentRedaction) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The `_meta` member of every tool result.
nonisolated struct AgentMeta: Codable, Equatable, Sendable {
    let generatedAt: Date
    /// How old the data answered from is, in seconds. Piru answers from the
    /// live journal, so this is 0.
    let dataFreshnessSec: Int
    let profileLabel: String?
    let modelDisclaimer: String
    let redactionsApplied: [AgentRedaction]

    static let disclaimer = "Model estimate; not medical advice."

    static let schema = AgentSchema.object([
        .required("generatedAt", .dateTime),
        .required("dataFreshnessSec", .anyInteger),
        .optional("profileLabel", .anyString),
        .required("modelDisclaimer", .anyString),
        .required("redactionsApplied", .list(.oneOf(AgentRedaction.allCases.map(\.rawValue)))),
    ])
}
