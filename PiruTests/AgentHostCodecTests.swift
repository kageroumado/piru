import Foundation
import Testing
@testable import Piru

/// The MCP `2026-07-28` layer in front of the pipeline: what it parses, what
/// it refuses before the pipeline sees anything, and the shape of every reply.
@Suite("Agent host — protocol")
@MainActor
struct AgentHostCodecTests {
    private let backend = AgentHostStubBackend()
    private var dispatcher: MCPDispatcher {
        MCPDispatcher(backend: backend, serverInfo: .init(name: "piru", title: "Piru", version: "9.9"))
    }

    private let caller = AgentCaller.token(AgentHostStubBackend.goodToken)

    private func request(_ message: AgentJSON) throws -> MCPRequest {
        guard case let .request(request) = MCPWire.read(message) else {
            Issue.record("Not read as a request: \(message.text)")
            throw CancellationError()
        }
        return request
    }

    private func reply(_ message: AgentJSON, caller: AgentCaller? = nil) async throws -> MCPReply {
        try await dispatcher.handle(request(message), caller: caller ?? self.caller)
    }

    private func errorCode(_ reply: MCPReply) -> Int? {
        reply.message?["error"]?["code"]?.intValue
    }

    private func malformedCode(_ text: String) -> Int? {
        guard case let .malformed(reply) = MCPWire.parse(Data(text.utf8)) else { return nil }
        return errorCode(reply)
    }

    // MARK: Parsing

    @Test
    func `Text that is not JSON is a parse error with no id`() {
        guard case let .malformed(reply) = MCPWire.parse(Data("{\"jsonrpc\": \"2.0\", ".utf8)) else {
            Issue.record("Parsed")
            return
        }
        #expect(errorCode(reply) == MCPErrorCode.parseError)
        #expect(reply.message?["id"] == nil)
        #expect(malformedCode("") == MCPErrorCode.parseError)
        #expect(malformedCode("\u{FF}\u{FE}") == MCPErrorCode.parseError)
    }

    @Test
    func `Invalid UTF-8 is a parse error, never a trap`() {
        let bytes = Data([0x7B, 0x22, 0xC3, 0x28, 0x22, 0x3A, 0x31, 0x7D])
        guard case let .malformed(reply) = MCPWire.parse(bytes) else {
            Issue.record("Parsed")
            return
        }
        #expect(errorCode(reply) == MCPErrorCode.parseError)
    }

    @Test
    func `Nesting cannot hide in another encoding from the depth check`() {
        let nested = String(repeating: "[", count: MCPProtocol.maxDepth + 10)
            + String(repeating: "]", count: MCPProtocol.maxDepth + 10)
        // U+2200 is 0x22 0x00 in UTF-16BE: a quote to a byte scanner, which
        // then reads every bracket after it as text.
        let text = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\",\"params\":{\"\u{2200}\":\(nested)}}"
        for encoding in [String.Encoding.utf16BigEndian, .utf16LittleEndian, .utf16, .utf32BigEndian, .utf32] {
            let data = Data(text.data(using: encoding) ?? Data())
            guard case let .malformed(reply) = MCPWire.parse(data) else {
                Issue.record("Read as a message in \(encoding)")
                continue
            }
            #expect(errorCode(reply) == MCPErrorCode.parseError)
        }
        guard case let .malformed(reply) = MCPWire.parse(Data(text.utf8)) else {
            Issue.record("Read as a message in UTF-8")
            return
        }
        #expect(errorCode(reply) == MCPErrorCode.invalidRequest)
        // A byte order mark, a NUL: refused even around a message that is otherwise fine.
        let fine = MCPFixtures.request("tools/list").text
        #expect(malformedCode("\u{FEFF}" + fine) == MCPErrorCode.parseError)
        #expect(malformedCode(fine + "\u{0}") == MCPErrorCode.parseError)
    }

    @Test
    func `A batch is refused: the revision has none`() {
        let text = "[" + MCPFixtures.request("tools/list").text + "]"
        #expect(malformedCode(text) == MCPErrorCode.invalidRequest)
        #expect(malformedCode("  \n[]") == MCPErrorCode.invalidRequest)
    }

    @Test
    func `A message larger than 1 MiB is refused before it is decoded`() {
        let filler = String(repeating: "a", count: MCPProtocol.maxMessageBytes)
        #expect(malformedCode("{\"x\":\"\(filler)\"}") == MCPErrorCode.invalidRequest)
    }

    @Test
    func `Deep nesting is refused before the decoder recurses`() {
        let deep = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"x\",\"params\":{\"a\":\(deep)}}") == MCPErrorCode.invalidRequest)
        // Brackets inside a string are text, not nesting.
        let quoted = String(repeating: "[", count: 1_000)
        let message = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\",\"params\":{\"cursor\":\"\(quoted)\\\"\"}}"
        guard case .request = MCPWire.parse(Data(message.utf8)) else {
            Issue.record("A string of brackets was read as nesting")
            return
        }
    }

    @Test
    func `The envelope: jsonrpc 2.0, a method, an id that is a string or an integer`() {
        #expect(malformedCode("42") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":1}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":7}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":1.5,\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":true,\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":{},\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        let longID = String(repeating: "i", count: MCPProtocol.maxIDLength + 1)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":\"\(longID)\",\"method\":\"x\"}") == MCPErrorCode.invalidRequest)
        #expect(malformedCode("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"x\",\"params\":[1]}") == MCPErrorCode.invalidParams)
    }

    @Test
    func `An error keeps the id it could read`() {
        guard case let .malformed(reply) = MCPWire.parse(Data("{\"jsonrpc\":\"2.0\",\"id\":\"a\",\"method\":\"x\",\"params\":3}".utf8)) else {
            Issue.record("Parsed")
            return
        }
        #expect(reply.message?["id"] == .string("a"))
    }

    @Test
    func `A message without an id is a notification; a client's response is dropped`() {
        let cancel = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\",\"params\":{\"requestId\":7}}"
        guard case let .notification(notification) = MCPWire.parse(Data(cancel.utf8)) else {
            Issue.record("Not a notification")
            return
        }
        #expect(notification.cancelledRequest == .integer(7))
        #expect(MCPWire.parse(Data("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}".utf8)) == .response)
        #expect(MCPReply.none.line == nil)
    }

    @Test
    func `A reply is one line: no raw newline survives encoding`() throws {
        let reply = MCPReply.result(.string("a\nb"), ["text": .string("line one\nline two\r\u{2028}")])
        let line = try #require(reply.line)
        #expect(!line.contains(UInt8(ascii: "\n")))
        #expect(!line.contains(UInt8(ascii: "\r")))
    }

    // MARK: Version

    @Test
    func `A request without the required _meta fields is invalid params`() async throws {
        var noMeta = try await reply(MCPFixtures.request("tools/list", meta: nil))
        #expect(errorCode(noMeta) == MCPErrorCode.invalidParams)
        #expect(noMeta.status == .badRequest)
        noMeta = try await reply(MCPFixtures.request("tools/list", meta: .object([MCPProtocol.versionMember: .string(MCPProtocol.version)])))
        #expect(errorCode(noMeta) == MCPErrorCode.invalidParams)
        #expect(backend.calls.isEmpty)
    }

    @Test
    func `An unsupported version is -32022 with the supported list and the requested version`() async throws {
        let meta: AgentJSON = .object([MCPProtocol.versionMember: .string("2025-11-25"), MCPProtocol.capabilitiesMember: .object([:])])
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_echo")], meta: meta))
        #expect(errorCode(answer) == MCPErrorCode.unsupportedProtocolVersion)
        #expect(answer.message?["error"]?["data"]?["supported"] == .array([.string("2026-07-28")]))
        #expect(answer.message?["error"]?["data"]?["requested"] == .string("2025-11-25"))
        #expect(answer.status == .badRequest)
        #expect(backend.calls.isEmpty)
    }

    @Test
    func `A legacy initialize is told which version Piru speaks`() async throws {
        let answer = try await reply(MCPFixtures.request(
            "initialize", ["protocolVersion": .string("2025-06-18"), "capabilities": .object([:])], meta: nil,
        ))
        #expect(errorCode(answer) == MCPErrorCode.unsupportedProtocolVersion)
        #expect(answer.message?["error"]?["data"]?["requested"] == .string("2025-06-18"))
    }

    // MARK: Methods

    @Test
    func `server/discover names the version, the capabilities and the server`() async throws {
        let answer = try await reply(MCPFixtures.request("server/discover"))
        let result = try #require(answer.message?["result"])
        #expect(result["resultType"] == .string("complete"))
        #expect(result["supportedVersions"] == .array([.string("2026-07-28")]))
        #expect(result["capabilities"]?["tools"] == .object([:]))
        #expect(result["capabilities"]?["resources"] == .object([:]))
        #expect(result["cacheScope"] == .string("public"))
        #expect((result["ttlMs"]?.intValue ?? -1) >= 0)
        #expect(result["_meta"]?[MCPProtocol.serverInfoMember]?["name"] == .string("piru"))
        #expect(answer.message?["id"] == .integer(1))
    }

    @Test
    func `An unknown method is -32601, and 404 over HTTP`() async throws {
        let answer = try await reply(MCPFixtures.request("prompts/list"))
        #expect(errorCode(answer) == MCPErrorCode.methodNotFound)
        #expect(answer.status == .notFound)
    }

    @Test
    func `tools/list carries each tool's schemas and hints, private and with a TTL`() async throws {
        let answer = try await reply(MCPFixtures.request(id: .string("list"), "tools/list"))
        let result = try #require(answer.message?["result"])
        let tools = try #require(result["tools"]?.arrayValue)
        #expect(tools.count == 2)
        let echo = try #require(tools.first)
        #expect(echo["name"] == .string("piru_echo"))
        #expect(echo["title"] == .string("Echo"))
        #expect(echo["inputSchema"]?["type"] == .string("object"))
        #expect(echo["outputSchema"]?["type"] == .string("object"))
        #expect(echo["annotations"]?["openWorldHint"] == .bool(false))
        #expect(result["cacheScope"] == .string("private"))
        #expect((result["ttlMs"]?.intValue ?? -1) >= 0)
        #expect(answer.message?["id"] == .string("list"))
    }

    @Test
    func `A list cursor Piru never issued is invalid params`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/list", ["cursor": .string("page-2")]))
        #expect(errorCode(answer) == MCPErrorCode.invalidParams)
    }

    @Test
    func `A wrong token is refused on a listing, and the socket closes after it`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/list"), caller: .token("piru_ag_wrong"))
        #expect(errorCode(answer) == MCPErrorCode.piruRefusal)
        #expect(answer.message?["error"]?["data"]?["code"] == .string("unauthorized"))
        #expect(answer.status == .unauthorized)
        #expect(answer.endsConnection)
    }

    @Test
    func `A tool's result: structured content, the same JSON as text, isError false`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_echo"), "arguments": .object(["text": .string("hi")])]))
        let result = try #require(answer.message?["result"])
        #expect(result["resultType"] == .string("complete"))
        #expect(result["isError"] == .bool(false))
        let structured = try #require(result["structuredContent"])
        #expect(structured["echo"]?["text"] == .string("hi"))
        let block = try #require(result["content"]?.arrayValue?.first)
        #expect(block["type"] == .string("text"))
        #expect(AgentJSON(text: block["text"]?.stringValue ?? "") == structured)
        #expect(result["ttlMs"] == nil)
        #expect(!answer.endsConnection)
    }

    @Test
    func `Missing arguments are an empty object; arguments that are not an object are invalid params`() async throws {
        _ = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_echo")]))
        #expect(backend.calls.last?.arguments == .object([:]))
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_echo"), "arguments": .array([])]))
        #expect(errorCode(answer) == MCPErrorCode.invalidParams)
        let noName = try await reply(MCPFixtures.request("tools/call", ["arguments": .object([:])]))
        #expect(errorCode(noName) == MCPErrorCode.invalidParams)
    }

    @Test
    func `A refused call is an isError result with the coded error as structured content`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_fail")]))
        let result = try #require(answer.message?["result"])
        #expect(result["isError"] == .bool(true))
        #expect(result["structuredContent"]?["error"]?["code"] == .string("scope_denied"))
        #expect(result["structuredContent"]?["error"]?["retryable"] == .bool(false))
        #expect(answer.message?["error"] == nil)
    }

    @Test
    func `An unknown tool is a JSON-RPC error, not a result`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_nothing")]))
        #expect(errorCode(answer) == MCPErrorCode.invalidParams)
        #expect(answer.message?["result"] == nil)
    }

    @Test
    func `A revoked token mid-connection gets an isError result and ends the connection`() async throws {
        let answer = try await reply(MCPFixtures.request("tools/call", ["name": .string("piru_echo")]), caller: .token("piru_ag_revoked"))
        #expect(answer.message?["result"]?["structuredContent"]?["error"]?["code"] == .string("unauthorized"))
        #expect(answer.endsConnection)
    }

    @Test
    func `resources/read: text contents with the MIME type; not found is -32602 with the uri`() async throws {
        let found = try await reply(MCPFixtures.request("resources/read", ["uri": .string("piru://agent/capabilities")]))
        let result = try #require(found.message?["result"])
        let content = try #require(result["contents"]?.arrayValue?.first)
        #expect(content["uri"] == .string("piru://agent/capabilities"))
        #expect(content["mimeType"] == .string("application/json"))
        #expect(content["text"]?.stringValue?.contains("reference") == true)
        #expect(result["cacheScope"] == .string("private"))
        #expect(result["ttlMs"] == .integer(0))

        let missing = try await reply(MCPFixtures.request("resources/read", ["uri": .string("piru://nothing")]))
        #expect(errorCode(missing) == MCPErrorCode.invalidParams)
        #expect(missing.message?["error"]?["data"]?["uri"] == .string("piru://nothing"))

        let denied = try await reply(MCPFixtures.request("resources/read", ["uri": .string("piru://brief/current")]))
        #expect(errorCode(denied) == MCPErrorCode.piruRefusal)
        #expect(denied.message?["error"]?["data"]?["code"] == .string("scope_denied"))
    }

    @Test
    func `resources/list and the empty template list carry caching hints`() async throws {
        let list = try await reply(MCPFixtures.request("resources/list"))
        #expect(list.message?["result"]?["resources"]?.arrayValue?.count == 1)
        #expect(list.message?["result"]?["cacheScope"] == .string("private"))
        let templates = try await reply(MCPFixtures.request("resources/templates/list"))
        #expect(templates.message?["result"]?["resourceTemplates"] == .array([]))
        #expect(templates.message?["result"]?["cacheScope"] == .string("public"))
    }

    @Test
    func `The mirrored name of each method`() throws {
        #expect(try request(MCPFixtures.request("tools/call", ["name": .string("a")])).mirroredName == .required("a"))
        #expect(try request(MCPFixtures.request("resources/read", ["uri": .string("piru://x")])).mirroredName == .required("piru://x"))
        #expect(try request(MCPFixtures.request("tools/call")).mirroredName == .required(nil))
        #expect(try request(MCPFixtures.request("tools/list")).mirroredName == .none)
    }

    // MARK: The real pipeline

    @Test
    func `Over the real pipeline, tools/list shows only what the grant allows`() async throws {
        let bench = try AgentTestBench()
        let token = try bench.grant([.reference]).token
        let dispatcher = MCPDispatcher(backend: bench.enforcer)
        let answer = try await dispatcher.handle(request(MCPFixtures.request("tools/list")), caller: .token(token))
        let names = try #require(answer.message?["result"]?["tools"]?.arrayValue).compactMap { $0["name"]?.stringValue }
        #expect(names.contains("piru_lookup_substance"))
        #expect(!names.contains("piru_get_recent_sessions"))
        #expect(!names.contains("piru_log_dose"))
        #expect(bench.enforcer.refusal(for: .token(token)) == nil)
        #expect(bench.enforcer.refusal(for: .token("piru_ag_not-a-grant"))?.code == .unauthorized)
        #expect(bench.enforcer.refusal(for: .remote(token, resource: "https://piru.example.org/mcp"))?.code == .unauthorized)
    }
}
