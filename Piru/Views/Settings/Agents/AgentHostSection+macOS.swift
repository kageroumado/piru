import SwiftUI

/// Settings ▸ AI & Agents on a Mac: whether agent apps on this Mac can reach Piru,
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
            Text("Each agent connects with the token Piru shows when you add it under Agents, and reads only what you allow it.")
                .wrappingFooter()
        }

        if host.isEnabled {
            AgentHostHTTPSection(host: host)
            AgentHostRemoteSection(host: host)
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

/// Remote mode: agents elsewhere sign in through the person's own https
/// tunnel, and Piru answers that origin only.
private struct AgentHostRemoteSection: View {
    let host: AgentHost
    @State private var origin = ""
    @State private var port: Int?
    @State private var copied = false
    @State private var connecting = false

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { host.isRemoteEnabled }, set: { host.setRemoteEnabled($0) })) {
                Text("Let Agents Elsewhere Sign In")
                Text("Agents reach Piru through an https tunnel you run, such as Cloudflare Tunnel or Tailscale Funnel. Each sign-in waits for your yes in Piru.")
            }
            if host.isRemoteEnabled {
                TextField("Tunnel Address", text: $origin, prompt: Text(verbatim: "https://piru.example.com"))
                    .onSubmit { host.setRemoteOrigin(origin) }
                    .onChange(of: host.remoteOriginText, initial: true) { _, value in origin = value }
                if let problem = host.remoteOriginProblem {
                    Text(AgentHostWording.originProblem(problem))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                TextField("Local Port", value: $port, format: .number.grouping(.never))
                    .onSubmit { if let port { host.setRemotePort(port) } }
                    .onChange(of: host.remotePort, initial: true) { _, value in port = Int(value) }
                if let port, AgentHost.validPort(port) == nil {
                    Text("Choose a port from 1024 to 65535.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                AgentHostListenerRow(listener: host.remote, summary: summary)
                if let oauth = host.oauth, host.remote == .listening {
                    LabeledContent {
                        Button("Connect an Agent…") {
                            oauth.arm()
                            connecting = true
                        }
                    } label: {
                        Text("Sign In an Agent")
                        if let until = oauth.armedUntil, until > .now {
                            Text("Ready for one sign-in until \(until, style: .time)")
                        } else {
                            Text("Piru accepts a sign-in only in the five minutes after you choose Connect an Agent.")
                        }
                    }
                    .sheet(isPresented: $connecting) {
                        AgentConnectSheet()
                    }
                }
                if let address = host.remoteOrigin?.resource, host.remote == .listening {
                    LabeledContent {
                        Button {
                            PlatformPasteboard.copy(address)
                            copied = true
                        } label: {
                            copied ? Text("Copied") : Text("Copy")
                        }
                    } label: {
                        Text("Server Address")
                        Text(verbatim: address)
                    }
                }
            }
        } footer: {
            if host.isRemoteEnabled {
                Text("Point the tunnel at http://127.0.0.1:\(String(host.remotePort)). Piru answers only requests made to the tunnel's address.")
                    .wrappingFooter()
            }
        }
    }

    private var summary: String {
        switch host.remote {
        case .listening: String(localized: "Answering at \(host.remoteOrigin?.value ?? "")")
        case .starting: String(localized: "Starting…")
        case .off where host.remoteOrigin == nil: String(localized: "Waiting for the tunnel's address")
        case .off, .failed: String(localized: "Not listening")
        }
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
                .wrappingFooter()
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
