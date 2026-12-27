import Foundation

/// What remote mode answers behind the person's tunnel, and nothing else.
///
/// The listener is still on 127.0.0.1; the tunnel forwards the public origin
/// to it. Every request must name that origin in Host, and an Origin field,
/// when a browser sends one, must be that origin: a page anywhere else gets
/// nothing, and a request for another name (DNS rebinding) neither.
nonisolated enum AgentRemoteSite {
    /// Where a request with a passing head goes.
    enum Route: Equatable, Sendable {
        case refused(HTTPResponse)
        case document(AgentJSON)
        case authorize(query: String)
        case wait(query: String)
        case token
        case mcp(token: String)
    }

    private enum Limits {
        static let tokenBodyBytes = 8 * 1_024
    }

    /// The route of `head` at `origin`.
    static func route(_ head: HTTPRequestHead, origin: AgentRemoteOrigin) -> Route {
        guard let host = head.value("host"), origin.matchesHost(host) else {
            return .refused(.failure(403, "Piru answers only at \(origin.value)."))
        }
        if let field = head.value("origin"), !origin.matchesOrigin(field) {
            return .refused(.failure(403, "Piru answers no request made from another site."))
        }
        let parts = head.target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0])
        let query = parts.count == 2 ? String(parts[1]) : nil

        let getOnly = { (route: Route) -> Route in
            guard head.method == "GET" else { return methodNotAllowed("GET") }
            guard head.bodyLength == 0 else { return .refused(.failure(400, "A GET carries no body.")) }
            return route
        }
        switch path {
        case AgentRemotePath.resourceMetadata, AgentRemotePath.resourceMetadata + MCPHTTP.path:
            return query == nil ? getOnly(.document(AgentRemoteMetadata.protectedResource(origin))) : notFound
        case AgentRemotePath.authorizationServerMetadata:
            return query == nil ? getOnly(.document(AgentRemoteMetadata.authorizationServer(origin))) : notFound
        case AgentRemotePath.authorize:
            return getOnly(.authorize(query: query ?? ""))
        case AgentRemotePath.authorizeWait:
            return getOnly(.wait(query: query ?? ""))
        case AgentRemotePath.token:
            guard head.method == "POST" else { return methodNotAllowed("POST") }
            guard let type = head.value("content-type"),
                  type.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "application/x-www-form-urlencoded"
            else {
                return .refused(AgentTokenRequest.refusal(.invalidRequest("The body is application/x-www-form-urlencoded.")))
            }
            guard head.bodyLength <= Limits.tokenBodyBytes else { return .refused(.failure(413, "The body is larger than 8 KiB.")) }
            return .token
        case MCPHTTP.path:
            switch MCPHTTP.checkRequest(head, challenge: AgentRemoteMetadata.challenge(origin, invalid: false)) {
            case let .accepted(token): return .mcp(token: token)
            case let .refused(response): return .refused(response)
            }
        default:
            return notFound
        }
    }

    private static var notFound: Route {
        .refused(.failure(404, "There is nothing here."))
    }

    private static func methodNotAllowed(_ allowed: String) -> Route {
        var response = HTTPResponse.failure(405, "This address takes \(allowed).")
        response.headers.append(("Allow", allowed))
        return .refused(response)
    }

    /// The site for `origin`: documents answered at once, sign-ins by
    /// `server`, and MCP by `handler` for remote grants bound to the origin.
    static func site(origin: AgentRemoteOrigin, server: AgentOAuthServer, handler: AgentTransportHandler) -> AgentHTTPSite {
        AgentHTTPSite(
            admit: { head in
                switch route(head, origin: origin) {
                case let .refused(response): .refused(response)
                case .mcp: .read(maxBodyBytes: MCPProtocol.maxMessageBytes)
                case .token: .read(maxBodyBytes: Limits.tokenBodyBytes)
                case .document, .authorize, .wait: .read(maxBodyBytes: 0)
                }
            },
            respond: { head, body in
                switch route(head, origin: origin) {
                case let .refused(response):
                    return response
                case let .document(document):
                    return HTTPResponse.oauthJSON(200, document)
                case let .authorize(query):
                    return await server.authorize(query: query[...])
                case let .wait(query):
                    let cookies = head.values("cookie").joined(separator: "; ")
                    return await server.wait(query: query[...], cookies: cookies.isEmpty ? nil : cookies)
                case .token:
                    return await server.token(body)
                case let .mcp(token):
                    return await MCPHTTP.answer(body, head: head, caller: .remote(token, resource: origin.resource), handler: handler) { refusal in
                        MCPHTTP.unauthorized(refusal, challenge: AgentRemoteMetadata.challenge(origin, invalid: true))
                    }
                }
            },
        )
    }
}
