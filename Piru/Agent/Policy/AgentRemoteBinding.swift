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
/// A refresh token is used once: each use replaces both tokens, and
/// presenting the one it replaced ends the grant, since two parties hold it.
nonisolated struct AgentRemoteBinding: Codable, Equatable, Sendable {
    let client: AgentRemoteClient
    var accessExpiresAt: Date
    var refreshTokenHash: Data
    var previousRefreshTokenHash: Data?
    var refreshExpiresAt: Date

    enum Lifetime {
        static let access: TimeInterval = 3_600
        /// Counted again from each refresh: a client unused for 30 days signs in again.
        static let refresh: TimeInterval = 30 * 86_400
        static let authorizationCode: TimeInterval = 60
    }

    /// The scheme of a refresh token. Access tokens carry ``AgentToken/scheme``.
    static let refreshScheme = "piru_rt_"

    /// A binding for a grant just approved: neither token it holds hashes
    /// anything handed out, so nothing authenticates until the code is exchanged.
    static func unissued(_ client: AgentRemoteClient, now: Date) -> AgentRemoteBinding {
        AgentRemoteBinding(
            client: client, accessExpiresAt: now,
            refreshTokenHash: AgentToken.hash(AgentToken.mint(scheme: refreshScheme)),
            previousRefreshTokenHash: nil, refreshExpiresAt: now,
        )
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
    /// A refresh token already replaced came back: the grant it belonged to
    /// was revoked.
    case replayed(grantID: UUID)
    case refused
}
