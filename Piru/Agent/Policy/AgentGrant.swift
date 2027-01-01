import CryptoKit
import Foundation
import Security

/// What one agent may do: the scopes it reads, how far back, whether it
/// writes, and the token that names it. Kept on this device alone
/// (``AgentGrantStore``), in the journal lens it was made in.
nonisolated struct AgentGrant: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    /// What the person called this agent ("Claude Code").
    var name: String
    /// The first characters of the token after its scheme, shown beside the
    /// name so two grants can be told apart.
    var tokenPrefix: String
    /// SHA-256 of the token. The token itself is shown once and never stored.
    var tokenHash: Data
    var scopes: Set<AgentScope>
    /// How many days back the journal may be read; `nil` reads all of it.
    var maxLookbackDays: Int?
    var writeMode: AgentWriteMode
    var writePolicy: AgentWritePolicy?
    /// Answer read tools while Piru is locked. Never reaches a sealed journal,
    /// and never lets a write through.
    var allowWhileLocked: Bool
    var expiresAt: Date?
    var createdAt: Date
    var lastUsedAt: Date?
    var revokedAt: Date?
    /// Set on a grant a remote agent signed in for over OAuth: its token is
    /// then a short-lived access token that answers only at that endpoint.
    var remote: AgentRemoteBinding? = nil

    static let lookbackDaysRange = 1 ... 3_650
    static let maximumNameLength = 60

    /// Whether the grant still authenticates at `now`.
    func isLive(at now: Date) -> Bool {
        if revokedAt != nil { return false }
        if let expiresAt, expiresAt <= now { return false }
        return true
    }

    /// Whether the grant may call `tool` at all, in either write mode.
    func allowsWrite(_ tool: AgentWriteTool) -> Bool {
        writeMode != .disabled && writePolicy?.allowedTools.contains(tool) == true
    }

    /// The earliest moment the grant may read at `now`, or `nil` for all time.
    func earliestReadable(at now: Date) -> Date? {
        maxLookbackDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
    }
}

/// What a new or edited grant is made from: everything the person chooses.
nonisolated struct AgentGrantDraft: Equatable, Sendable {
    var name: String
    var scopes: Set<AgentScope>
    var maxLookbackDays: Int?
    var writeMode: AgentWriteMode
    var writePolicy: AgentWritePolicy?
    var allowWhileLocked: Bool
    var expiresAt: Date?

    init(
        name: String,
        scopes: Set<AgentScope>,
        maxLookbackDays: Int? = 30,
        writeMode: AgentWriteMode = .disabled,
        writePolicy: AgentWritePolicy? = nil,
        allowWhileLocked: Bool = false,
        expiresAt: Date? = nil,
    ) {
        self.name = name
        self.scopes = scopes
        self.maxLookbackDays = maxLookbackDays
        self.writeMode = writeMode
        self.writePolicy = writePolicy
        self.allowWhileLocked = allowWhileLocked
        self.expiresAt = expiresAt
    }

    /// The draft with its name trimmed and cut to length, its lookback inside
    /// ``AgentGrant/lookbackDaysRange``, and a write policy exactly when it writes.
    var normalized: AgentGrantDraft {
        var draft = self
        draft.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AgentGrant.maximumNameLength))
        draft.maxLookbackDays = maxLookbackDays.map {
            min(max($0, AgentGrant.lookbackDaysRange.lowerBound), AgentGrant.lookbackDaysRange.upperBound)
        }
        draft.writePolicy = writeMode == .disabled ? nil : (writePolicy ?? AgentWritePolicy())
        return draft
    }
}

/// The bearer token an agent presents: `piru_ag_` and 32 random bytes in
/// base64url. Only its SHA-256 is kept.
nonisolated enum AgentToken {
    static let scheme = "piru_ag_"
    private static let secretByteCount = 32
    private static let visiblePrefixLength = 8
    /// The longest string worth hashing: the scheme and 43 base64url
    /// characters, with room to spare.
    static let maximumLength = 128

    /// A new token from the system's random source, after `scheme`.
    static func mint(scheme: String = scheme) -> String {
        scheme + base64URL(randomBytes(secretByteCount))
    }

    /// `count` bytes from the system's random source.
    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            bytes = (0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        return Data(bytes)
    }

    static func hash(_ token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }

    /// The characters of `token` a grant shows beside its name.
    static func visiblePrefix(of token: String) -> String {
        String(token.dropFirst(scheme.count).prefix(visiblePrefixLength))
    }

    /// Whether `token` has a token's shape, before anything is hashed.
    static func isWellFormed(_ token: String) -> Bool {
        token.hasPrefix(scheme) && token.utf8.count <= maximumLength && token.utf8.count > scheme.utf8.count
    }

    /// Compare two digests in time that depends on their length alone.
    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs, rhs) {
            difference |= left ^ right
        }
        return difference == 0
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
