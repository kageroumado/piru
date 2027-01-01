import Foundation

/// The code of a refused call. The string is what an agent reads, so a case
/// is never renamed.
nonisolated enum AgentErrorCode: String, Codable, CaseIterable, Sendable {
    /// The token is missing, malformed, revoked, expired, or names no grant here.
    case unauthorized
    /// The grant lacks a scope the call needs, or a write it may not make.
    case scopeDenied = "scope_denied"
    /// The window asked for reaches past the grant's lookback. Unused while
    /// requests are clamped (``AgentPolicyEnforcer``); kept for a strict mode.
    case lookbackExceeded = "lookback_exceeded"
    /// Piru is locked, the journal is sealed, or its file did not open.
    case journalLocked = "journal_locked"
    /// A transport could not reach Piru. Raised by transports, never by this layer.
    case piruNotRunning = "piru_not_running"
    case substanceUnknown = "substance_unknown"
    /// The amount's unit cannot be expressed in the unit the model needs.
    case unitIncompatible = "unit_incompatible"
    case rateLimited = "rate_limited"
    case writeQuotaExceeded = "write_quota_exceeded"
    /// A write's time lies outside the grant's backdate window or too far ahead.
    case writePolicyViolation = "write_policy_violation"
    /// The grant asks for the interaction check, and it found a dangerous pair.
    case dangerousInteractionBlocked = "dangerous_interaction_blocked"
    /// A replica could not be read. Raised by replica hosts, never by this layer.
    case storeStale = "store_stale"
    /// The person paused every agent in Piru.
    case agentsPaused = "agents_paused"
    /// The arguments do not fit the tool's input schema.
    case invalidArguments = "invalid_arguments"
    case unknownTool = "unknown_tool"
    /// What the call names (a session, a stock item, a resource) is not there.
    case notFound = "not_found"
    /// A proposal would now commit something other than what the person was
    /// shown, or carry a graver interaction: it was dropped, never committed.
    case proposalChanged = "proposal_changed"
    case internalError = "internal_error"

    /// Whether the same call can succeed later with nothing changed by the agent.
    var retryable: Bool {
        switch self {
        case .journalLocked, .piruNotRunning, .rateLimited, .writeQuotaExceeded, .storeStale, .agentsPaused, .internalError:
            true
        case .unauthorized, .scopeDenied, .lookbackExceeded, .substanceUnknown, .unitIncompatible,
             .writePolicyViolation, .dangerousInteractionBlocked, .invalidArguments, .unknownTool, .notFound,
             .proposalChanged:
            false
        }
    }
}

/// A refused call: its code and one English sentence for the agent.
nonisolated struct AgentError: Error, Equatable, Sendable {
    let code: AgentErrorCode
    let message: String

    var retryable: Bool {
        code.retryable
    }

    /// `{ "error": { "code", "message", "retryable" } }`, the structured
    /// content of a failed tool call.
    var json: AgentJSON {
        .object([
            "error": .object([
                "code": .string(code.rawValue),
                "message": .string(message),
                "retryable": .bool(retryable),
            ]),
        ])
    }

    static let unauthorized = AgentError(
        code: .unauthorized, message: "The token is missing, revoked or expired. Ask the person to make a new one in Piru.",
    )

    static let journalLocked = AgentError(
        code: .journalLocked, message: "Piru is locked. The journal can be read once the person unlocks it.",
    )

    static let paused = AgentError(
        code: .agentsPaused, message: "The person paused agent access in Piru.",
    )

    static let rateLimited = AgentError(
        code: .rateLimited, message: "Too many calls in the last minute. Wait before calling again.",
    )

    /// The grant lacks `scope`. Says which switch to turn on, and nothing
    /// about whether the journal holds anything behind it.
    static func scopeDenied(_ scope: AgentScope) -> AgentError {
        AgentError(
            code: .scopeDenied,
            message: "This grant does not include the \"\(scope.rawValue)\" scope. The person can turn it on for this agent in Piru.",
        )
    }

    static func writeDenied(_ tool: AgentWriteTool) -> AgentError {
        AgentError(
            code: .scopeDenied,
            message: "This grant may not use the \"\(tool.rawValue)\" write. The person can allow it for this agent in Piru.",
        )
    }

    static let shortcutsOff = AgentError(
        code: .unauthorized, message: "Shortcuts may not read the journal. The person can allow it in Piru.",
    )

    static func unknownTool(_ name: String) -> AgentError {
        AgentError(code: .unknownTool, message: "Piru has no tool named \"\(String(name.prefix(60)))\".")
    }

    static func invalid(_ problem: String) -> AgentError {
        AgentError(code: .invalidArguments, message: problem)
    }

    static func unknownSubstance(_ name: String) -> AgentError {
        AgentError(code: .substanceUnknown, message: "Piru knows no substance named \"\(String(name.prefix(80)))\".")
    }

    static func notFound(_ what: String) -> AgentError {
        AgentError(code: .notFound, message: what)
    }

    static let internalError = AgentError(code: .internalError, message: "Piru could not answer this call.")

    static let proposalChanged = AgentError(
        code: .proposalChanged,
        message: "The proposal would now save something other than what the person was shown, so it was dropped. Propose it again.",
    )
}
