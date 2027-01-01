import Foundation

/// A share server: where public links are created, and the name a ``PublishedShare`` keeps for
/// the one that holds it.
nonisolated struct PublicShareServer: Hashable, Sendable {
    /// The server as ``PublishedShare/host`` stores it: `host[:port]` in a relay name's one
    /// spelling (``RelayHost``), reached over https. A debug build also reads
    /// `http://127.0.0.1:<port>` and `http://localhost:<port>`, for a share server run on the
    /// development machine.
    let name: String
    /// The origin every request and every link starts with.
    let base: URL

    /// Piru's share server.
    static let piru = PublicShareServer(name: "piruapp.com", base: URL(string: "https://piruapp.com")!)

    private init(name: String, base: URL) {
        self.name = name
        self.base = base
    }

    init(host: RelayHost) {
        self.init(name: host.name, base: host.url)
    }

    /// The server a stored name stands for, `nil` for anything but a name this build writes.
    init?(stored name: String) {
        if let host = RelayHost(canonicalizing: name), host.name == name {
            self.init(host: host)
            return
        }
        #if DEBUG
            guard let local = Self.loopback(name) else { return nil }
            self = local
        #else
            return nil
        #endif
    }

    #if DEBUG
        private enum Loopback {
            static let origins = ["http://127.0.0.1:", "http://localhost:"]
            static let maxPort = 65535
        }

        /// The development server `text` names: plain http to this machine and a port, nothing
        /// after it.
        static func loopback(_ text: String) -> PublicShareServer? {
            guard let origin = Loopback.origins.first(where: text.hasPrefix) else { return nil }
            let digits = text.dropFirst(origin.count)
            guard !digits.isEmpty, digits.first != "0",
                  digits.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }),
                  let port = Int(digits), port <= Loopback.maxPort, let base = URL(string: text)
            else { return nil }
            return PublicShareServer(name: text, base: base)
        }
    #endif
}

/// Which share server this device publishes to. It follows the relay the device syncs with
/// (``SyncServerChoice``): Piru's relay goes with Piru's share server, and a relay of the
/// user's own goes with a share server only once the user has named one.
///
/// A device that does not know its relay's address, or that uses its own relay and has named no
/// share server, has no share server at all. Nothing here falls back to Piru's.
nonisolated enum PublicShareHost {
    /// The device-only setting that holds the share server named for a relay of the user's own.
    static let settingKey = "publicShare.server"

    /// What this device knows of its share server.
    nonisolated enum Resolution: Equatable, Sendable {
        case server(PublicShareServer)
        /// The device syncs through a relay of the user's own and no share server is named. A
        /// session can still go out as an offline link.
        case unnamed
        /// The relay's address is not known on this device. No request is made.
        case unknown

        var server: PublicShareServer? {
            if case let .server(server) = self { server } else { nil }
        }

        /// Whether this resolution targets Piru's default hosted share server rather than a
        /// user's own self-hosted server.
        var isHostedByPiru: Bool {
            server == .piru
        }

        /// Whether creating a new link on this server requires Piru Pro.
        func requiresPro(isClubOpen: Bool) -> Bool {
            isHostedByPiru && !isClubOpen
        }
    }

    /// The share server in use.
    static func resolve(
        choice: SyncServerChoice? = SyncServerChoice.inUse, settings: DeviceOnlyDefaults = .shared,
        arguments: [String] = ProcessInfo.processInfo.arguments,
    ) -> Resolution {
        guard let choice else { return .unknown }
        #if DEBUG
            if let server = launchServer(in: arguments) { return .server(server) }
        #endif
        switch choice {
        case .piru:
            return .server(.piru)
        case .own:
            guard settings.isReadable else { return .unknown }
            guard let server = named(settings: settings) else { return .unnamed }
            return .server(server)
        }
    }

    /// Whether any request may leave this device: its relay's address is known. A link that
    /// already exists is updated and revoked on the server that holds it, whichever server new
    /// links go to.
    static func allowsRequests(choice: SyncServerChoice? = SyncServerChoice.inUse) -> Bool {
        choice != nil
    }

    /// The viewer an offline link opens, `nil` while the relay's address is not known. An
    /// offline link holds the whole session in its fragment, which a browser keeps to itself,
    /// and the app sends nothing to make one; with a relay of the user's own and no share
    /// server named, the page that reads it is Piru's.
    static func offlineViewer(for resolution: Resolution) -> URL? {
        switch resolution {
        case let .server(server): server.base
        case .unnamed: PublicShareServer.piru.base
        case .unknown: nil
        }
    }

    // MARK: The named server

    /// The share server the user named, `nil` when there is none or the setting does not read
    /// as one.
    static func named(settings: DeviceOnlyDefaults = .shared) -> PublicShareServer? {
        guard let name = settings.string(forKey: settingKey), let host = RelayHost(canonicalizing: name),
              host.name == name
        else { return nil }
        return PublicShareServer(host: host)
    }

    /// Names the share server that goes with a relay of the user's own, or forgets it.
    static func save(_ server: PublicShareServer?, settings: DeviceOnlyDefaults = .shared) {
        if let server {
            settings.set(server.name, forKey: settingKey)
        } else {
            settings.removeObject(forKey: settingKey)
        }
    }

    /// The share server a typed address names, by the rules a relay's address is read with
    /// (``SyncServerChoice/parse(_:)``): https only, a host and an optional port.
    static func parse(_ text: String) -> Result<PublicShareServer, SyncServerChoice.AddressProblem> {
        SyncServerChoice.parse(text).map { PublicShareServer(host: $0.host) }
    }

    #if DEBUG
        /// The launch argument that points a debug build at a share server under test:
        /// `-piruShareServer <url>`.
        static let launchArgument = "-piruShareServer"

        /// The server the launch argument names: an https host, or plain http to this machine
        /// alone.
        static func launchServer(in arguments: [String]) -> PublicShareServer? {
            guard let flag = arguments.firstIndex(of: launchArgument), arguments.indices.contains(flag + 1) else {
                return nil
            }
            var text = arguments[flag + 1]
            if text.hasSuffix("/") { text.removeLast() }
            if let local = PublicShareServer.loopback(text) { return local }
            guard text.hasPrefix("https://") else { return nil }
            return try? parse(text).get()
        }
    #endif
}
