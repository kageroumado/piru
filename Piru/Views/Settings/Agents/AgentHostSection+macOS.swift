import SwiftUI

/// Settings ▸ Agents on a Mac: whether agent apps on this Mac can reach Piru,
/// over the `piru-mcp` helper and, if asked, over HTTP, and the text each
/// client needs to connect. What an agent may read is the grant's business,
/// set above this section.
struct AgentHostSection: View {
    @State private var host = AgentHost.shared

    init() {}

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { host.isEnabled }, set: { host.setEnabled($0) })) {
                Text("Let Agents on This Mac Connect")
                Text("Claude, Codex and other MCP clients reach Piru through piru-mcp, which comes inside the app.")
            }
            AgentHostListenerRow(listener: host.socket, summary: AgentHostWording.summary(socket: host.socket, clients: host.connectedClients))
            if host.isEnabled {
                LabeledContent("Helper") {
                    Text(verbatim: host.helperPath)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
        } header: {
            Text("MCP Server")
        } footer: {
            Text("Each agent connects with a token from one of the grants above, and reads only what that grant allows.")
        }

        if host.isEnabled {
            AgentHostHTTPSection(host: host)
            AgentHostClientsSection(host: host)
        }
    }
}

/// The opt-in HTTP listener: its switch, its port and its state.
private struct AgentHostHTTPSection: View {
    let host: AgentHost
    @State private var port: Int?

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { host.isHTTPEnabled }, set: { host.setHTTPEnabled($0) })) {
                Text("Also Answer over HTTP")
                Text("For clients that cannot start piru-mcp. Only apps on this Mac can reach it.")
            }
            if host.isHTTPEnabled {
                TextField("Port", value: $port, format: .number.grouping(.never))
                    .onSubmit(commit)
                    .onChange(of: host.httpPort, initial: true) { _, value in port = Int(value) }
                if let port, AgentHost.validPort(port) == nil {
                    Text("Choose a port from 1024 to 65535.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                AgentHostListenerRow(listener: host.http, summary: httpSummary)
            }
        }
    }

    private var httpSummary: String {
        switch host.http {
        case .listening: String(localized: "Listening at http://127.0.0.1:\(String(host.httpPort))/mcp")
        case .starting: String(localized: "Starting…")
        case .off, .failed: String(localized: "Not listening")
        }
    }

    private func commit() {
        guard let port else { return }
        host.setHTTPPort(port)
    }
}

/// One listener's state, with the reason when it failed.
private struct AgentHostListenerRow: View {
    let listener: AgentHost.Listener
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(summary)
            if case let .failed(failure) = listener {
                Text(AgentHostWording.failure(failure))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A Copy button per client: the configuration that connects it, with a
/// placeholder where the person pastes their grant's token.
private struct AgentHostClientsSection: View {
    let host: AgentHost
    @State private var copied: AgentClientConfig?

    var body: some View {
        Section {
            ForEach(clients) { client in
                LabeledContent {
                    Button {
                        PlatformPasteboard.copy(host.configSnippet(for: client))
                        copied = client
                    } label: {
                        copied == client ? Text("Copied") : Text("Copy")
                    }
                } label: {
                    Text(title(client))
                    Text(destination(client))
                }
            }
        } header: {
            Text("Connect a Client")
        } footer: {
            Text("Replace PASTE_YOUR_PIRU_TOKEN with the token Piru showed when you made the grant.")
        }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = nil
        }
    }

    private var clients: [AgentClientConfig] {
        AgentClientConfig.allCases.filter { !$0.usesHTTP || host.isHTTPEnabled }
    }

    private func title(_ client: AgentClientConfig) -> String {
        switch client {
        case .claudeDesktop: String(localized: "Claude Desktop")
        case .claudeCode: String(localized: "Claude Code")
        case .codex: String(localized: "Codex")
        case .stdio: String(localized: "Other Clients")
        case .http: String(localized: "Other Clients over HTTP")
        case .claudeCodeHTTP: String(localized: "Claude Code over HTTP")
        }
    }

    private func destination(_ client: AgentClientConfig) -> String {
        switch client {
        case .claudeDesktop: String(localized: "Into claude_desktop_config.json")
        case .claudeCode, .claudeCodeHTTP: String(localized: "A command to run once in Terminal")
        case .codex: String(localized: "Into ~/.codex/config.toml")
        case .stdio, .http: String(localized: "JSON for the client's MCP settings")
        }
    }
}
