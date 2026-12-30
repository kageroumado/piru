import Foundation

/// The agent a remote grant was approved for, as its sign-in named it.
nonisolated struct AgentRemoteClient: Codable, Equatable, Sendable {
    /// The URL of the client's metadata document, which is its OAuth client id.
    let clientID: String
    /// The name the document gives, as the consent sheet showed it.
    let clientName: String
    /// Where the authorization code was sent; the token request must name it again.
    let redirectURI: String
    /// The MCP endpoint the grant's tokens are for, `https://<origin>/mcp`.
    /// A token presented anywhere else is refused.
    let resource: String

    /// The host the person saw on the consent sheet.
    var clientHost: String {
        URL(string: clientID)?.host() ?? clientID
    }
}

/// What makes a grant a remote one: the agent it was approved for and the
/// state of its OAuth tokens. Only hashes are kept, in the grants file on
/// this device, like every grant token.
///
/// The grant's own ``AgentGrant/tokenHash`` is the access token's hash. It
/// works until ``accessExpiresAt`` and only at ``AgentRemoteClient/resource``.
///
/// Every refresh token of a grant carries its family: a random id made when
/// the grant's first tokens are issued. A refresh token is used once, and
/// each use replaces both tokens. One that names the family and is not the
/// current one was copied, by whoever presents it or by whoever holds the
/// current one, so it ends the grant (RFC 9700 §4.14.2). The family lives
/// 90 days whatever its refreshes; the client then signs in again.
nonisolated struct AgentRemoteBinding: Codable, Equatable, Sendable {
    let client: AgentRemoteClient
    var accessExpiresAt: Date
    var refreshTokenHash: Data
    var refreshExpiresAt: Date
    /// Empty until the first tokens are issued: no token names it then.
    var family: Data
    var familyExpiresAt: Date
    /// The refresh token the last refresh replaced, and when: a client whose
    /// answer was lost may present it once more (``Lifetime/retryGrace``).
    var previousRefreshHash: Data?
    var rotatedAt: Date?

    enum Lifetime {
        static let access: TimeInterval = 3_600
        /// Counted again from each refresh: a client unused for 30 days signs in again.
        static let refresh: TimeInterval = 30 * 86_400
        /// Counted from the first tokens, and never extended.
        static let family: TimeInterval = 90 * 86_400
        static let authorizationCode: TimeInterval = 60
        /// How long after a refresh the token it replaced may be presented
        /// again, while neither new token has been used, for the same answer.
        static let retryGrace: TimeInterval = 30
    }

    /// The scheme of a refresh token. Access tokens carry ``AgentToken/scheme``.
    static let refreshScheme = "piru_rt_"
    static let familyByteCount = 16
    /// The scheme, the family in base64url, a dot, and 32 random bytes in base64url.
    private static let familyCharacters = 22
    private static let separator: Character = "."

    /// A binding for a grant just approved: no token it could match was
    /// handed out, so nothing authenticates until the code is exchanged.
    static func unissued(_ client: AgentRemoteClient, now: Date) -> AgentRemoteBinding {
        AgentRemoteBinding(
            client: client, accessExpiresAt: now,
            refreshTokenHash: AgentToken.hash(AgentToken.mint(scheme: refreshScheme)), refreshExpiresAt: now,
            family: Data(), familyExpiresAt: now,
        )
    }

    /// A new refresh token of `family`.
    static func mintRefresh(family: Data) -> String {
        refreshScheme + AgentToken.base64URL(family) + String(separator) + AgentToken.base64URL(AgentToken.randomBytes(32))
    }

    /// The family `token` names, or `nil` when it has no refresh token's shape.
    static func family(of token: String) -> Data? {
        guard token.hasPrefix(refreshScheme), token.utf8.count <= AgentToken.maximumLength else { return nil }
        let rest = token.dropFirst(refreshScheme.count)
        guard let dot = rest.firstIndex(of: separator), rest.distance(from: rest.startIndex, to: dot) == familyCharacters else {
            return nil
        }
        var encoded = String(rest[rest.startIndex ..< dot]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += "=="
        guard let family = Data(base64Encoded: encoded), family.count == familyByteCount else { return nil }
        return family
    }
}

/// The tokens a token request returns. Shown once, to the client, and kept
/// nowhere.
nonisolated struct AgentRemoteTokens: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let scopes: Set<AgentScope>
    let grantID: UUID
}

/// What came of presenting a refresh token.
nonisolated enum AgentRemoteRefresh: Equatable, Sendable {
    case issued(AgentRemoteTokens)
    /// The refresh token the last refresh replaced, within
    /// ``AgentRemoteBinding/Lifetime/retryGrace`` and before either new token
    /// was used: the client never got the answer. It gets the same pair
    /// again, from whoever kept it; nothing new is made.
    case retry(grantID: UUID)
    /// A refresh token of the grant's family that is not its current one:
    /// the grant must be revoked.
    case replayed(grantID: UUID)
    case refused
}

/// A remote grant and the journal lens it was made in.
nonisolated struct AgentRemoteGrantRef: Hashable, Sendable {
    let id: UUID
    let lens: JournalLens
}
