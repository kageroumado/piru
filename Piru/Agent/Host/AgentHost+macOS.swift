import AppKit
import Foundation
import Observation
import SwiftUI

/// Piru for Mac as an MCP server: the Unix socket `piru-mcp` relays to, and,
/// when the person turns them on, Streamable HTTP on 127.0.0.1 and remote
/// mode, which answers OAuth sign-ins and MCP at the public https origin of
/// the person's tunnel.
///
/// All are off until turned on in Settings ▸ AI & Agents. The choices are kept on
/// this Mac alone (``DeviceOnlyDefaults``): never synced, exported or backed
/// up, so a restored backup never opens a port. Every request goes through
/// ``AgentPolicyEnforcer``; this store owns only the listeners and what the
/// settings show about them.
@Observable
@MainActor
final class AgentHost {
    static let shared = AgentHost()

    static let enabledKey = "agentHost.enabled"
    static let httpEnabledKey = "agentHost.http.enabled"
    static let httpPortKey = "agentHost.http.port"
    static let remoteEnabledKey = "agentHost.remote.enabled"
    static let remoteOriginKey = "agentHost.remote.origin"
    static let remotePortKey = "agentHost.remote.port"
    static let defaultPort: UInt16 = 38_471
    static let defaultRemotePort: UInt16 = 38_472
    /// Ports below this need no privilege but collide with system services.
    static let lowestPort: UInt16 = 1_024

    /// What one listener is doing.
    enum Listener: Equatable {
        case off
        case starting
        case listening
        case failed(Failure)
    }

    /// Why a listener is not listening. The settings word each case.
    enum Failure: Equatable {
        /// The build names no agent group, or macOS gave no container for it.
        case noContainer
        case pathTooLong(bytes: Int)
        /// Another copy of this build answers at the socket.
        case socketInUse
        /// Something that is not a socket sits at the path.
        case socketOccupied
        /// Another app holds the HTTP port.
        case portInUse(UInt16)
        case system(String)
    }

    private(set) var isEnabled: Bool
    private(set) var isHTTPEnabled: Bool
    private(set) var httpPort: UInt16
    private(set) var isRemoteEnabled: Bool
    /// The tunnel's public origin as the person typed it; remote mode
    /// listens only while it parses (``remoteOrigin``).
    private(set) var remoteOriginText: String
    private(set) var remotePort: UInt16
    private(set) var socket = Listener.off
    private(set) var http = Listener.off
    private(set) var remote = Listener.off
    /// Remote mode's sign-ins, while it listens: the consent sheet shows
    /// what waits there.
    private(set) var oauth: AgentOAuthServer?
    /// Where the socket is, once resolved.
    private(set) var socketPath: String?
    /// Agents connected through the socket with a token that names a grant.
    private(set) var connectedClients = 0

    @ObservationIgnored private let store: any ChoiceStore
    @ObservationIgnored private let makeHandler: @MainActor () -> AgentTransportHandler
    @ObservationIgnored private var socketServer: AgentSocketServer?
    @ObservationIgnored private var httpServer: AgentHTTPServer?
    @ObservationIgnored private var remoteServer: AgentHTTPServer?
    @ObservationIgnored private let makeIssuer: @MainActor () -> any AgentRemoteGrantIssuer
    @ObservationIgnored private let raiseConsent: @MainActor () -> Void
    @ObservationIgnored private let metadataFetcher = AgentClientMetadataFetcher()
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var clientsSequence = 0
    @ObservationIgnored private var installed = false

    init(
        store: any ChoiceStore = DeviceOnlyDefaults.shared,
        makeHandler: @escaping @MainActor () -> AgentTransportHandler = {
            AgentTransportHandler(dispatcher: MCPDispatcher(backend: AgentPolicyEnforcer.shared))
        },
        makeIssuer: @escaping @MainActor () -> any AgentRemoteGrantIssuer = { AgentPolicyEnforcer.shared },
        raiseConsent: @escaping @MainActor () -> Void = { AgentConnectPresenter.raise() },
    ) {
        self.store = store
        self.makeHandler = makeHandler
        self.makeIssuer = makeIssuer
        self.raiseConsent = raiseConsent
        isEnabled = store.bool(forKey: Self.enabledKey)
        isHTTPEnabled = store.bool(forKey: Self.httpEnabledKey)
        let saved = store.integer(forKey: Self.httpPortKey)
        httpPort = Self.validPort(saved) ?? Self.defaultPort
        isRemoteEnabled = store.bool(forKey: Self.remoteEnabledKey)
        remoteOriginText = store.string(forKey: Self.remoteOriginKey) ?? ""
        remotePort = Self.validPort(store.integer(forKey: Self.remotePortKey)) ?? Self.defaultRemotePort
    }

    // MARK: Lifecycle

    /// Start what the settings ask for, and stop it when the app terminates.
    /// Called once, from the app's launch.
    func install() {
        guard !installed else { return }
        installed = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main,
        ) { _ in
            MainActor.assumeIsolated { AgentHost.shared.terminate() }
        }
        apply()
    }

    /// The app is quitting: there is no time to await a stop, so the socket
    /// file goes now and the descriptors close with the process.
    private func terminate() {
        socketServer?.removeSocketFile()
    }

    // MARK: Settings

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        store.set(enabled, forKey: Self.enabledKey)
        isEnabled = enabled
        apply()
    }

    func setHTTPEnabled(_ enabled: Bool) {
        guard enabled != isHTTPEnabled else { return }
        store.set(enabled, forKey: Self.httpEnabledKey)
        isHTTPEnabled = enabled
        apply()
    }

    /// Takes a port from 1024 to 65535; any other is ignored.
    func setHTTPPort(_ port: Int) {
        guard let port = Self.validPort(port), port != httpPort else { return }
        store.set(Int(port), forKey: Self.httpPortKey)
        httpPort = port
        apply()
    }

    /// Remote mode, which listens only while ``remoteOrigin`` is set.
    func setRemoteEnabled(_ enabled: Bool) {
        guard enabled != isRemoteEnabled else { return }
        store.set(enabled, forKey: Self.remoteEnabledKey)
        isRemoteEnabled = enabled
        apply()
    }

    /// Keep `text` as the tunnel's origin. Returns why it names none, when it
    /// doesn't; remote mode then stops until it does.
    @discardableResult
    func setRemoteOrigin(_ text: String) -> AgentRemoteOrigin.Problem? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != remoteOriginText else { return remoteOriginProblem }
        store.set(text, forKey: Self.remoteOriginKey)
        remoteOriginText = text
        apply()
        return remoteOriginProblem
    }

    func setRemotePort(_ port: Int) {
        guard let port = Self.validPort(port), port != remotePort else { return }
        store.set(Int(port), forKey: Self.remotePortKey)
        remotePort = port
        apply()
    }

    /// The origin remote mode answers at, when the text names one.
    var remoteOrigin: AgentRemoteOrigin? {
        try? AgentRemoteOrigin.parse(remoteOriginText).get()
    }

    var remoteOriginProblem: AgentRemoteOrigin.Problem? {
        guard !remoteOriginText.isEmpty else { return nil }
        if case let .failure(problem) = AgentRemoteOrigin.parse(remoteOriginText) { return problem }
        return nil
    }

    static func validPort(_ value: Int) -> UInt16? {
        guard value >= Int(lowestPort), value <= Int(UInt16.max) else { return nil }
        return UInt16(value)
    }

    // MARK: What the settings show

    /// `piru-mcp` inside this app.
    var helperPath: String {
        Bundle.main.bundleURL.appending(path: "Contents/Helpers/piru-mcp").path(percentEncoded: false)
    }

    /// The text to paste into `client`'s configuration. `token` is the grant's
    /// token when it is at hand, just after it was made; otherwise the
    /// snippet holds a placeholder for it.
    func configSnippet(for client: AgentClientConfig, token: String? = nil) -> String {
        client.snippet(helper: helperPath, port: httpPort, token: token)
    }

    // MARK: Applying

    /// Bring the listeners in line with the settings. Runs after any earlier
    /// call has finished, so starts and stops never interleave.
    private func apply() {
        updateMenuBarStatus()
        let previous = applying
        applying = Task(name: "Agent host") {
            await previous?.value
            await self.reconcile()
        }
    }

    private func reconcile() async {
        if isEnabled {
            await startSocket()
        } else {
            await stopSocket()
        }
        if isEnabled, isHTTPEnabled {
            if let server = httpServer, server.port != httpPort { await stopHTTP() }
            await startHTTP()
        } else {
            await stopHTTP()
        }
        if isEnabled, isRemoteEnabled, let origin = remoteOrigin {
            if let server = remoteServer, server.port != remotePort || oauth?.origin != origin { await stopRemote() }
            await startRemote(origin)
        } else {
            await stopRemote()
        }
    }

    private func startSocket() async {
        guard socketServer == nil else { return }
        let path: String
        switch AgentSocketAddress.resolve(group: AgentSocketAddress.group(), bundleID: AppIdentity.bundleID) {
        case let .success(url):
            path = url.path(percentEncoded: false)
        case let .failure(problem):
            socket = .failed(Self.failure(problem))
            return
        }
        socketPath = path
        socket = .starting
        let server = AgentSocketServer(path: path, handler: makeHandler()) { sequence, count in
            Task { @MainActor in AgentHost.shared.clientsChanged(sequence, count: count) }
        }
        do {
            try await server.start()
            socketServer = server
            socket = .listening
        } catch let error as AgentSocketError {
            socket = .failed(Self.failure(error))
        } catch {
            socket = .failed(.system(error.localizedDescription))
        }
    }

    private func stopSocket() async {
        if let server = socketServer {
            socketServer = nil
            await server.stop()
        }
        socket = .off
        clientsSequence += 1
        connectedClients = 0
    }

    private func startHTTP() async {
        guard httpServer == nil else { return }
        http = .starting
        let server = AgentHTTPServer(port: httpPort, handler: makeHandler())
        do {
            try await server.start()
            httpServer = server
            http = .listening
        } catch let AgentHTTPError.unavailable(port, _) {
            http = .failed(.portInUse(port))
        } catch {
            http = .failed(.system(error.localizedDescription))
        }
    }

    private func startRemote(_ origin: AgentRemoteOrigin) async {
        guard remoteServer == nil else { return }
        remote = .starting
        let fetcher = metadataFetcher
        let oauth = AgentOAuthServer(
            origin: origin, issuer: makeIssuer(),
            metadata: { clientID in await fetcher.metadata(for: clientID) },
            raiseConsent: raiseConsent,
        )
        let server = AgentHTTPServer(
            port: remotePort, site: AgentRemoteSite.site(origin: origin, server: oauth, handler: makeHandler()),
        )
        do {
            try await server.start()
            remoteServer = server
            self.oauth = oauth
            remote = .listening
        } catch let AgentHTTPError.unavailable(port, _) {
            remote = .failed(.portInUse(port))
        } catch {
            remote = .failed(.system(error.localizedDescription))
        }
    }

    private func stopRemote() async {
        oauth?.close()
        oauth = nil
        if let server = remoteServer {
            remoteServer = nil
            await server.stop()
        }
        remote = .off
    }

    private func stopHTTP() async {
        if let server = httpServer {
            httpServer = nil
            await server.stop()
        }
        http = .off
    }

    /// The server's count, kept only when it is newer than the last one seen.
    private func clientsChanged(_ sequence: Int, count: Int) {
        guard socketServer != nil, sequence > clientsSequence else { return }
        clientsSequence = sequence
        connectedClients = count
    }

    private func updateMenuBarStatus() {
        MenuBarAgentSlots.shared.status = isEnabled ? AnyView(AgentHostStatusLine()) : nil
    }

    private static func failure(_ problem: AgentSocketAddress.Problem) -> Failure {
        switch problem {
        case .noGroup, .noContainer: .noContainer
        case let .tooLong(_, bytes): .pathTooLong(bytes: bytes)
        }
    }

    private static func failure(_ error: AgentSocketError) -> Failure {
        switch error {
        case let .address(problem): failure(problem)
        case .inUse: .socketInUse
        case .occupied: .socketOccupied
        case let .unsafeDirectory(path): .system(path)
        case let .system(call, code): .system("\(call): \(String(cString: strerror(code)))")
        }
    }
}

/// The menu bar popover's last row while the host is on: whether agents can
/// reach Piru, and how many are connected.
struct AgentHostStatusLine: View {
    @State private var host = AgentHost.shared

    var body: some View {
        Label {
            Text(AgentHostWording.summary(socket: host.socket, clients: host.connectedClients))
        } icon: {
            Image(systemName: "point.3.connected.trianglepath.dotted")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// The host's states in words, for the settings and the menu bar.
enum AgentHostWording {
    static func summary(socket: AgentHost.Listener, clients: Int) -> String {
        switch socket {
        case .off: String(localized: "Agents: off")
        case .starting: String(localized: "Agents: starting…")
        case .listening where clients == 0: String(localized: "Agents: ready, none connected")
        case .listening: String(localized: "Agents: \(clients) connected")
        case .failed: String(localized: "Agents: not reachable")
        }
    }

    static func originProblem(_ problem: AgentRemoteOrigin.Problem) -> String {
        switch problem {
        case .notHTTPS: String(localized: "The address starts with https://.")
        case .malformed: String(localized: "That is not a web address.")
        case .notAnOrigin: String(localized: "Give the address alone, without a path such as /mcp.")
        case .notAPublicName: String(localized: "The address is the tunnel's public name, not this Mac's or an IP address.")
        }
    }

    static func failure(_ failure: AgentHost.Failure) -> String {
        switch failure {
        case .noContainer:
            String(localized: "This build of Piru has no shared folder for agents. Reinstall Piru from its download.")
        case let .pathTooLong(bytes):
            String(inflecting: "The socket path is ^[\(bytes) byte](inflect: true), longer than the 103 macOS allows.")
        case .socketInUse:
            String(localized: "Another copy of Piru is already answering agents. Quit it, then turn this on again.")
        case .socketOccupied:
            String(localized: "A file that is not Piru's sits where the socket goes. Piru leaves it alone; remove it to continue.")
        case let .portInUse(port):
            String(localized: "Port \(String(port)) is in use by another app. Choose another port.")
        case let .system(detail):
            String(localized: "Agents could not start: \(detail)")
        }
    }
}
