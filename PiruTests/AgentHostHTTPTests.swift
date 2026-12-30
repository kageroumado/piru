#if os(macOS)
    import Foundation
    import Testing
    @testable import Piru

    /// The Streamable HTTP transport's rules: the request-head parser and the
    /// checks an MCP POST passes, without a listener.
    @Suite("Agent host — HTTP")
    struct AgentHostHTTPTests {
        private static let port: UInt16 = 38_471
        private static let token = "piru_ag_token"

        private func parse(_ text: String, maxBody: Int = 1 << 20) -> HTTPHeadParser.Outcome {
            HTTPHeadParser.parse(Data(text.utf8), maxBodyBytes: maxBody)
        }

        private func status(_ text: String) -> Int? {
            guard case let .refused(response) = parse(text) else { return nil }
            return response.status
        }

        private func head(
            method: String = "POST", target: String = "/mcp", _ fields: [String: String] = [:], omitting: Set<String> = [],
        ) throws -> HTTPRequestHead {
            var all = [
                "Host": "127.0.0.1:\(Self.port)", "Content-Type": "application/json", "Content-Length": "0",
                "Authorization": "Bearer \(Self.token)", "MCP-Protocol-Version": MCPProtocol.version,
            ]
            all.merge(fields) { $1 }
            let lines = all.filter { !omitting.contains($0.key) }.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\r\n" }
            guard case let .head(head) = parse("\(method) \(target) HTTP/1.1\r\n" + lines.joined() + "\r\n") else {
                throw HeadError()
            }
            return head
        }

        private struct HeadError: Error {}

        private func refusal(_ head: HTTPRequestHead) -> Int? {
            guard case let .refused(response) = MCPHTTP.checkHead(head, port: Self.port) else { return nil }
            return response.status
        }

        // MARK: Parser

        @Test
        func `A well-formed head is read, with its fields and body length`() {
            let text = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:1\r\nContent-Length: 12\r\nX-Thing:  spaced \t\r\n\r\n{\"a\":1}"
            guard case let .head(head) = parse(text) else {
                Issue.record("Refused")
                return
            }
            #expect(head.method == "POST")
            #expect(head.target == "/mcp")
            #expect(head.bodyLength == 12)
            #expect(head.value("x-thing") == "spaced")
            #expect(head.length == text.utf8.count - 7)
        }

        @Test
        func `A head that has not all arrived waits`() {
            #expect(parse("POST /mcp HTTP/1.1\r\nHost: a\r\n") == .incomplete)
            #expect(parse("POST /mcp HT") == .incomplete)
        }

        @Test
        func `Line endings are CRLF only`() {
            #expect(status("POST /mcp HTTP/1.1\nHost: a\n\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\nX: b\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\rX: b\r\n\r\n") == 400)
        }

        @Test
        func `The request line is METHOD path HTTP-1-1`() {
            #expect(status("POST /mcp HTTP/1.0\r\nHost: a\r\n\r\n") == 505)
            #expect(status("POST  /mcp HTTP/1.1\r\nHost: a\r\n\r\n") == 400)
            #expect(status("POST http://x/mcp HTTP/1.1\r\nHost: a\r\n\r\n") == 400)
            #expect(status("PO(ST /mcp HTTP/1.1\r\nHost: a\r\n\r\n") == 400)
        }

        @Test
        func `Header fields are strict`() {
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\n folded\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost : a\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nX: caf\u{E9}\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nX: a\u{1}b\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: 0\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nHost: b\r\nContent-Length: 0\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nAuthorization: x\r\nauthorization: y\r\nContent-Length: 0\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nMcp-Name: x\r\nMcp-Name: y\r\nContent-Length: 0\r\n\r\n") == 400)
        }

        @Test
        func `The head is capped in bytes and fields`() {
            let long = "POST /mcp HTTP/1.1\r\nHost: a\r\nX: " + String(repeating: "a", count: HTTPHeadParser.maxHeadBytes)
            #expect(status(long) == 431)
            let many = (0 ... HTTPHeadParser.maxFields).map { "X-\($0): a\r\n" }.joined()
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\n\(many)Content-Length: 0\r\n\r\n") == 431)
        }

        @Test
        func `The body is framed by Content-Length alone, within 1 MiB`() {
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\n\r\n") == 411)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n") == 501)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: 2000000\r\n\r\n") == 413)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: -1\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: 1,1\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: 99999999999999999999\r\n\r\n") == 400)
            #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\nExpect: something\r\n\r\n") == 417)
            guard case let .head(head) = parse("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\nExpect: 100-continue\r\n\r\n") else {
                Issue.record("100-continue refused")
                return
            }
            #expect(head.expectsContinue)
        }

        // MARK: Head checks

        @Test
        func `A head that passes yields its bearer token`() throws {
            #expect(try MCPHTTP.checkHead(head(), port: Self.port) == .accepted(token: Self.token))
            #expect(try MCPHTTP.checkHead(head(["Authorization": "bearer \(Self.token)"]), port: Self.port) == .accepted(token: Self.token))
            #expect(try MCPHTTP.checkHead(
                head(["Content-Type": "application/json; charset=UTF-8", "Accept": "application/json, text/event-stream"]),
                port: Self.port,
            ) == .accepted(token: Self.token))
        }

        @Test
        func `Only this loopback port's Host, and never an Origin`() throws {
            #expect(try refusal(head(["Host": "localhost:\(Self.port)"])) == nil)
            #expect(try refusal(head(["Host": "[::1]:\(Self.port)"])) == nil)
            #expect(try refusal(head(["Host": "evil.example:\(Self.port)"])) == 403)
            #expect(try refusal(head(["Host": "127.0.0.1"])) == 403)
            #expect(try refusal(head(["Host": "127.0.0.1:1"])) == 403)
            #expect(try refusal(head(["Origin": "http://127.0.0.1:\(Self.port)"])) == 403)
            #expect(try refusal(head(["Origin": "null"])) == 403)
        }

        @Test
        func `POST to the one path; GET and DELETE are 405`() throws {
            let get = try MCPHTTP.checkHead(head(method: "GET", omitting: ["Content-Length"]), port: Self.port)
            guard case let .refused(response) = get else {
                Issue.record("GET accepted")
                return
            }
            #expect(response.status == 405)
            #expect(response.header("Allow") == "POST")
            #expect(try refusal(head(method: "DELETE")) == 405)
            #expect(try refusal(head(target: "/")) == 404)
            #expect(try refusal(head(target: "/mcp?x=1")) == 404)
        }

        @Test
        func `A missing or malformed bearer is 401 with a challenge`() throws {
            for value in ["", "Basic abc", "Bearer", "Bearer a b", "Bearer " + String(repeating: "a", count: 600)] {
                guard case let .refused(response) = try MCPHTTP.checkHead(head(["Authorization": value]), port: Self.port) else {
                    Issue.record("Accepted \(value)")
                    continue
                }
                #expect(response.status == 401)
                #expect(response.header("WWW-Authenticate")?.hasPrefix("Bearer") == true)
            }
            #expect(try refusal(head(omitting: ["Authorization"])) == 401)
        }

        @Test
        func `The body is JSON, and the answer must be acceptable`() throws {
            #expect(try refusal(head(["Content-Type": "text/plain"])) == 415)
            #expect(try refusal(head(["Content-Type": "application/json; charset=utf-16"])) == 415)
            #expect(try refusal(head(omitting: ["Content-Type"])) == 415)
            #expect(try refusal(head(["Accept": "text/event-stream"])) == 406)
            #expect(try refusal(head(["Accept": "*/*"])) == nil)
        }

        // MARK: Headers against the body

        private func route(
            _ method: String, _ params: [String: AgentJSON] = [:], _ fields: [String: String] = [:], omitting: Set<String> = [],
        ) throws -> MCPHTTP.Routed {
            var all = ["Mcp-Method": method]
            all.merge(fields) { $1 }
            let body = MCPFixtures.line(MCPFixtures.request(method, params))
            return try MCPHTTP.route(body, head: head(all, omitting: omitting))
        }

        private func code(_ routed: MCPHTTP.Routed) -> (status: Int, code: Int?)? {
            guard case let .respond(response) = routed else { return nil }
            let code = AgentJSON(text: String(bytes: response.body, encoding: .utf8) ?? "")?["error"]?["code"]?.intValue
            return (response.status, code)
        }

        @Test
        func `Mcp-Method and the version header match the body`() throws {
            guard case .dispatch = try route("tools/list") else {
                Issue.record("Refused a matching request")
                return
            }
            #expect(try code(route("tools/list", [:], ["Mcp-Method": "tools/call"]))?.code == MCPErrorCode.headerMismatch)
            #expect(try code(route("tools/list", [:], omitting: ["Mcp-Method"]))?.code == MCPErrorCode.headerMismatch)
            #expect(try code(route("tools/list", [:], omitting: ["MCP-Protocol-Version"]))?.code == MCPErrorCode.headerMismatch)
            let older = try #require(code(route("tools/list", [:], ["MCP-Protocol-Version": "2025-06-18"])))
            #expect(older.status == 400)
            #expect(older.code == MCPErrorCode.unsupportedProtocolVersion)
        }

        @Test
        func `The version header must match _meta`() throws {
            var meta = try #require(MCPFixtures.meta.objectValue)
            meta[MCPProtocol.versionMember] = .string("2099-01-01")
            let body = MCPFixtures.line(MCPFixtures.request("tools/list", meta: .object(meta)))
            let routed = try MCPHTTP.route(body, head: head(["Mcp-Method": "tools/list"]))
            #expect(code(routed)?.code == MCPErrorCode.headerMismatch)
        }

        @Test
        func `Mcp-Name mirrors the tool, resource or prompt, base64 sentinel decoded`() throws {
            let call: [String: AgentJSON] = ["name": .string("piru_echo")]
            guard case .dispatch = try route("tools/call", call, ["Mcp-Name": "piru_echo"]) else {
                Issue.record("Refused a matching name")
                return
            }
            guard case .dispatch = try route("tools/call", call, ["Mcp-Name": "=?base64?cGlydV9lY2hv?="]) else {
                Issue.record("Refused a matching base64 name")
                return
            }
            #expect(try code(route("tools/call", call, ["Mcp-Name": "piru_fail"]))?.code == MCPErrorCode.headerMismatch)
            #expect(try code(route("tools/call", call))?.code == MCPErrorCode.headerMismatch)
            #expect(try code(route("tools/call", call, ["Mcp-Name": "=?base64?!!?="]))?.code == MCPErrorCode.headerMismatch)
            let read: [String: AgentJSON] = ["uri": .string("piru://capabilities")]
            guard case .dispatch = try route("resources/read", read, ["Mcp-Name": "piru://capabilities"]) else {
                Issue.record("Refused a matching uri")
                return
            }
            #expect(MCPHTTP.decoded("=?base64?4oiA?=") == "\u{2200}")
            #expect(MCPHTTP.decoded("plain") == "plain")
        }

        @Test
        func `A notification is 202 with no body; a bad body is 400`() throws {
            let cancelled = AgentJSON.object([
                "jsonrpc": .string("2.0"), "method": .string("notifications/cancelled"), "params": .object(["requestId": .integer(1)]),
            ])
            let routed = try MCPHTTP.route(MCPFixtures.line(cancelled), head: head(["Mcp-Method": "notifications/cancelled"]))
            #expect(routed == .respond(HTTPResponse(status: 202)))
            guard case let .respond(bad) = try MCPHTTP.route(Data("[{}]".utf8), head: head(["Mcp-Method": "x"])) else {
                Issue.record("Dispatched a batch")
                return
            }
            #expect(bad.status == 400)
        }

        // MARK: Responses

        @Test
        func `Responses are framed by length and never cached`() {
            let text = String(bytes: HTTPResponse.json(.result(.integer(1), [:])).serialized, encoding: .utf8) ?? ""
            #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
            #expect(text.contains("Content-Type: application/json\r\n"))
            #expect(text.contains("Cache-Control: no-store\r\n"))
            #expect(text.contains("X-Content-Type-Options: nosniff\r\n"))
            #expect(text.contains("Content-Length: "))
            let accepted = String(bytes: HTTPResponse(status: 202).serialized, encoding: .utf8) ?? ""
            #expect(accepted.contains("Content-Length: 0\r\n"))
            #expect(!accepted.contains("\r\nContent-Type:"))
            #expect(String(bytes: HTTPResponse.failure(400, "x").serialized, encoding: .utf8)?.contains("Connection: close") == true)
        }
    }
#endif
