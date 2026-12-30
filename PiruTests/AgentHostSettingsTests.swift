#if os(macOS)
    import Foundation
    import Testing
    @testable import Piru

    /// Settings ▸ AI & Agents on a Mac: the host's switches, kept on this Mac, and
    /// the configuration text each client is handed.
    @Suite("Agent host — settings and client configuration")
    struct AgentHostSettingsTests {
        /// A path with a space and a quote, as a renamed app folder can have.
        private static let helper = "/Applications/Piru's Apps/Piru.app/Contents/Helpers/piru-mcp"
        private static let token = "piru_ag_abc123"

        private func scratchStore() -> (DeviceOnlyDefaults, URL) {
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("agenthost-\(UUID().uuidString)")
            return (DeviceOnlyDefaults(file: DeviceOnlyDefaults.file(in: folder)), folder)
        }

        @Test
        func `The host and HTTP are off until turned on, and HTTP keeps its port`() {
            let (store, folder) = scratchStore()
            defer { try? FileManager.default.removeItem(at: folder) }
            let host = AgentHost(store: store)
            #expect(!host.isEnabled)
            #expect(!host.isHTTPEnabled)
            #expect(host.httpPort == AgentHost.defaultPort)
            #expect(host.socket == .off)
            #expect(host.http == .off)

            host.setHTTPEnabled(true)
            host.setHTTPPort(40_000)
            host.setHTTPPort(80)
            host.setHTTPPort(70_000)
            let reread = AgentHost(store: store)
            #expect(reread.isHTTPEnabled)
            #expect(reread.httpPort == 40_000)
            #expect(!reread.isEnabled)
        }

        @Test
        func `Remote mode is off, and answers only once its origin is an https name`() {
            let (store, folder) = scratchStore()
            defer { try? FileManager.default.removeItem(at: folder) }
            let host = AgentHost(store: store)
            #expect(!host.isRemoteEnabled)
            #expect(host.remoteOrigin == nil)
            #expect(host.remotePort == AgentHost.defaultRemotePort)
            #expect(host.remote == .off)

            host.setRemoteEnabled(true)
            #expect(host.setRemoteOrigin("http://piru.example.org") == .notHTTPS)
            #expect(host.remoteOrigin == nil)
            #expect(host.remote == .off)
            #expect(host.setRemoteOrigin("https://piru.example.org/mcp") == .notAnOrigin)
            #expect(host.setRemoteOrigin(" https://Piru.Example.org ") == nil)
            host.setRemotePort(40_001)

            let reread = AgentHost(store: store)
            #expect(reread.isRemoteEnabled)
            #expect(reread.remoteOrigin?.value == "https://piru.example.org")
            #expect(reread.remotePort == 40_001)
            #expect(reread.remote == .off)
        }

        @Test
        func `Ports are 1024 to 65535`() {
            #expect(AgentHost.validPort(1_023) == nil)
            #expect(AgentHost.validPort(1_024) == 1_024)
            #expect(AgentHost.validPort(65_535) == 65_535)
            #expect(AgentHost.validPort(65_536) == nil)
            #expect(AgentHost.validPort(-1) == nil)
        }

        private func object(_ text: String) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        @Test
        func `Claude Desktop and other stdio clients get the helper, stdio and the token`() throws {
            let desktop = try object(AgentClientConfig.claudeDesktop.snippet(helper: Self.helper, port: 1, token: Self.token))
            let servers = try #require(desktop["mcpServers"] as? [String: Any])
            let piru = try #require(servers["piru"] as? [String: Any])
            #expect(piru["command"] as? String == Self.helper)
            #expect(piru["args"] as? [String] == ["stdio"])
            #expect((piru["env"] as? [String: String])?[AgentClientConfig.tokenVariable] == Self.token)

            let generic = try object(AgentClientConfig.stdio.snippet(helper: Self.helper, port: 1, token: nil))
            let entry = try #require(generic["piru"] as? [String: Any])
            #expect((entry["env"] as? [String: String])?[AgentClientConfig.tokenVariable] == AgentClientConfig.tokenPlaceholder)
            #expect(!AgentClientConfig.claudeDesktop.snippet(helper: "/a/b", port: 1, token: nil).contains("\\/"))
        }

        @Test
        func `HTTP clients get the loopback URL and a bearer header`() throws {
            let text = AgentClientConfig.http.snippet(helper: Self.helper, port: 40_001, token: Self.token)
            let servers = try #require(object(text)["mcpServers"] as? [String: Any])
            let piru = try #require(servers["piru"] as? [String: Any])
            #expect(piru["type"] as? String == "http")
            #expect(piru["url"] as? String == "http://127.0.0.1:40001/mcp")
            #expect((piru["headers"] as? [String: String])?["Authorization"] == "Bearer \(Self.token)")
            let command = AgentClientConfig.claudeCodeHTTP.snippet(helper: Self.helper, port: 40_001, token: Self.token)
            #expect(command == "claude mcp add piru --scope user --transport http http://127.0.0.1:40001/mcp --header 'Authorization: Bearer piru_ag_abc123'")
        }

        @Test
        func `The Claude Code command quotes the path for the shell`() {
            let command = AgentClientConfig.claudeCode.snippet(helper: Self.helper, port: 1, token: Self.token)
            #expect(command == "claude mcp add piru --scope user --env PIRU_MCP_TOKEN=piru_ag_abc123 -- '/Applications/Piru'\\''s Apps/Piru.app/Contents/Helpers/piru-mcp' stdio")
            #expect(AgentClientConfig.shell("plain/path-1.0") == "plain/path-1.0")
            #expect(AgentClientConfig.shell("") == "''")
            #expect(AgentClientConfig.shell("$(rm -rf ~)") == "'$(rm -rf ~)'")
        }

        @Test
        func `The Codex table escapes TOML strings`() {
            let toml = AgentClientConfig.codex.snippet(helper: "/a \"b\"\\c", port: 1, token: Self.token)
            #expect(toml == """
            [mcp_servers.piru]
            command = "/a \\"b\\"\\\\c"
            args = ["stdio"]
            env = { PIRU_MCP_TOKEN = "piru_ag_abc123" }
            """)
            #expect(AgentClientConfig.toml("a\nb\u{1}") == "\"a\\nb\\u0001\"")
        }

        @Test
        func `Every client has a snippet, and the placeholder stands where no token is`() {
            for client in AgentClientConfig.allCases {
                let text = client.snippet(helper: Self.helper, port: AgentHost.defaultPort, token: nil)
                #expect(!text.isEmpty)
                #expect(text.contains(AgentClientConfig.tokenPlaceholder))
            }
        }
    }
#endif
