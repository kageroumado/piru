import Foundation

/// The configuration an agent client needs to reach Piru for Mac, as text a
/// person pastes. Compiled into the app (Settings ▸ AI & Agents) and into
/// `piru-mcp` (`piru-mcp config <client>`), so both print the same thing.
nonisolated enum AgentClientConfig: String, CaseIterable, Identifiable, Sendable {
    /// `claude_desktop_config.json`.
    case claudeDesktop = "claude-desktop"
    /// A `claude mcp add` command, run once in a terminal.
    case claudeCode = "claude-code"
    /// `~/.codex/config.toml`.
    case codex
    /// The stdio server as most clients' JSON takes it.
    case stdio
    /// The Streamable HTTP endpoint, for clients that speak no stdio. Works
    /// only while Settings ▸ AI & Agents ▸ HTTP is on.
    case http
    /// The HTTP endpoint as a `claude mcp add` command.
    case claudeCodeHTTP = "claude-code-http"

    var id: String {
        rawValue
    }

    /// Where the token goes when there is none to show: the person pastes
    /// theirs over it. Safe unquoted in JSON, TOML and a shell.
    static let tokenPlaceholder = "PASTE_YOUR_PIRU_TOKEN"

    /// The environment variable `piru-mcp stdio` reads its token from.
    static let tokenVariable = "PIRU_MCP_TOKEN"

    /// The name the server is registered under in every client.
    static let serverName = "piru"

    var usesHTTP: Bool {
        self == .http || self == .claudeCodeHTTP
    }

    /// The snippet for this client. `helper` is the path of `piru-mcp`
    /// inside the installed app, `port` the HTTP port, and `token` the grant's
    /// token when it is at hand (only just after it was made).
    func snippet(helper: String, port: UInt16, token: String?) -> String {
        let token = token ?? Self.tokenPlaceholder
        let url = "http://127.0.0.1:\(port)\(MCPHTTPPath.value)"
        let stdioServer: [String: Any] = [
            "command": helper, "args": ["stdio"], "env": [Self.tokenVariable: token],
        ]
        switch self {
        case .claudeDesktop:
            return Self.json(["mcpServers": [Self.serverName: stdioServer]])
        case .stdio:
            return Self.json([Self.serverName: stdioServer])
        case .http:
            return Self.json([
                "mcpServers": [Self.serverName: ["type": "http", "url": url, "headers": ["Authorization": "Bearer \(token)"]]],
            ])
        case .claudeCode:
            return "claude mcp add \(Self.serverName) --scope user --env \(Self.tokenVariable)=\(Self.shell(token)) -- \(Self.shell(helper)) stdio"
        case .claudeCodeHTTP:
            return "claude mcp add \(Self.serverName) --scope user --transport http \(Self.shell(url)) --header \(Self.shell("Authorization: Bearer \(token)"))"
        case .codex:
            return """
            [mcp_servers.\(Self.serverName)]
            command = \(Self.toml(helper))
            args = ["stdio"]
            env = { \(Self.tokenVariable) = \(Self.toml(token)) }
            """
        }
    }

    // MARK: Quoting

    /// Pretty JSON with sorted keys and unescaped slashes, so a path reads as typed.
    static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes],
        ) else { return "" }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// `value` as one shell word: bare when it holds only safe characters,
    /// else in single quotes with each `'` written `'\''`.
    static func shell(_ value: String) -> String {
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=@%+,")
        if !value.isEmpty, value.allSatisfy(safe.contains) { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `value` as a TOML basic string.
    static func toml(_ value: String) -> String {
        var quoted = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                quoted += String(format: "\\u%04X", scalar.value)
            default: quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }
}

/// The HTTP endpoint's path, here so the helper names it without the HTTP layer.
nonisolated enum MCPHTTPPath {
    static let value = "/mcp"
}
