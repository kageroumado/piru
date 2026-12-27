import Foundation

/// One tool as every transport sees it: what it is called, what it takes and
/// returns, what a grant needs to call it, and the handler behind it.
@MainActor
struct AgentTool {
    /// The hints a client reads before calling. Every tool works on this
    /// device's journal and catalog alone, so `openWorldHint` is always false.
    nonisolated struct Annotations: Codable, Equatable, Sendable {
        let readOnlyHint: Bool
        let destructiveHint: Bool
        let idempotentHint: Bool
        let openWorldHint: Bool

        static let reading = Annotations(readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
        /// A write adds a row and changes none: calling it twice adds two.
        static let appending = Annotations(readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)
    }

    let name: String
    let title: String
    let description: String
    let input: AgentSchema
    /// The result's shape, `_meta` included.
    let output: AgentSchema
    let annotations: Annotations
    /// The scopes a grant must hold for the tool to be listed and called.
    /// A handler asks for the optional ones itself (``AgentCall/includes(_:redacting:)``).
    let requiredScopes: Set<AgentScope>
    /// The write the tool makes; `nil` for a read.
    let writeTool: AgentWriteTool?
    let run: @MainActor (AgentCall, AgentJSON) async throws -> AgentJSON

    /// A tool whose handler takes a decoded `Input` and returns an encodable
    /// `Output`. `output` lists the result's own members; `_meta` is added.
    init<Input: Decodable>(
        _ name: String,
        title: String,
        description: String,
        scopes: Set<AgentScope>,
        writes writeTool: AgentWriteTool? = nil,
        input: [AgentSchema.Field],
        output: [AgentSchema.Field],
        run handler: @escaping @MainActor (AgentCall, Input) async throws -> some Encodable,
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.input = .object(input)
        self.output = .object(output + [.required(AgentTool.metaKey, AgentMeta.schema)])
        annotations = writeTool == nil ? .reading : .appending
        requiredScopes = scopes
        self.writeTool = writeTool
        run = { call, arguments in
            let decoded: Input
            do {
                decoded = try arguments.decoded(as: Input.self)
            } catch {
                throw AgentError.invalid("The arguments do not fit this tool's input schema.")
            }
            return try await AgentJSON.encoding(handler(call, decoded))
        }
    }

    static let metaKey = "_meta"

    /// Whether `grant` may call the tool at all.
    func isAllowed(by grant: AgentGrant) -> Bool {
        if let writeTool { return grant.allowsWrite(writeTool) }
        return requiredScopes.isSubset(of: grant.scopes)
    }

    /// Why `grant` may not call the tool, or `nil` when it may.
    func refusal(for grant: AgentGrant) -> AgentError? {
        if let writeTool, !grant.allowsWrite(writeTool) { return .writeDenied(writeTool) }
        if let missing = requiredScopes.subtracting(grant.scopes).min(by: { $0.rawValue < $1.rawValue }) {
            return .scopeDenied(missing)
        }
        return nil
    }

    /// The names of `arguments`' members that the input schema declares,
    /// sorted: what the activity log keeps of a call. A member the schema does
    /// not know is left out, so nothing an agent types as a key is stored.
    func parameterKeys(in arguments: AgentJSON) -> [String] {
        guard case let .object(fields) = input, case let .object(members) = arguments else { return [] }
        return fields.map(\.name).filter { members[$0] != nil }.sorted()
    }

    var descriptor: AgentToolDescriptor {
        AgentToolDescriptor(
            name: name, title: title, description: description,
            inputSchema: input.jsonSchema, outputSchema: output.jsonSchema, annotations: annotations,
        )
    }
}

/// A tool as `tools/list` returns it.
nonisolated struct AgentToolDescriptor: Codable, Equatable, Sendable {
    let name: String
    let title: String
    let description: String
    let inputSchema: AgentJSON
    let outputSchema: AgentJSON
    let annotations: AgentTool.Annotations
}

/// A resource as `resources/list` returns it.
nonisolated struct AgentResourceDescriptor: Codable, Equatable, Sendable {
    let uri: String
    let name: String
    let title: String
    let description: String
    let mimeType: String
}

/// What a call came to: the structured content of a success, or a coded refusal.
nonisolated enum AgentToolResult: Equatable, Sendable {
    case success(AgentJSON)
    case failure(AgentError)

    /// Whether a transport marks the result `isError`.
    var isError: Bool {
        if case .failure = self { return true }
        return false
    }

    /// The result's `structuredContent`: the payload, or
    /// `{ "error": { "code", "message", "retryable" } }`.
    var structuredContent: AgentJSON {
        switch self {
        case let .success(content): content
        case let .failure(error): error.json
        }
    }

    var error: AgentError? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

/// Every tool and resource, by name. The catalog the pipeline
/// (``AgentPolicyEnforcer``) looks a call up in.
@MainActor
struct AgentToolRegistry {
    let tools: [AgentTool]
    let resources: [AgentResource]

    /// The tools and resources Piru ships.
    static let standard = AgentToolRegistry(
        tools: [
            AgentActiveState.tool,
            AgentRecentSessions.tool,
            AgentSearchEntries.tool,
            AgentTolerance.tool,
            AgentUsageInsights.tool,
            AgentSimulateDose.tool,
            AgentLookupSubstance.tool,
            AgentInventorySchedule.tool,
            AgentLogDose.tool,
            AgentAddSessionNote.tool,
            AgentRestockInventory.tool,
        ],
        resources: AgentResources.all,
    )

    func tool(named name: String) -> AgentTool? {
        tools.first { $0.name == name }
    }

    func resource(at uri: String) -> AgentResource? {
        resources.first { $0.uri == uri }
    }

    /// The tools `grant` may call: `tools/list` shows these and no others.
    func tools(for grant: AgentGrant) -> [AgentTool] {
        tools.filter { $0.isAllowed(by: grant) }
    }

    /// The resources `grant` may read.
    func resources(for grant: AgentGrant) -> [AgentResource] {
        resources.filter { $0.requiredScopes.isSubset(of: grant.scopes) }
    }
}

/// What a resource read returns: a JSON document or a Markdown page.
nonisolated enum AgentResourceContent: Equatable, Sendable {
    case json(AgentJSON)
    case markdown(String)

    var mimeType: String {
        switch self {
        case .json: "application/json"
        case .markdown: "text/markdown"
        }
    }

    /// The content as the text of a resource's `contents` entry.
    var text: String {
        switch self {
        case let .json(value): value.text
        case let .markdown(page): page
        }
    }
}

/// What a resource read came to.
nonisolated enum AgentResourceResult: Equatable, Sendable {
    case success(AgentResourceContent)
    case failure(AgentError)

    var error: AgentError? {
        if case let .failure(error) = self { return error }
        return nil
    }

    var content: AgentResourceContent? {
        if case let .success(content) = self { return content }
        return nil
    }
}

/// A document an agent reads by address.
@MainActor
struct AgentResource {
    /// Where a resource's content comes from.
    enum Reader {
        /// Read from the journal, through the whole pipeline.
        case journal(@MainActor (AgentCall) async throws -> AgentResourceContent)
        /// Built from the grant alone. It reads nothing of the journal, so
        /// it answers while Piru is locked.
        case grant(@MainActor (AgentGrant, Date, AgentToolRegistry) -> AgentResourceContent)
    }

    let uri: String
    let name: String
    let title: String
    let description: String
    let mimeType: String
    let requiredScopes: Set<AgentScope>
    let reader: Reader

    var descriptor: AgentResourceDescriptor {
        AgentResourceDescriptor(uri: uri, name: name, title: title, description: description, mimeType: mimeType)
    }
}
