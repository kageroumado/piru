import CryptoKit
import Foundation

// The OAuth 2.1 rules remote mode's authorization server keeps, apart from
// its state so a test reaches each one: parameter decoding, the
// authorization request, PKCE, the token request, and the responses.

/// `application/x-www-form-urlencoded` parameters, read strictly: each name at
/// most once, a bounded count and size, and UTF-8 throughout.
nonisolated enum AgentFormParameters {
    enum Problem: Error, Equatable {
        case malformed
        case repeated(String)
        case tooLarge
    }

    private enum Limits {
        static let parameters = 32
        static let nameBytes = 64
        static let valueBytes = 4_096
    }

    static func parse(_ text: Substring) -> Result<[String: String], Problem> {
        var parameters: [String: String] = [:]
        guard !text.isEmpty else { return .success(parameters) }
        let pairs = text.split(separator: "&", omittingEmptySubsequences: false)
        guard pairs.count <= Limits.parameters else { return .failure(.tooLarge) }
        for pair in pairs {
            guard !pair.isEmpty else { continue }
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = decode(parts[0]), !name.isEmpty, let value = decode(parts.count == 2 ? parts[1] : "") else {
                return .failure(.malformed)
            }
            guard name.utf8.count <= Limits.nameBytes, value.utf8.count <= Limits.valueBytes else { return .failure(.tooLarge) }
            guard parameters[name] == nil else { return .failure(.repeated(name)) }
            parameters[name] = value
        }
        return .success(parameters)
    }

    /// The parameters of a request body, which must be UTF-8 with no NUL.
    static func parse(_ body: Data) -> Result<[String: String], Problem> {
        guard MCPWire.isPlainUTF8(body), let text = String(bytes: body, encoding: .utf8) else { return .failure(.malformed) }
        return parse(text[...])
    }

    /// One percent-encoded component, `+` read as a space. Control
    /// characters are refused once decoded.
    private static func decode(_ component: Substring) -> String? {
        guard component.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return nil }
        guard let decoded = component.replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
              !decoded.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { return nil }
        return decoded
    }

    /// `parameters` as form text, in the order given.
    static func encode(_ parameters: [(String, String)]) -> String {
        parameters.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }
}

/// An OAuth error code with its description, as RFC 6749 names them.
nonisolated struct AgentOAuthError: Error, Equatable, Sendable {
    let code: String
    let description: String

    static func invalidRequest(_ description: String) -> AgentOAuthError {
        AgentOAuthError(code: "invalid_request", description: description)
    }

    static func invalidGrant(_ description: String) -> AgentOAuthError {
        AgentOAuthError(code: "invalid_grant", description: description)
    }

    static func invalidTarget(_ description: String) -> AgentOAuthError {
        AgentOAuthError(code: "invalid_target", description: description)
    }

    static let unsupportedResponseType = AgentOAuthError(
        code: "unsupported_response_type", description: "Piru issues authorization codes only.",
    )
    static let unsupportedGrantType = AgentOAuthError(
        code: "unsupported_grant_type", description: "Piru takes authorization_code and refresh_token.",
    )
    static let accessDenied = AgentOAuthError(code: "access_denied", description: "The person declined in Piru.")
    static let temporarilyUnavailable = AgentOAuthError(
        code: "temporarily_unavailable", description: "Piru has too many sign-ins waiting. Try again in a few minutes.",
    )
}

/// PKCE with S256, the only method Piru accepts.
nonisolated enum AgentPKCE {
    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
    private static let base64URL = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)

    /// An S256 challenge: 43 base64url characters, a SHA-256 digest.
    static func isChallenge(_ value: String) -> Bool {
        value.utf8.count == 43 && value.utf8.allSatisfy { base64URL.contains($0) }
    }

    /// A verifier as RFC 7636 §4.1 defines it.
    static func isVerifier(_ value: String) -> Bool {
        (43 ... 128).contains(value.utf8.count) && value.utf8.allSatisfy { unreserved.contains($0) }
    }

    static func challenge(for verifier: String) -> String {
        AgentToken.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Whether `verifier` answers `challenge`, compared in time that depends
    /// on the length alone.
    static func verify(_ verifier: String, against challenge: String) -> Bool {
        guard isVerifier(verifier) else { return false }
        return AgentToken.constantTimeEquals(Data(Self.challenge(for: verifier).utf8), Data(challenge.utf8))
    }
}

/// What a client asks of `/oauth/authorize`, once read.
nonisolated struct AgentAuthorizationRequest: Equatable, Sendable {
    let clientID: String
    let redirectURI: String
    let state: String?
    let codeChallenge: String
    /// The scopes asked for that Piru knows, in the order asked. Unknown
    /// ones are dropped: the person chooses on the sheet in any case.
    let scopes: [AgentScope]
}

nonisolated enum AgentAuthorization {
    /// A refusal at `/oauth/authorize`: shown as a page while the client and
    /// its redirect are not yet trusted, sent to the redirect after.
    enum Refusal: Error, Equatable {
        /// The client id or redirect is missing or malformed: nothing may be
        /// redirected to, so the browser is told.
        case page(String)
        /// The client id and redirect are well formed; whether the error may
        /// go to that redirect depends on the client's metadata.
        case redirect(clientID: String, redirectURI: String, state: String?, AgentOAuthError)
    }

    private enum Limits {
        static let stateBytes = 1_024
    }

    /// Read an authorization request's query. `resource` is the endpoint the
    /// token must be for: a request for any other is refused.
    static func read(_ parameters: [String: String], resource: String) -> Result<AgentAuthorizationRequest, Refusal> {
        guard let clientID = parameters["client_id"], AgentClientID.isValid(clientID) else {
            return .failure(.page(String(localized: "The sign-in names no valid client: its client_id must be the https URL of its metadata document.")))
        }
        guard let redirectURI = parameters["redirect_uri"], AgentRedirectURI.isValid(redirectURI) else {
            return .failure(.page(String(localized: "The sign-in names no valid redirect_uri: it must be an https address, or a loopback one.")))
        }
        let state = parameters["state"]
        let refuse = { (error: AgentOAuthError) in
            Result<AgentAuthorizationRequest, Refusal>.failure(.redirect(clientID: clientID, redirectURI: redirectURI, state: state, error))
        }
        if let state, state.utf8.count > Limits.stateBytes { return refuse(.invalidRequest("state is longer than 1 KiB.")) }
        guard parameters["response_type"] == "code" else {
            return parameters["response_type"] == nil ? refuse(.invalidRequest("response_type is required.")) : refuse(.unsupportedResponseType)
        }
        guard parameters["code_challenge_method"] == "S256" else {
            return refuse(.invalidRequest("code_challenge_method must be S256."))
        }
        guard let challenge = parameters["code_challenge"], AgentPKCE.isChallenge(challenge) else {
            return refuse(.invalidRequest("code_challenge must be a base64url SHA-256 digest."))
        }
        guard let requested = parameters["resource"] else {
            return refuse(.invalidTarget("resource is required, and must be \(resource)."))
        }
        guard requested == resource else { return refuse(.invalidTarget("Piru issues tokens for \(resource) only.")) }
        guard parameters["request"] == nil, parameters["request_uri"] == nil else {
            return refuse(AgentOAuthError(code: "request_not_supported", description: "Request objects are not supported."))
        }
        let scopes = (parameters["scope"] ?? "").split(separator: " ").compactMap { AgentScope(rawValue: String($0)) }
        return .success(AgentAuthorizationRequest(
            clientID: clientID, redirectURI: redirectURI, state: state, codeChallenge: challenge, scopes: scopes,
        ))
    }

    /// `redirectURI` with the response parameters added to its query, `iss`
    /// among them (RFC 9207).
    static func redirect(_ redirectURI: String, _ parameters: [(String, String)]) -> String {
        let added = AgentFormParameters.encode(parameters)
        guard var components = URLComponents(string: redirectURI) else { return redirectURI }
        components.fragment = nil
        components.percentEncodedQuery = [components.percentEncodedQuery, added].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "&")
        return components.string ?? redirectURI
    }

    static func success(_ redirectURI: String, code: String, state: String?, issuer: String) -> String {
        redirect(redirectURI, [("code", code)] + (state.map { [("state", $0)] } ?? []) + [("iss", issuer)])
    }

    static func failure(_ redirectURI: String, _ error: AgentOAuthError, state: String?, issuer: String) -> String {
        redirect(redirectURI, [("error", error.code), ("error_description", error.description)] + (state.map { [("state", $0)] } ?? []) + [("iss", issuer)])
    }
}

/// A token request, once read.
nonisolated enum AgentTokenRequest: Equatable, Sendable {
    case authorizationCode(code: String, redirectURI: String, clientID: String, verifier: String)
    case refresh(token: String, clientID: String)

    /// Read a token request's form. `resource` must be the endpoint, as the
    /// authorization request named it.
    static func read(_ parameters: [String: String], resource: String) -> Result<AgentTokenRequest, AgentOAuthError> {
        guard parameters["client_secret"] == nil, parameters["client_assertion"] == nil else {
            return .failure(AgentOAuthError(code: "invalid_client", description: "Piru's clients are public: they send no secret."))
        }
        guard let clientID = parameters["client_id"], !clientID.isEmpty else {
            return .failure(.invalidRequest("client_id is required."))
        }
        guard let requested = parameters["resource"] else {
            return .failure(.invalidTarget("resource is required, and must be \(resource)."))
        }
        guard requested == resource else { return .failure(.invalidTarget("Piru issues tokens for \(resource) only.")) }
        switch parameters["grant_type"] {
        case "authorization_code":
            guard let code = parameters["code"], let redirectURI = parameters["redirect_uri"], let verifier = parameters["code_verifier"] else {
                return .failure(.invalidRequest("code, redirect_uri and code_verifier are required."))
            }
            return .success(.authorizationCode(code: code, redirectURI: redirectURI, clientID: clientID, verifier: verifier))
        case "refresh_token":
            guard let token = parameters["refresh_token"] else { return .failure(.invalidRequest("refresh_token is required.")) }
            return .success(.refresh(token: token, clientID: clientID))
        case nil:
            return .failure(.invalidRequest("grant_type is required."))
        default:
            return .failure(.unsupportedGrantType)
        }
    }

    /// The body of a successful token response.
    static func response(_ tokens: AgentRemoteTokens) -> HTTPResponse {
        let body: AgentJSON = .object([
            "access_token": .string(tokens.accessToken),
            "token_type": .string("Bearer"),
            "expires_in": .integer(tokens.expiresIn),
            "refresh_token": .string(tokens.refreshToken),
            "scope": .string(tokens.scopes.map(\.rawValue).sorted().joined(separator: " ")),
        ])
        var response = HTTPResponse.oauthJSON(200, body)
        response.headers.append(("Pragma", "no-cache"))
        return response
    }

    /// An error from the token endpoint: 401 for a client Piru won't
    /// authenticate, 400 for anything else (RFC 6749 §5.2).
    static func refusal(_ error: AgentOAuthError) -> HTTPResponse {
        HTTPResponse.oauthJSON(error.code == "invalid_client" ? 401 : 400, .object([
            "error": .string(error.code), "error_description": .string(error.description),
        ]))
    }
}

extension HTTPResponse {
    /// A JSON document as the body.
    nonisolated static func oauthJSON(_ status: Int, _ body: AgentJSON) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "application/json")], body: Data(body.text.utf8))
    }

    /// A 302 to `location`, which the caller has checked against the client's metadata.
    nonisolated static func redirect(_ location: String) -> HTTPResponse {
        HTTPResponse(status: 302, headers: [("Location", location), ("Referrer-Policy", "no-referrer")])
    }

    /// A page for the person's browser: no script, no form, no frame, no
    /// referrer. `refreshTo` reloads it at that path after two seconds.
    /// A page of one title and one sentence, with `code` large under the
    /// sentence when there is one.
    nonisolated static func page(
        _ status: Int, title: String, message: String, code: String? = nil, refreshTo: String? = nil,
    ) -> HTTPResponse {
        let refresh = refreshTo.map { "<meta http-equiv=\"refresh\" content=\"2;url=\(AgentHTML.escape($0))\">" } ?? ""
        let shown = code.map { "<p class=\"code\">\(AgentHTML.escape($0))</p>" } ?? ""
        let html = """
        <!doctype html><html lang="en"><head><meta charset="utf-8">\(refresh)\
        <meta name="viewport" content="width=device-width,initial-scale=1"><title>\(AgentHTML.escape(title))</title>\
        <style>body{font:17px/1.5 -apple-system,system-ui,sans-serif;max-width:32em;margin:15vh auto;padding:0 1.5em;color:#222}\
        @media(prefers-color-scheme:dark){body{background:#111;color:#eee}}h1{font-size:1.4em}\
        .code{font:600 2.4em/1.2 ui-monospace,Menlo,monospace;letter-spacing:.12em;margin:1em 0}</style></head>\
        <body><h1>\(AgentHTML.escape(title))</h1><p>\(AgentHTML.escape(message))</p>\(shown)</body></html>
        """
        return HTTPResponse(status: status, headers: [
            ("Content-Type", "text/html; charset=utf-8"),
            ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; form-action 'none'"),
            ("X-Frame-Options", "DENY"),
            ("Referrer-Policy", "no-referrer"),
        ], body: Data(html.utf8))
    }
}

/// The code a sign-in's browser shows and the person types into Piru, so
/// the sheet approves the sign-in they started and no other: 8 characters
/// from an alphabet with no 0, O, 1, I or L, shown as `XXXX-XXXX`.
///
/// It is derived from the browser's own key, so the waiting page can show it
/// again on every reload while Piru keeps only hashes of both.
nonisolated enum AgentVerificationCode {
    static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")
    static let length = 8

    /// The code for the browser holding `browserKey`.
    static func derive(from browserKey: String) -> String {
        var code: [Character] = []
        var seed = Data("piru-verification-code:".utf8) + Data(browserKey.utf8)
        while code.count < length {
            let digest = Data(SHA256.hash(data: seed))
            // Bytes past the last whole multiple of the alphabet are skipped,
            // so every character is equally likely.
            let limit = UInt8(256 / alphabet.count * alphabet.count)
            for byte in digest where byte < limit && code.count < length {
                code.append(alphabet[Int(byte) % alphabet.count])
            }
            seed = digest
        }
        return String(code)
    }

    /// `code` as the page shows it.
    static func display(_ code: String) -> String {
        let middle = code.index(code.startIndex, offsetBy: length / 2)
        return "\(code[..<middle])-\(code[middle...])"
    }

    /// What the person typed, upper-cased with hyphens and spaces taken out,
    /// when it is a whole code; `nil` while it is anything else.
    static func normalize(_ typed: String) -> String? {
        let characters = typed.uppercased().filter { $0 != "-" && !$0.isWhitespace }
        guard characters.count == length, characters.allSatisfy(alphabet.contains) else { return nil }
        return String(characters)
    }

    /// The hash Piru keeps of a normalized code.
    static func hash(_ code: String) -> Data {
        AgentToken.hash("piru_vc_" + code)
    }
}

nonisolated enum AgentHTML {
    static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
