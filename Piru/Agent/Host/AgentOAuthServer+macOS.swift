import Foundation
import Observation

/// A sign-in the person has picked on the sheet by typing its code.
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
/// 0. The person arms one, with Connect an Agent in Settings (``arm(at:)``),
///    for five minutes or until one is approved. Unarmed, `/oauth/authorize`
///    refuses before it reads anything: no metadata fetch (which would tell
///    a stranger the Mac's address and let them aim it at any host), no
///    sheet, no notification, and only ``refusedUnarmed`` counts it.
/// 1. `GET /oauth/authorize` is checked, the client's metadata document is
///    fetched, and its redirect must be listed there exactly. The sheet is
///    raised, and the browser gets a page with a verification code
///    (``AgentVerificationCode``) and the words to type it into Piru. The
///    page has no form, so nothing in a browser can give the yes.
/// 2. The page reloads `/oauth/authorize/wait` every two seconds, with a
///    cookie only that browser holds; the code is derived from it, so only
///    that browser can show the code.
/// 3. The sheet names no sign-in until the person types a code that
///    matches one: anyone who knows the tunnel's address can start a
///    sign-in, and the code is what ties the yes to the one the person
///    started. Five wrong codes decline every sign-in waiting and refuse new
///    ones for five minutes.
/// 4. The person approves (choosing scopes and lookback) or declines.
///    Approving makes the grant; the next reload sends the browser to the
///    redirect with a code that lasts 60 seconds and works once, with
///    `state` and `iss`.
/// 5. `POST /oauth/token` exchanges the code, its verifier, the same
///    redirect and client, and the resource for an access token and a
///    refresh token. A code presented twice revokes the grant; a code that
///    lapses takes its unused grant with it.
@Observable
@MainActor
final class AgentOAuthServer {
    typealias MetadataSource = @MainActor (String) async -> Result<AgentClientMetadata, AgentClientMetadataFailure>

    /// What typing a code on the sheet found.
    enum CodeCheck: Equatable {
        /// Not yet a whole code; nothing was counted.
        case incomplete
        case matched(AgentRemoteConsent)
        case wrong(attemptsLeft: Int)
        /// Too many wrong codes: every sign-in waiting was declined.
        case locked
    }

    let origin: AgentRemoteOrigin
    /// How many sign-ins wait for the person. Which ones they are, the sheet
    /// learns only from a typed code (``check(code:)``).
    private(set) var waitingCount = 0
    /// Until when sign-ins are refused after too many wrong codes.
    private(set) var lockedUntil: Date?
    /// Until when a sign-in may start: the person armed one.
    private(set) var armedUntil: Date? {
        didSet { armings &+= 1 }
    }

    /// Moves on every arm, disarm, lockout and close, so a request that awaited across one is
    /// not let in by the arming that followed it.
    private var armings = 0
    /// Sign-ins refused because none was armed, counted and nothing more.
    private(set) var refusedUnarmed = 0

    @ObservationIgnored private let issuer: any AgentRemoteGrantIssuer
    @ObservationIgnored private let metadata: MetadataSource
    @ObservationIgnored private let raiseConsent: @MainActor () -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var authorizations: [String: Authorization] = [:]
    @ObservationIgnored private var codes: [Data: IssuedCode] = [:]
    @ObservationIgnored private var authorizeTimes: [Date] = []
    @ObservationIgnored private var failedTokenTimes: [Date] = []
    /// The last refresh's answer per grant, in memory only, for a client
    /// that never got it (``AgentRemoteRefresh/retry(grantID:)``).
    @ObservationIgnored private var lastRefresh: [UUID: (tokens: AgentRemoteTokens, at: Date)] = [:]
    @ObservationIgnored private var wrongCodeTimes: [Date] = []

    enum Limits {
        /// How long a sign-in waits for the person.
        static let waiting: TimeInterval = 600
        static let maxWaiting = 3
        static let authorizePerMinute = 10
        /// How long a sign-in stays armed.
        static let armed: TimeInterval = 300
        /// Failed token requests a minute; one that succeeds is never limited.
        static let failedTokensPerMinute = 60
        /// Wrong codes allowed across every sign-in within ``wrongCodeWindow``.
        static let wrongCodes = 5
        static let wrongCodeWindow: TimeInterval = 600
        /// How long sign-ins are refused after the last wrong code allowed.
        static let lockout: TimeInterval = 300
        /// How long a used code is remembered, so a second use is caught.
        static let usedCodeMemory: TimeInterval = 600
    }

    private struct Authorization {
        let consent: AgentRemoteConsent
        let request: AgentAuthorizationRequest
        let browserKeyHash: Data
        let codeHash: Data
        let expiresAt: Date
        var outcome: Outcome
        /// The person typed this sign-in's code: only then can it be approved.
        var picked = false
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
        issuer: any AgentRemoteGrantIssuer,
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

    /// Let one sign-in start within ``Limits/armed``.
    func arm(at current: Date? = nil) {
        let current = current ?? now()
        purge(at: current)
        armedUntil = current.addingTimeInterval(Limits.armed)
    }

    func disarm() {
        armedUntil = nil
    }

    func isArmed(at current: Date) -> Bool {
        armedUntil.map { $0 > current } ?? false
    }

    func authorize(query: Substring) async -> HTTPResponse {
        let started = now()
        purge(at: started)
        guard isArmed(at: started) else {
            refusedUnarmed += 1
            return .page(403, title: String(localized: "Not Ready for a Sign-In"), message: String(localized: "In Piru on your Mac, open Settings ▸ AI & Agents, choose Connect an Agent, then start the sign-in again."))
        }
        if let lockedUntil, lockedUntil > started {
            return .page(429, title: String(localized: "Too Many Sign-Ins"), message: String(localized: "Too many wrong codes were typed in Piru. Try again in a few minutes."))
        }
        let arming = armings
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
        case .failure: return Self.refusalPage(Self.unreachableClient)
        }
        guard client.allows(request.redirectURI) else {
            return Self.refusalPage(String(localized: "The client's metadata does not list this redirect_uri."))
        }
        let arrived = now()
        purge(at: arrived)
        // The fetch awaited: the person can have disarmed, a lockout can have begun, or remote
        // mode closed meanwhile.
        guard armings == arming, isArmed(at: arrived), lockedUntil.map({ $0 <= arrived }) ?? true else {
            return .page(403, title: String(localized: "Not Ready for a Sign-In"), message: String(localized: "In Piru on your Mac, open Settings ▸ AI & Agents, choose Connect an Agent, then start the sign-in again."))
        }
        guard waitingCount < Limits.maxWaiting else {
            return .redirect(AgentAuthorization.failure(
                request.redirectURI, .temporarilyUnavailable, state: request.state, issuer: origin.value,
            ))
        }
        let id = AgentToken.base64URL(AgentToken.randomBytes(16))
        var browserKey: String
        var codeHash: Data
        // Two sign-ins waiting never share a code.
        repeat {
            browserKey = AgentToken.base64URL(AgentToken.randomBytes(32))
            codeHash = AgentVerificationCode.hash(AgentVerificationCode.derive(from: browserKey))
        } while authorizations.values.contains { $0.codeHash == codeHash }
        let consent = AgentRemoteConsent(
            id: id, clientName: client.clientName, clientID: client.clientID, clientHost: client.host,
            redirectHost: URLComponents(string: request.redirectURI)?.host ?? request.redirectURI,
            redirectIsLoopback: AgentRedirectURI.isLoopback(request.redirectURI),
            requestedScopes: request.scopes, createdAt: arrived,
        )
        authorizations[id] = Authorization(
            consent: consent, request: request, browserKeyHash: AgentToken.hash(browserKey), codeHash: codeHash,
            expiresAt: arrived.addingTimeInterval(Limits.waiting), outcome: .waiting,
        )
        countWaiting()
        raiseConsent()
        var page = Self.waitingPage(id: id, consent: consent, browserKey: browserKey)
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
            return Self.waitingPage(id: id, consent: authorization.consent, browserKey: key)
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

    /// The sign-in whose code the person typed. A whole code that matches
    /// none counts against ``Limits/wrongCodes``; the last one allowed
    /// declines every sign-in waiting.
    func check(code typed: String) -> CodeCheck {
        let current = now()
        purge(at: current)
        if let lockedUntil, lockedUntil > current { return .locked }
        guard let code = AgentVerificationCode.normalize(typed) else { return .incomplete }
        let hash = AgentVerificationCode.hash(code)
        // Every waiting sign-in is compared, so the time taken says nothing
        // about which one matched.
        var found: String?
        for (id, authorization) in authorizations {
            if AgentToken.constantTimeEquals(hash, authorization.codeHash), case .waiting = authorization.outcome {
                found = id
            }
        }
        if let found, var authorization = authorizations[found] {
            authorization.picked = true
            authorizations[found] = authorization
            return .matched(authorization.consent)
        }
        wrongCodeTimes.removeAll { current.timeIntervalSince($0) >= Limits.wrongCodeWindow || $0 > current }
        wrongCodeTimes.append(current)
        guard wrongCodeTimes.count >= Limits.wrongCodes else {
            return .wrong(attemptsLeft: Limits.wrongCodes - wrongCodeTimes.count)
        }
        wrongCodeTimes = []
        lockedUntil = current.addingTimeInterval(Limits.lockout)
        disarm()
        declineAll()
        return .locked
    }

    /// Approve the sign-in `id`, picked by its code, with what the person
    /// chose. Returns `false` when it is no longer waiting (it lapsed or was
    /// answered) or was never picked. Approving makes the grant; its tokens
    /// come with the code's exchange.
    @discardableResult
    func approve(_ id: String, with draft: AgentGrantDraft) -> Bool {
        let current = now()
        purge(at: current)
        guard var authorization = authorizations[id], authorization.picked, case .waiting = authorization.outcome else {
            return false
        }
        let request = authorization.request
        let client = AgentRemoteClient(
            clientID: request.clientID, clientName: authorization.consent.clientName,
            redirectURI: request.redirectURI, resource: origin.resource,
        )
        guard let grant = issuer.approveRemote(draft, client: client, now: current) else {
            settle(id, as: .declined)
            return false
        }
        let code = Self.codeScheme + AgentToken.base64URL(AgentToken.randomBytes(32))
        codes[AgentToken.hash(code)] = IssuedCode(
            grant: grant, clientID: request.clientID, redirectURI: request.redirectURI, challenge: request.codeChallenge,
            expiresAt: current.addingTimeInterval(AgentRemoteBinding.Lifetime.authorizationCode),
        )
        authorization.outcome = .approved(code: code)
        authorizations[id] = authorization
        countWaiting()
        disarm()
        Task(name: "Lapse an unexchanged code") { [weak self] in
            try? await Task.sleep(for: .seconds(AgentRemoteBinding.Lifetime.authorizationCode + 1))
            guard let self else { return }
            purge(at: now())
        }
        return true
    }

    /// Decline the sign-in `id`. No code is needed to say no.
    func decline(_ id: String) {
        purge(at: now())
        guard let authorization = authorizations[id], case .waiting = authorization.outcome else { return }
        settle(id, as: .declined)
    }

    /// Decline every sign-in waiting: the person started none of them, or
    /// too many wrong codes were typed.
    func declineAll() {
        for (id, authorization) in authorizations {
            if case .waiting = authorization.outcome { settle(id, as: .declined) }
        }
    }

    private func settle(_ id: String, as outcome: Outcome) {
        authorizations[id]?.outcome = outcome
        countWaiting()
    }

    private func countWaiting() {
        let count = authorizations.values.count(where: { if case .waiting = $0.outcome { true } else { false } })
        if count != waitingCount { waitingCount = count }
    }

    // MARK: /oauth/token

    func token(_ body: Data) -> HTTPResponse {
        let current = now()
        purge(at: current)
        // Every request is answered on its merits first: a stranger's failed
        // requests must never hold up an agent with a valid code or token.
        let (response, succeeded) = answerToken(body, at: current)
        guard !succeeded else { return response }
        failedTokenTimes.removeAll { current.timeIntervalSince($0) >= 60 || $0 > current }
        failedTokenTimes.append(current)
        guard failedTokenTimes.count <= Limits.failedTokensPerMinute else {
            return AgentTokenRequest.refusal(AgentOAuthError(code: "slow_down", description: "Too many failed token requests."))
        }
        return response
    }

    private func answerToken(_ body: Data, at current: Date) -> (HTTPResponse, succeeded: Bool) {
        let parameters: [String: String]
        switch AgentFormParameters.parse(body) {
        case let .success(value): parameters = value
        case let .failure(.repeated(name)): return (AgentTokenRequest.refusal(.invalidRequest("\(name) appears more than once.")), false)
        case .failure: return (AgentTokenRequest.refusal(.invalidRequest("The body is not a valid form.")), false)
        }
        switch AgentTokenRequest.read(parameters, resource: origin.resource) {
        case let .failure(error):
            return (AgentTokenRequest.refusal(error), false)
        case let .success(.authorizationCode(code, redirectURI, clientID, verifier)):
            return exchange(code: code, redirectURI: redirectURI, clientID: clientID, verifier: verifier, at: current)
        case let .success(.refresh(token, clientID)):
            switch issuer.refreshRemote(token, clientID: clientID, resource: origin.resource, now: current) {
            case let .issued(tokens):
                lastRefresh[tokens.grantID] = (tokens, current)
                return (AgentTokenRequest.response(tokens), true)
            case let .retry(grantID):
                // The same pair, once: nothing new is made for a retry.
                guard let last = lastRefresh.removeValue(forKey: grantID),
                      current.timeIntervalSince(last.at) <= AgentRemoteBinding.Lifetime.retryGrace
                else { return (AgentTokenRequest.refusal(.invalidGrant("The refresh token is not valid.")), false) }
                return (AgentTokenRequest.response(last.tokens), true)
            case .replayed:
                return (AgentTokenRequest.refusal(.invalidGrant("This refresh token was already used; the agent must sign in again.")), false)
            case .refused:
                return (AgentTokenRequest.refusal(.invalidGrant("The refresh token is not valid.")), false)
            }
        }
    }

    private func exchange(
        code: String, redirectURI: String, clientID: String, verifier: String, at current: Date,
    ) -> (HTTPResponse, succeeded: Bool) {
        let hash = AgentToken.hash(code)
        guard code.hasPrefix(Self.codeScheme), var issued = codes[hash] else {
            return (AgentTokenRequest.refusal(.invalidGrant("The code is not valid.")), false)
        }
        guard issued.usedAt == nil else {
            // Someone else holds a copy of the code: whatever it bought is ended.
            issuer.revokeRemote(issued.grant)
            return (AgentTokenRequest.refusal(.invalidGrant("The code was already used.")), false)
        }
        issued.usedAt = current
        codes[hash] = issued
        guard issued.expiresAt > current, issued.clientID == clientID, issued.redirectURI == redirectURI,
              AgentPKCE.verify(verifier, against: issued.challenge),
              let tokens = issuer.issueRemoteTokens(issued.grant, now: current)
        else {
            issuer.discardRemote(issued.grant)
            return (AgentTokenRequest.refusal(.invalidGrant("The code, its client, its redirect_uri or its verifier does not match.")), false)
        }
        return (AgentTokenRequest.response(tokens), true)
    }

    // MARK: Housekeeping

    /// Drop sign-ins and codes whose time is up. A code that lapsed unused
    /// takes its grant with it: no token of it ever worked.
    func purge(at current: Date) {
        for (id, authorization) in authorizations where authorization.expiresAt <= current {
            authorizations[id] = nil
        }
        countWaiting()
        if let lockedUntil, lockedUntil <= current { self.lockedUntil = nil }
        if let armedUntil, armedUntil <= current { self.armedUntil = nil }
        lastRefresh = lastRefresh.filter { current.timeIntervalSince($0.value.at) <= AgentRemoteBinding.Lifetime.retryGrace }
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
        lastRefresh = [:]
        armedUntil = nil
        countWaiting()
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

    /// The page a sign-in's browser waits on, with the code only it can show.
    private static func waitingPage(id: String, consent: AgentRemoteConsent, browserKey: String) -> HTTPResponse {
        .page(
            200, title: String(localized: "Approve in Piru"),
            message: String(localized: "To let \(consent.clientName) (\(consent.clientHost)) in, type this code in Piru on your Mac. This page moves on by itself once you answer."),
            code: AgentVerificationCode.display(AgentVerificationCode.derive(from: browserKey)),
            refreshTo: "\(AgentRemotePath.authorizeWait)?request=\(id)",
        )
    }

    private static func refusalPage(_ reason: String) -> HTTPResponse {
        .page(400, title: String(localized: "Sign-In Refused"), message: reason)
    }

    /// One sentence for every way a metadata fetch fails: which way it
    /// failed would tell a stranger about the network behind the Mac.
    private static var unreachableClient: String {
        String(localized: "Piru could not get this agent's details. Try again from the agent.")
    }
}
