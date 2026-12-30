import Foundation

/// The public https origin a person's tunnel serves Piru at, as they typed it
/// in Settings: `https://piru.example.org`, with a port only when it is not
/// 443. Remote mode answers only requests whose Host names it, and every
/// URL Piru hands out (the MCP endpoint, the issuer, its metadata) is built
/// from it.
nonisolated struct AgentRemoteOrigin: Equatable, Sendable {
    /// Lowercased.
    let host: String
    /// `nil` for 443.
    let port: Int?

    enum Problem: Error, Equatable {
        case notHTTPS
        case malformed
        /// A path, query, fragment or user name: an origin has none.
        case notAnOrigin
        /// An IP literal, `localhost` or a name with no dot: no certificate
        /// authority vouches for one of those.
        case notAPublicName
    }

    private enum Constants {
        static let maxHostLength = 253
        static let nameCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-.".utf8)
    }

    /// The origin `text` names, or why it names none.
    static func parse(_ text: String) -> Result<AgentRemoteOrigin, Problem> {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("https://") else { return .failure(.notHTTPS) }
        guard text.utf8.count <= Constants.maxHostLength + 20, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }),
              let components = URLComponents(string: text), let rawHost = components.host, !rawHost.isEmpty
        else { return .failure(.malformed) }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else { return .failure(.notAnOrigin) }
        let host = rawHost.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= Constants.maxHostLength, host.utf8.allSatisfy({ Constants.nameCharacters.contains($0) }),
              labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
              !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }), labels.last.map({ !$0.allSatisfy(\.isNumber) }) ?? false,
              !host.hasSuffix(".localhost")
        else { return .failure(.notAPublicName) }
        var port = components.port
        if let value = port {
            guard (1 ... 65_535).contains(value) else { return .failure(.malformed) }
            if value == 443 { port = nil }
        }
        return .success(AgentRemoteOrigin(host: host, port: port))
    }

    /// `https://host[:port]`, with no trailing slash: the issuer.
    var value: String {
        port.map { "https://\(host):\($0)" } ?? "https://\(host)"
    }

    /// The MCP endpoint: the resource every token is bound to.
    var resource: String {
        value + MCPHTTP.path
    }

    var authorizationEndpoint: String {
        value + AgentRemotePath.authorize
    }

    var tokenEndpoint: String {
        value + AgentRemotePath.token
    }

    /// Where the protected resource metadata for ``resource`` is, by
    /// RFC 9728's rule: the well-known name inserted before the path.
    var resourceMetadataURL: String {
        value + AgentRemotePath.resourceMetadata + MCPHTTP.path
    }

    /// Whether a request's Host field names this origin. A tunnel passes on
    /// the name the client connected to.
    func matchesHost(_ field: String) -> Bool {
        let field = field.lowercased()
        if let port { return field == "\(host):\(port)" }
        return field == host || field == "\(host):443"
    }

    /// Whether a request's Origin field is this origin.
    func matchesOrigin(_ field: String) -> Bool {
        field.lowercased() == value
    }
}

/// The paths remote mode answers, besides ``MCPHTTP/path``.
nonisolated enum AgentRemotePath {
    static let resourceMetadata = "/.well-known/oauth-protected-resource"
    static let authorizationServerMetadata = "/.well-known/oauth-authorization-server"
    static let authorize = "/oauth/authorize"
    static let authorizeWait = "/oauth/authorize/wait"
    static let token = "/oauth/token"
}

/// The documents and challenge that tell a client how to sign in.
nonisolated enum AgentRemoteMetadata {
    /// The scopes a client asks for when it knows nothing else, and the
    /// sheet's starting choice: the substance reference and what is active.
    /// The person chooses on the sheet whatever is asked.
    static let defaultScopes: [AgentScope] = [.reference, .active]

    /// RFC 9728 protected resource metadata.
    static func protectedResource(_ origin: AgentRemoteOrigin) -> AgentJSON {
        .object([
            "resource": .string(origin.resource),
            "authorization_servers": .array([.string(origin.value)]),
            "scopes_supported": .array(defaultScopes.map { .string($0.rawValue) }),
            "bearer_methods_supported": .array([.string("header")]),
            "resource_name": .string("Piru"),
        ])
    }

    /// RFC 8414 authorization server metadata. Only what Piru does is listed:
    /// the code flow with S256, public clients known by their metadata
    /// document, and no registration endpoint.
    static func authorizationServer(_ origin: AgentRemoteOrigin) -> AgentJSON {
        .object([
            "issuer": .string(origin.value),
            "authorization_endpoint": .string(origin.authorizationEndpoint),
            "token_endpoint": .string(origin.tokenEndpoint),
            "response_types_supported": .array([.string("code")]),
            "response_modes_supported": .array([.string("query")]),
            "grant_types_supported": .array([.string("authorization_code"), .string("refresh_token")]),
            "code_challenge_methods_supported": .array([.string("S256")]),
            "token_endpoint_auth_methods_supported": .array([.string("none")]),
            "scopes_supported": .array(AgentScope.allCases.map { .string($0.rawValue) }),
            "client_id_metadata_document_supported": .bool(true),
            "authorization_response_iss_parameter_supported": .bool(true),
        ])
    }

    /// The `WWW-Authenticate` value of a 401 from the MCP endpoint. `invalid`
    /// is set when a token was presented and refused.
    static func challenge(_ origin: AgentRemoteOrigin, invalid: Bool) -> String {
        var parameters = [
            "resource_metadata=\"\(origin.resourceMetadataURL)\"",
            "scope=\"\(defaultScopes.map(\.rawValue).joined(separator: " "))\"",
        ]
        if invalid {
            parameters.insert("error=\"invalid_token\"", at: 0)
        }
        return "Bearer " + parameters.joined(separator: ", ")
    }
}
