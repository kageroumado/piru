import Foundation
import Observation

/// A sign-in waiting for the person's answer on the consent sheet.
nonisolated struct AgentRemoteConsent: Identifiable, Equatable, Sendable {
    let id: String
    let clientName: String
    let clientID: String
    /// The client id's host: who the person is letting in.
    let clientHost: String
    /// Where the code goes. The sheet shows its host beside the client's.
    let redirectHost: String
    /// The code goes to the person's own computer, where any app can listen.
    let redirectIsLoopback: Bool
    /// What the client asked for: where the sheet's switches start.
    let requestedScopes: [AgentScope]
    let createdAt: Date
}

/// Remote mode's authorization server: the authorization code flow with
/// PKCE S256 for public clients known by their metadata documents, with the
/// person's yes given on a sheet in Piru and never in a browser.
///
/// A sign-in goes:
///
/// 1. `GET /oauth/authorize` is checked, the client's metadata document is
///    fetched, and its redirect must be listed there exactly. The sheet is
///    raised, and the browser gets a page that says to answer in Piru. The
///    page has no form, so nothing in a browser can give the yes.
/// 2. The page reloads `/oauth/authorize/wait` every two seconds, with a
///    cookie only that browser holds.
/// 3. The person approves (choosing scopes and lookback) or declines on the
///    sheet. Approving makes the grant; the next reload sends the browser to
///    the redirect with a code that lasts 60 seconds and works once, with
///    `state` and `iss`.
/// 4. `POST /oauth/token` exchanges the code, its verifier, the same
///    redirect and client, and the resource for an access token and a
///    refresh token. A code presented twice revokes the grant; a code that
///    lapses takes its unused grant with it.
@Observable
@MainActor
final class AgentOAuthServer {
    typealias MetadataSource = @MainActor (String) async -> Result<AgentClientMetadata, AgentClientMetadataFailure>

    let origin: AgentRemoteOrigin
    /// The sign-ins waiting for the person, oldest first.
    private(set) var waiting: [AgentRemoteConsent] = []

    @ObservationIgnored private let issuer: AgentRemoteGrantIssuer
    @ObservationIgnored private let metadata: MetadataSource
    @ObservationIgnored private let raiseConsent: @MainActor () -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var authorizations: [String: Authorization] = [:]
    @ObservationIgnored private var codes: [Data: IssuedCode] = [:]
    @ObservationIgnored private var authorizeTimes: [Date] = []
    @ObservationIgnored private var tokenTimes: [Date] = []

    enum Limits {
        /// How long a sign-in waits for the person.
        static let waiting: TimeInterval = 600
        static let maxWaiting = 3
        static let authorizePerMinute = 10
        static let tokenPerMinute = 60
        /// How long a used code is remembered, so a second use is caught.
        static let usedCodeMemory: TimeInterval = 600
    }

    private struct Authorization {
        let consent: AgentRemoteConsent
        let request: AgentAuthorizationRequest
        let browserKeyHash: Data
        let expiresAt: Date
        var outcome: Outcome
    }

    private enum Outcome {
        case waiting
        case approved(code: String)
        case declined
        case delivered
    }

    private struct IssuedCode {
        let grant: AgentRemoteGrantRef
        let clientID: String
        let redirectURI: String
        let challenge: String
        let expiresAt: Date
        var usedAt: Date?
    }

    private static let cookiePrefix = "piru_wait_"
    private static let codeScheme = "piru_ac_"

    init(
        origin: AgentRemoteOrigin,
        issuer: AgentRemoteGrantIssuer,
        metadata: @escaping MetadataSource,
        raiseConsent: @escaping @MainActor () -> Void,
        now: @escaping @MainActor () -> Date = { .now },
    ) {
        self.origin = origin
        self.issuer = issuer
        self.metadata = metadata
        self.raiseConsent = raiseConsent
        self.now = now
    }

    // MARK: /oauth/authorize

    func authorize(query: Substring) async -> HTTPResponse {
        let started = now()
        purge(at: started)
        guard Self.admit(&authorizeTimes, limit: Limits.authorizePerMinute, at: started) else {
            return .page(429, title: String(localized: "Too Many Sign-Ins"), message: String(localized: "Piru is refusing sign-ins for a minute. Try again shortly."))
        }
        let parameters: [String: String]
        switch AgentFormParameters.parse(query) {
        case let .success(value): parameters = value
        case .failure: return Self.refusalPage(String(localized: "The sign-in request is malformed."))
        }
        let request: AgentAuthorizationRequest
        switch AgentAuthorization.read(parameters, resource: origin.resource) {
        case let .success(value):
            request = value
        case let .failure(.page(reason)):
            return Self.refusalPage(reason)
        case let .failure(.redirect(clientID, redirectURI, state, error)):
            // The error goes to the redirect only once the client's own
            // document lists it; otherwise the browser is told.
            guard case let .success(client) = await metadata(clientID), client.allows(redirectURI) else {
                return Self.refusalPage(error.description)
            }
            return .redirect(AgentAuthorization.failure(redirectURI, error, state: state, issuer: origin.value))
        }
        let client: AgentClientMetadata
        switch await metadata(request.clientID) {
        case let .success(value): client = value
        case let .failure(failure): return Self.refusalPage(Self.describe(failure, clientID: request.clientID))
        }
        guard client.allows(request.redirectURI) else {
            return Self.refusalPage(String(localized: "The client's metadata does not list this redirect_uri."))
        }
        let arrived = now()
        purge(at: arrived)
        guard waiting.count < Limits.maxWaiting else {
            return .redirect(AgentAuthorization.failure(
                request.redirectURI, .temporarilyUnavailable, state: request.state, issuer: origin.value,
            ))
        }
        let id = AgentToken.base64URL(AgentToken.randomBytes(16))
        let browserKey = AgentToken.base64URL(AgentToken.randomBytes(32))
        let consent = AgentRemoteConsent(
            id: id, clientName: client.clientName, clientID: client.clientID, clientHost: client.host,
            redirectHost: URLComponents(string: request.redirectURI)?.host ?? request.redirectURI,
            redirectIsLoopback: AgentRedirectURI.isLoopback(request.redirectURI),
            requestedScopes: request.scopes, createdAt: arrived,
        )
        authorizations[id] = Authorization(
            consent: consent, request: request, browserKeyHash: AgentToken.hash(browserKey),
            expiresAt: arrived.addingTimeInterval(Limits.waiting), outcome: .waiting,
        )
        waiting.append(consent)
        raiseConsent()
        var page = Self.waitingPage(id: id, consent: consent)
        page.headers.append((
            "Set-Cookie",
            "\(Self.cookiePrefix)\(id)=\(browserKey); Path=\(AgentRemotePath.authorizeWait); Max-Age=\(Int(Limits.waiting)); Secure; HttpOnly; SameSite=Lax",
        ))
        return page
    }

    // MARK: /oauth/authorize/wait

    /// Where the browser waits for the person's answer. `cookies` is the
    /// request's Cookie field.
    func wait(query: Substring, cookies: String?) -> HTTPResponse {
        let current = now()
        purge(at: current)
        guard case let .success(parameters) = AgentFormParameters.parse(query), let id = parameters["request"],
              var authorization = authorizations[id]
        else {
            return .page(404, title: String(localized: "Sign-In Ended"), message: String(localized: "This sign-in is over. Start again from your agent."))
        }
        guard let key = Self.cookie(Self.cookiePrefix + id, in: cookies),
              AgentToken.constantTimeEquals(AgentToken.hash(key), authorization.browserKeyHash)
        else {
            return .page(403, title: String(localized: "Wrong Browser"), message: String(localized: "Open this page in the browser that started the sign-in."))
        }
        let request = authorization.request
        switch authorization.outcome {
        case .waiting:
            return Self.waitingPage(id: id, consent: authorization.consent)
        case let .approved(code):
            authorization.outcome = .delivered
            authorizations[id] = authorization
            return .redirect(AgentAuthorization.success(request.redirectURI, code: code, state: request.state, issuer: origin.value))
        case .declined:
            authorizations[id] = nil
            return .redirect(AgentAuthorization.failure(request.redirectURI, .accessDenied, state: request.state, issuer: origin.value))
        case .delivered:
            return .page(200, title: String(localized: "Signed In"), message: String(localized: "You can close this tab."))
        }
    }

    // MARK: The person's answer

    /// Approve sign-in `id` with what the person chose, or decline it with
    /// `nil`. Approving makes the grant; its tokens come with the code's exchange.
    func answer(_ id: String, with draft: AgentGrantDraft?) {
        let current = now()
        purge(at: current)
        waiting.removeAll { $0.id == id }
        guard var authorization = authorizations[id], case .waiting = authorization.outcome else { return }
        let request = authorization.request
        let client = AgentRemoteClient(
            clientID: request.clientID, clientName: authorization.consent.clientName,
            redirectURI: request.redirectURI, resource: origin.resource,
        )
        guard let draft, let grant = issuer.approveRemote(draft, client: client, now: current) else {
            authorization.outcome = .declined
            authorizations[id] = authorization
            return
        }
        let code = Self.codeScheme + AgentToken.base64URL(AgentToken.randomBytes(32))
        codes[AgentToken.hash(code)] = IssuedCode(
            grant: grant, clientID: request.clientID, redirectURI: request.redirectURI, challenge: request.codeChallenge,
            expiresAt: current.addingTimeInterval(AgentRemoteBinding.Lifetime.authorizationCode),
        )
        authorization.outcome = .approved(code: code)
        authorizations[id] = authorization
        Task(name: "Lapse an unexchanged code") { [weak self] in
            try? await Task.sleep(for: .seconds(AgentRemoteBinding.Lifetime.authorizationCode + 1))
            guard let self else { return }
            purge(at: now())
        }
    }

    // MARK: /oauth/token

    func token(_ body: Data) -> HTTPResponse {
        let current = now()
        purge(at: current)
        guard Self.admit(&tokenTimes, limit: Limits.tokenPerMinute, at: current) else {
            return AgentTokenRequest.refusal(AgentOAuthError(code: "slow_down", description: "Too many token requests."))
        }
        let parameters: [String: String]
        switch AgentFormParameters.parse(body) {
        case let .success(value): parameters = value
        case let .failure(.repeated(name)): return AgentTokenRequest.refusal(.invalidRequest("\(name) appears more than once."))
        case .failure: return AgentTokenRequest.refusal(.invalidRequest("The body is not a valid form."))
        }
        switch AgentTokenRequest.read(parameters, resource: origin.resource) {
        case let .failure(error):
            return AgentTokenRequest.refusal(error)
        case let .success(.authorizationCode(code, redirectURI, clientID, verifier)):
            return exchange(code: code, redirectURI: redirectURI, clientID: clientID, verifier: verifier, at: current)
        case let .success(.refresh(token, clientID)):
            switch issuer.refreshRemote(token, clientID: clientID, resource: origin.resource, now: current) {
            case let .issued(tokens): return AgentTokenRequest.response(tokens)
            case .replayed: return AgentTokenRequest.refusal(.invalidGrant("This refresh token was already used; the agent must sign in again."))
            case .refused: return AgentTokenRequest.refusal(.invalidGrant("The refresh token is not valid."))
            }
        }
    }

    private func exchange(code: String, redirectURI: String, clientID: String, verifier: String, at current: Date) -> HTTPResponse {
        let hash = AgentToken.hash(code)
        guard code.hasPrefix(Self.codeScheme), var issued = codes[hash] else {
            return AgentTokenRequest.refusal(.invalidGrant("The code is not valid."))
        }
        guard issued.usedAt == nil else {
            // Someone else holds a copy of the code: whatever it bought is ended.
            issuer.revokeRemote(issued.grant)
            return AgentTokenRequest.refusal(.invalidGrant("The code was already used."))
        }
        issued.usedAt = current
        codes[hash] = issued
        guard issued.expiresAt > current, issued.clientID == clientID, issued.redirectURI == redirectURI,
              AgentPKCE.verify(verifier, against: issued.challenge),
              let tokens = issuer.issueRemoteTokens(issued.grant, now: current)
        else {
            issuer.discardRemote(issued.grant)
            return AgentTokenRequest.refusal(.invalidGrant("The code, its client, its redirect_uri or its verifier does not match."))
        }
        return AgentTokenRequest.response(tokens)
    }

    // MARK: Housekeeping

    /// Drop sign-ins and codes whose time is up. A code that lapsed unused
    /// takes its grant with it: no token of it ever worked.
    func purge(at current: Date) {
        for (id, authorization) in authorizations where authorization.expiresAt <= current {
            authorizations[id] = nil
        }
        waiting.removeAll { authorizations[$0.id] == nil }
        for (hash, issued) in codes {
            if let usedAt = issued.usedAt {
                if usedAt.addingTimeInterval(Limits.usedCodeMemory) <= current { codes[hash] = nil }
            } else if issued.expiresAt <= current {
                codes[hash] = nil
                issuer.discardRemote(issued.grant)
            }
        }
    }

    /// Drop every sign-in in progress: remote mode is turning off.
    func close() {
        for issued in codes.values where issued.usedAt == nil {
            issuer.discardRemote(issued.grant)
        }
        codes = [:]
        authorizations = [:]
        waiting = []
    }

    // MARK: Helpers

    private static func admit(_ times: inout [Date], limit: Int, at current: Date) -> Bool {
        times.removeAll { current.timeIntervalSince($0) >= 60 || $0 > current }
        guard times.count < limit else { return false }
        times.append(current)
        return true
    }

    private static func cookie(_ name: String, in field: String?) -> String? {
        guard let field else { return nil }
        for pair in field.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == name { return parts[1] }
        }
        return nil
    }

    private static func waitingPage(id: String, consent: AgentRemoteConsent) -> HTTPResponse {
        .page(
            200, title: String(localized: "Approve in Piru"),
            message: String(localized: "Open Piru on your Mac to approve or decline \(consent.clientName) (\(consent.clientHost)). This page moves on by itself once you answer."),
            refreshTo: "\(AgentRemotePath.authorizeWait)?request=\(id)",
        )
    }

    private static func refusalPage(_ reason: String) -> HTTPResponse {
        .page(400, title: String(localized: "Sign-In Refused"), message: reason)
    }

    private static func describe(_ failure: AgentClientMetadataFailure, clientID: String) -> String {
        let host = URL(string: clientID)?.host() ?? clientID
        return switch failure {
        case .busy: String(localized: "Piru is checking other sign-ins. Try again in a moment.")
        case .timedOut: String(localized: "\(host) took too long to send its metadata.")
        default: String(localized: "Piru could not read a valid metadata document from \(host).")
        }
    }
}
