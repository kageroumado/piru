import Foundation

/// The constants of MCP revision `2026-07-28` that Piru speaks, and only that
/// revision: no `initialize` handshake, no sessions, every request carries its
/// version in `_meta`.
nonisolated enum MCPProtocol {
    static let version = "2026-07-28"
    static let supportedVersions = [version]

    static let versionMember = "io.modelcontextprotocol/protocolVersion"
    static let capabilitiesMember = "io.modelcontextprotocol/clientCapabilities"
    static let serverInfoMember = "io.modelcontextprotocol/serverInfo"

    /// The largest message either transport takes, in bytes of UTF-8.
    static let maxMessageBytes = 1 << 20
    /// The deepest nesting of arrays and objects a message may have. Every
    /// tool's arguments are a few levels deep; the limit keeps a hostile
    /// message from recursing the decoder off the end of the stack.
    static let maxDepth = 64
    /// The longest string a request `id` may be. It is echoed in the reply.
    static let maxIDLength = 200
    static let maxMethodLength = 200
}

/// JSON-RPC and MCP error codes. Piru's own refusals use a code outside the
/// JSON-RPC reserved range (-32768 to -32000), as the specification asks of
/// codes it does not define.
nonisolated enum MCPErrorCode {
    static let parseError = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let internalError = -32603
    static let headerMismatch = -32020
    static let unsupportedProtocolVersion = -32022
    /// Piru refused the request: `data` is `{ "code", "message", "retryable" }`
    /// with the code an agent reads (``AgentErrorCode``).
    static let piruRefusal = -31000
}

/// A request's `id`: a string or an integer, never `null`.
nonisolated enum MCPRequestID: Hashable, Sendable {
    case string(String)
    case integer(Int)

    var json: AgentJSON {
        switch self {
        case let .string(value): .string(value)
        case let .integer(value): .integer(value)
        }
    }

    /// The id `value` names, or `nil` when it is not a string or an integer
    /// a request may carry.
    init?(_ value: AgentJSON) {
        switch value {
        case let .string(text) where text.count <= MCPProtocol.maxIDLength: self = .string(text)
        case let .integer(number): self = .integer(number)
        default: return nil
        }
    }
}

nonisolated struct MCPRequest: Equatable, Sendable {
    let id: MCPRequestID
    let method: String
    let params: [String: AgentJSON]

    /// The request's `_meta`, when it is an object.
    var meta: [String: AgentJSON]? {
        params["_meta"]?.objectValue
    }

    /// The protocol version the request declares, when it declares one.
    var protocolVersion: String? {
        meta?[MCPProtocol.versionMember]?.stringValue
    }

    /// What the `Mcp-Name` header mirrors for this method: `params.name` for
    /// `tools/call` and `prompts/get`, `params.uri` for `resources/read`;
    /// `nil` for a method that has no name header.
    var mirroredName: MCPMirroredName {
        switch method {
        case MCPMethod.toolsCall, MCPMethod.promptsGet: .required(params["name"]?.stringValue)
        case MCPMethod.resourcesRead: .required(params["uri"]?.stringValue)
        default: .none
        }
    }
}

/// Whether a method's `Mcp-Name` header is required, and the body value it
/// must match (`nil` when the body lacks it).
nonisolated enum MCPMirroredName: Equatable, Sendable {
    case none
    case required(String?)
}

nonisolated struct MCPNotification: Equatable, Sendable {
    let method: String
    let params: [String: AgentJSON]

    /// The request a `notifications/cancelled` abandons.
    var cancelledRequest: MCPRequestID? {
        guard method == MCPMethod.cancelled, let id = params["requestId"] else { return nil }
        return MCPRequestID(id)
    }
}

/// The methods Piru answers, and the ones it names in a reply.
nonisolated enum MCPMethod {
    static let discover = "server/discover"
    static let toolsList = "tools/list"
    static let toolsCall = "tools/call"
    static let resourcesList = "resources/list"
    static let resourcesRead = "resources/read"
    static let resourceTemplatesList = "resources/templates/list"
    static let promptsGet = "prompts/get"
    static let cancelled = "notifications/cancelled"
    /// The handshake of the revisions before `2026-07-28`, refused with the
    /// supported version named.
    static let legacyInitialize = "initialize"
}

/// One line or body, read.
nonisolated enum MCPIncoming: Equatable, Sendable {
    case request(MCPRequest)
    case notification(MCPNotification)
    /// A JSON-RPC response sent by a client, which never sends one. Dropped
    /// unanswered, so two peers cannot answer each other's answers forever.
    case response
    /// Not a message Piru can act on: the error reply is ready to send.
    case malformed(MCPReply)
}

/// How a reply travels: the JSON-RPC message (none for a notification) and
/// the HTTP status the Streamable HTTP transport sends it with. The socket
/// transport ignores the status.
nonisolated struct MCPReply: Equatable, Sendable {
    nonisolated enum Status: Int, Sendable {
        case ok = 200
        case accepted = 202
        case badRequest = 400
        case unauthorized = 401
        case forbidden = 403
        case notFound = 404
    }

    let message: AgentJSON?
    let status: Status
    /// The socket transport closes the connection once this reply is
    /// written: the token no longer names a grant.
    var endsConnection = false

    /// The reply to a notification: nothing.
    static let none = MCPReply(message: nil, status: .accepted)

    static func result(_ id: MCPRequestID, _ result: [String: AgentJSON]) -> MCPReply {
        MCPReply(
            message: .object(["jsonrpc": .string("2.0"), "id": id.json, "result": .object(result)]),
            status: .ok,
        )
    }

    /// A JSON-RPC error. `id` is left out when the request's could not be read.
    static func error(
        _ id: MCPRequestID?, code: Int, message: String, data: AgentJSON? = nil, status: Status = .badRequest,
    ) -> MCPReply {
        var error: [String: AgentJSON] = ["code": .integer(code), "message": .string(message)]
        if let data { error["data"] = data }
        var members: [String: AgentJSON] = ["jsonrpc": .string("2.0"), "error": .object(error)]
        if let id { members["id"] = id.json }
        return MCPReply(message: .object(members), status: status)
    }

    /// Piru refused: the refusal's code, sentence and retry hint in `data`.
    static func refusal(_ id: MCPRequestID?, _ error: AgentError) -> MCPReply {
        let data = error.json["error"] ?? .null
        var reply = MCPReply.error(
            id, code: MCPErrorCode.piruRefusal, message: error.message, data: data,
            status: error.code == .unauthorized ? .unauthorized : .ok,
        )
        reply.endsConnection = error.code == .unauthorized
        return reply
    }

    /// The message as one line of compact JSON, without its newline. The
    /// encoder escapes every control character, so the line holds none.
    var line: Data? {
        guard let message else { return nil }
        return try? AgentJSON.makeEncoder().encode(message)
    }
}

// MARK: - Parsing

nonisolated enum MCPWire {
    /// Read one JSON-RPC message: a line of the socket transport or the body
    /// of an HTTP POST. Never throws and never traps; anything that is not a
    /// single well-formed message comes back as the error reply to send.
    static func parse(_ data: Data) -> MCPIncoming {
        guard data.count <= MCPProtocol.maxMessageBytes else {
            return .malformed(.error(nil, code: MCPErrorCode.invalidRequest, message: "The message is larger than 1 MiB."))
        }
        // The decoder sniffs UTF-16 and UTF-32 and skips a byte order mark;
        // the shape scan reads UTF-8 bytes. Only text both read alike gets
        // past here, so nesting cannot hide from the scan in another encoding.
        guard isPlainUTF8(data) else {
            return .malformed(.error(nil, code: MCPErrorCode.parseError, message: "A message is UTF-8 text with no byte order mark."))
        }
        switch JSONShape.scan(data, maxDepth: MCPProtocol.maxDepth) {
        case .tooDeep:
            return .malformed(.error(nil, code: MCPErrorCode.invalidRequest, message: "The message nests too deeply."))
        case .array:
            return .malformed(.error(
                nil, code: MCPErrorCode.invalidRequest, message: "Batches are not supported: send one JSON-RPC message at a time.",
            ))
        case .other:
            break
        }
        guard let value = try? AgentJSON.makeDecoder().decode(AgentJSON.self, from: data) else {
            return .malformed(.error(nil, code: MCPErrorCode.parseError, message: "The message is not valid JSON."))
        }
        return read(value)
    }

    /// Valid UTF-8 with no NUL byte and no byte order mark of any encoding.
    /// UTF-16 and UTF-32 text holds a NUL for every ASCII character; their
    /// byte order marks start with 0xFE, 0xFF or a NUL, none of which UTF-8
    /// text holds, and the UTF-8 mark is refused by name.
    static func isPlainUTF8(_ data: Data) -> Bool {
        guard !data.contains(0), !data.starts(with: [0xEF, 0xBB, 0xBF]) else { return false }
        return String(validating: data, as: UTF8.self) != nil
    }

    /// Read a message already decoded as JSON.
    static func read(_ value: AgentJSON) -> MCPIncoming {
        guard case let .object(members) = value else {
            return .malformed(.error(nil, code: MCPErrorCode.invalidRequest, message: "A message must be a JSON object."))
        }
        let hasID = members["id"] != nil
        let id = members["id"].flatMap(MCPRequestID.init)
        guard members["jsonrpc"] == .string("2.0") else {
            return .malformed(.error(id, code: MCPErrorCode.invalidRequest, message: "\"jsonrpc\" must be \"2.0\"."))
        }
        guard let methodValue = members["method"] else {
            if members["result"] != nil || members["error"] != nil { return .response }
            return .malformed(.error(id, code: MCPErrorCode.invalidRequest, message: "The message has no \"method\"."))
        }
        guard let method = methodValue.stringValue, !method.isEmpty, method.count <= MCPProtocol.maxMethodLength else {
            return .malformed(.error(id, code: MCPErrorCode.invalidRequest, message: "\"method\" must be a short string."))
        }
        if hasID, id == nil {
            return .malformed(.error(
                nil, code: MCPErrorCode.invalidRequest, message: "\"id\" must be a string or an integer, and never null.",
            ))
        }
        let params: [String: AgentJSON]
        switch members["params"] {
        case nil: params = [:]
        case let .object(object): params = object
        default:
            return .malformed(.error(id, code: MCPErrorCode.invalidParams, message: "\"params\" must be an object."))
        }
        guard let id else { return .notification(MCPNotification(method: method, params: params)) }
        return .request(MCPRequest(id: id, method: method, params: params))
    }
}

/// A look at a JSON text's structure before it is decoded: whether it is a
/// top-level array, and whether it nests deeper than a limit. One pass over
/// the bytes, aware of strings and their escapes.
nonisolated enum JSONShape: Equatable {
    case array
    case tooDeep
    case other

    static func scan(_ data: Data, maxDepth: Int) -> JSONShape {
        var depth = 0
        var inString = false
        var escaped = false
        var first: UInt8?
        for byte in data {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                continue
            case UInt8(ascii: "\""):
                inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                if depth > maxDepth { return .tooDeep }
            case UInt8(ascii: "]"), UInt8(ascii: "}"):
                depth -= 1
            default:
                break
            }
            if first == nil { first = byte }
        }
        return first == UInt8(ascii: "[") ? .array : .other
    }
}
