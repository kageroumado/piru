import Foundation
@testable import Piru

/// A pipeline that answers from fixed values, for the protocol layer and the
/// transports: one good token, two tools, one resource, and a record of what
/// was asked.
@MainActor
final class AgentHostStubBackend: AgentHostBackend {
    static let goodToken = "piru_ag_good-token-for-the-host-tests"
    /// The access token a remote grant holds, good only at ``remoteResource``.
    static let remoteToken = "piru_ag_remote-token-for-the-host-tests"
    static let remoteResource = "https://piru.example.org/mcp"

    var calls: [(name: String, arguments: AgentJSON)] = []
    var reads: [String] = []
    /// What a call to `piru_echo` waits for before it answers.
    var gate: (@MainActor () async -> Void)?
    var listRefusal: AgentError?

    func refusal(for caller: AgentCaller) -> AgentError? {
        switch caller {
        case let .token(token): token == Self.goodToken ? nil : .unauthorized
        case let .remote(token, resource): token == Self.remoteToken && resource == Self.remoteResource ? nil : .unauthorized
        case .shortcuts: .unauthorized
        }
    }

    func tools(for caller: AgentCaller) -> Result<[AgentToolDescriptor], AgentError> {
        if let refusal = refusal(for: caller) { return .failure(refusal) }
        if let listRefusal { return .failure(listRefusal) }
        return .success([
            AgentToolDescriptor(
                name: "piru_echo", title: "Echo", description: "Returns its arguments.",
                inputSchema: AgentSchema.object([.optional("text", .text(100))]).jsonSchema,
                outputSchema: AgentSchema.object([.required("echo", .dictionary(.anyString))]).jsonSchema,
                annotations: .reading,
            ),
            AgentToolDescriptor(
                name: "piru_fail", title: "Fail", description: "Refuses.",
                inputSchema: AgentSchema.object([]).jsonSchema,
                outputSchema: AgentSchema.object([]).jsonSchema,
                annotations: .reading,
            ),
        ])
    }

    func resources(for caller: AgentCaller) -> Result<[AgentResourceDescriptor], AgentError> {
        if let refusal = refusal(for: caller) { return .failure(refusal) }
        return .success([AgentResourceDescriptor(
            uri: "piru://agent/capabilities", name: "capabilities", title: "What this grant allows",
            description: "Scopes.", mimeType: "application/json",
        )])
    }

    func call(_ name: String, arguments: AgentJSON, caller: AgentCaller) async -> AgentToolResult {
        if let refusal = refusal(for: caller) { return .failure(refusal) }
        calls.append((name, arguments))
        switch name {
        case "piru_echo":
            await gate?()
            return .success(.object(["echo": arguments]))
        case "piru_fail":
            return .failure(.scopeDenied(.history))
        default:
            return .failure(.unknownTool(name))
        }
    }

    func read(resource uri: String, caller: AgentCaller) async -> AgentResourceResult {
        if let refusal = refusal(for: caller) { return .failure(refusal) }
        reads.append(uri)
        switch uri {
        case "piru://agent/capabilities": return .success(.json(.object(["scopes": .array([.string("reference")])])))
        case "piru://brief/current": return .failure(.scopeDenied(.active))
        default: return .failure(.notFound("There is no resource at that address."))
        }
    }
}

/// Request bodies as a client writes them.
enum MCPFixtures {
    static let meta: AgentJSON = .object([
        MCPProtocol.versionMember: .string(MCPProtocol.version),
        MCPProtocol.capabilitiesMember: .object([:]),
        "io.modelcontextprotocol/clientInfo": .object(["name": .string("test"), "version": .string("1")]),
    ])

    static func request(id: AgentJSON = .integer(1), _ method: String, _ params: [String: AgentJSON] = [:], meta: AgentJSON? = meta) -> AgentJSON {
        var params = params
        if let meta { params["_meta"] = meta }
        return .object(["jsonrpc": .string("2.0"), "id": id, "method": .string(method), "params": .object(params)])
    }

    static func line(_ message: AgentJSON) -> Data {
        Data(message.text.utf8)
    }
}
