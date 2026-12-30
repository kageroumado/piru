import Foundation

/// What the protocol layer asks of the pipeline. ``AgentPolicyEnforcer`` is
/// the one implementation in the app; a test hands a transport a stand-in.
/// Authentication, scopes, quotas, the lock and the activity log all happen
/// behind this line: the host never reads a journal.
@MainActor
protocol AgentHostBackend: AnyObject {
    /// `nil` when `caller`'s token names a live grant that answers where it
    /// was presented, or when that cannot be known yet (Piru paused, its
    /// files unreadable): the call itself then answers with the reason.
    /// `.unauthorized` otherwise.
    func refusal(for caller: AgentCaller) -> AgentError?
    func tools(for caller: AgentCaller) -> Result<[AgentToolDescriptor], AgentError>
    func resources(for caller: AgentCaller) -> Result<[AgentResourceDescriptor], AgentError>
    func call(_ name: String, arguments: AgentJSON, caller: AgentCaller) async -> AgentToolResult
    func read(resource uri: String, caller: AgentCaller) async -> AgentResourceResult
}

extension AgentPolicyEnforcer: AgentHostBackend {
    /// A listing is admitted the way every call is, and counts against
    /// nothing and is logged nowhere: it is the cheapest way to ask whether a
    /// token names a grant.
    func refusal(for caller: AgentCaller) -> AgentError? {
        if case let .failure(error) = tools(for: caller), error.code == .unauthorized { return error }
        return nil
    }
}

/// Answers one MCP request: checks its version and shape, hands it to the
/// pipeline, and shapes the result as revision `2026-07-28` defines it.
@MainActor
final class MCPDispatcher {
    /// Name and version, in every result's `_meta`.
    nonisolated struct ServerInfo: Equatable, Sendable {
        let name: String
        let title: String
        let version: String

        static let app = ServerInfo(
            name: "piru", title: "Piru",
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
        )

        var json: AgentJSON {
            .object(["name": .string(name), "title": .string(title), "version": .string(version)])
        }
    }

    private enum Caching {
        /// The server's own description changes only with the app.
        static let discoverTTLMs = 3_600_000
        /// What a grant may list changes when the person edits it in Piru,
        /// and no change notification is sent: a minute is the longest a
        /// client keeps a stale list.
        static let listTTLMs = 60_000
        /// A read answers from the journal as it is now.
        static let readTTLMs = 0
        static let maxURILength = 2_048
        static let maxNameLength = 200
    }

    /// For the language model, in English: what the server is and where its
    /// limits are written.
    static let instructions = """
    Piru is a personal journal of doses, sessions and medications, with a substance reference, on this Mac. \
    The tools read the person's journal only within the scopes they granted this agent; read \
    piru://agent/capabilities to see what this grant allows. Every number from Piru's models is an estimate, \
    not medical advice.
    """

    let backend: any AgentHostBackend
    let serverInfo: ServerInfo

    init(backend: any AgentHostBackend, serverInfo: ServerInfo = .app) {
        self.backend = backend
        self.serverInfo = serverInfo
    }

    /// The reply to `request` from `caller`.
    func handle(_ request: MCPRequest, caller: AgentCaller) async -> MCPReply {
        if let problem = Self.versionProblem(in: request) { return problem }
        switch request.method {
        case MCPMethod.discover:
            return result(request.id, [
                "supportedVersions": .array(MCPProtocol.supportedVersions.map(AgentJSON.string)),
                "capabilities": .object(["tools": .object([:]), "resources": .object([:])]),
                "instructions": .string(Self.instructions),
            ], ttlMs: Caching.discoverTTLMs, scope: "public")
        case MCPMethod.toolsList:
            if let problem = cursorProblem(request) { return problem }
            switch backend.tools(for: caller) {
            case let .success(tools):
                let listed = tools.compactMap { try? AgentJSON.encoding($0) }
                return result(request.id, ["tools": .array(listed)], ttlMs: Caching.listTTLMs, scope: "private")
            case let .failure(error):
                return .refusal(request.id, error)
            }
        case MCPMethod.resourcesList:
            if let problem = cursorProblem(request) { return problem }
            switch backend.resources(for: caller) {
            case let .success(resources):
                let listed = resources.compactMap { try? AgentJSON.encoding($0) }
                return result(request.id, ["resources": .array(listed)], ttlMs: Caching.listTTLMs, scope: "private")
            case let .failure(error):
                return .refusal(request.id, error)
            }
        case MCPMethod.resourceTemplatesList:
            if let problem = cursorProblem(request) { return problem }
            return result(request.id, ["resourceTemplates": .array([])], ttlMs: Caching.discoverTTLMs, scope: "public")
        case MCPMethod.toolsCall:
            return await callTool(request, caller: caller)
        case MCPMethod.resourcesRead:
            return await readResource(request, caller: caller)
        default:
            return .error(
                request.id, code: MCPErrorCode.methodNotFound,
                message: "Piru does not answer \"\(String(request.method.prefix(60)))\".", status: .notFound,
            )
        }
    }

    // MARK: Checks

    /// The error for a request whose `_meta` is missing a required field or
    /// names a version Piru does not speak; `nil` when it is in order. A
    /// legacy `initialize` is answered with the supported version, which may
    /// be the only line its client can show.
    static func versionProblem(in request: MCPRequest) -> MCPReply? {
        if request.method == MCPMethod.legacyInitialize {
            return unsupportedVersion(request.id, requested: request.params["protocolVersion"]?.stringValue ?? "")
        }
        guard let meta = request.meta, let version = meta[MCPProtocol.versionMember]?.stringValue else {
            return .error(
                request.id, code: MCPErrorCode.invalidParams,
                message: "Every request carries params._meta with \"\(MCPProtocol.versionMember)\" and \"\(MCPProtocol.capabilitiesMember)\".",
            )
        }
        guard MCPProtocol.supportedVersions.contains(version) else {
            return unsupportedVersion(request.id, requested: version)
        }
        guard meta[MCPProtocol.capabilitiesMember]?.objectValue != nil else {
            return .error(
                request.id, code: MCPErrorCode.invalidParams,
                message: "params._meta[\"\(MCPProtocol.capabilitiesMember)\"] must be an object.",
            )
        }
        return nil
    }

    nonisolated static func unsupportedVersion(_ id: MCPRequestID?, requested: String) -> MCPReply {
        .error(
            id, code: MCPErrorCode.unsupportedProtocolVersion,
            message: "Unsupported protocol version: Piru speaks MCP \(MCPProtocol.supportedVersions.joined(separator: ", ")).",
            data: .object([
                "supported": .array(MCPProtocol.supportedVersions.map(AgentJSON.string)),
                "requested": .string(String(requested.prefix(MCPProtocol.maxIDLength))),
            ]),
        )
    }

    /// Piru's lists fit one page, so it issues no cursor and takes none.
    private func cursorProblem(_ request: MCPRequest) -> MCPReply? {
        guard let cursor = request.params["cursor"], cursor != .null else { return nil }
        return .error(request.id, code: MCPErrorCode.invalidParams, message: "Piru's lists have one page; that cursor is not one it gave.")
    }

    // MARK: Calls

    private func callTool(_ request: MCPRequest, caller: AgentCaller) async -> MCPReply {
        guard let name = request.params["name"]?.stringValue, !name.isEmpty, name.count <= Caching.maxNameLength else {
            return .error(request.id, code: MCPErrorCode.invalidParams, message: "params.name must name a tool.")
        }
        let arguments: AgentJSON
        switch request.params["arguments"] {
        case nil, .null?: arguments = .object([:])
        case let .object(members)?: arguments = .object(members)
        default:
            return .error(request.id, code: MCPErrorCode.invalidParams, message: "params.arguments must be an object.")
        }
        let outcome = await backend.call(name, arguments: arguments, caller: caller)
        if let error = outcome.error, error.code == .unknownTool {
            return .error(request.id, code: MCPErrorCode.invalidParams, message: error.message)
        }
        let content = outcome.structuredContent
        var reply = result(request.id, [
            "content": .array([.object(["type": .string("text"), "text": .string(content.text)])]),
            "structuredContent": content,
            "isError": .bool(outcome.isError),
        ])
        reply.endsConnection = outcome.error?.code == .unauthorized
        return reply
    }

    private func readResource(_ request: MCPRequest, caller: AgentCaller) async -> MCPReply {
        guard let uri = request.params["uri"]?.stringValue, !uri.isEmpty, uri.count <= Caching.maxURILength else {
            return .error(request.id, code: MCPErrorCode.invalidParams, message: "params.uri must name a resource.")
        }
        switch await backend.read(resource: uri, caller: caller) {
        case let .success(content):
            let entry: AgentJSON = .object([
                "uri": .string(uri), "mimeType": .string(content.mimeType), "text": .string(content.text),
            ])
            return result(request.id, ["contents": .array([entry])], ttlMs: Caching.readTTLMs, scope: "private")
        case let .failure(error) where error.code == .notFound:
            return .error(
                request.id, code: MCPErrorCode.invalidParams, message: "Resource not found",
                data: .object(["uri": .string(uri)]),
            )
        case let .failure(error):
            return .refusal(request.id, error)
        }
    }

    // MARK: Shaping

    /// A complete result with this server's `_meta`, and the caching hints
    /// when the method's results are cacheable.
    private func result(
        _ id: MCPRequestID, _ members: [String: AgentJSON], ttlMs: Int? = nil, scope: String? = nil,
    ) -> MCPReply {
        var members = members
        members["resultType"] = .string("complete")
        members["_meta"] = .object([MCPProtocol.serverInfoMember: serverInfo.json])
        if let ttlMs { members["ttlMs"] = .integer(ttlMs) }
        if let scope { members["cacheScope"] = .string(scope) }
        return .result(id, members)
    }
}
