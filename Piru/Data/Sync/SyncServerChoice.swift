import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The relay that carries this device's journal to its other devices and to the people it shares
/// with: Piru's, or one the person runs.
///
/// It is kept in three places with different jobs:
/// - **The setting** (``DeviceOnlyDefaults``, ``settingKey``): what the Server screen shows and
///   what a journal founded next uses. A device backup never carries it.
/// - **The journal's server** (``SyncMembershipStore/server``): written when sync first runs on
///   a journal, and the address that journal's requests go to from then on. It outranks the
///   setting, so a setting lost or damaged while a journal exists changes nothing.
/// - **A mark that a server was chosen** (`UserDefaults`, ``ownMarkKey``), which a device backup
///   does carry. With the mark and no address the answer is ``Kept/lost``, and sync waits for the
///   address: a device restored from a backup, or one whose settings file was lost, never moves
///   to Piru's relay by itself.
nonisolated enum SyncServerChoice: Hashable, Sendable {
    case piru
    case own(RelayHost)

    init(_ host: RelayHost) {
        self = host == .piru ? .piru : .own(host)
    }

    var host: RelayHost {
        switch self {
        case .piru: .piru
        case let .own(host): host
        }
    }

    var url: URL {
        host.url
    }

    var isOwn: Bool {
        self != .piru
    }

    // MARK: A typed address

    /// Why a typed address was refused.
    enum AddressProblem: Error, Equatable {
        case empty
        /// It names a scheme other than https.
        case notHTTPS
        /// It carries a path, a query or a fragment.
        case hasPath
        /// It is an IP address.
        case ipAddress
        case malformed
    }

    /// The server a typed address names: a host and an optional port, with `https://` and one
    /// trailing slash dropped. An IP address is refused, since a certificate for one is rare and
    /// a link naming `192.168.1.1` is a probe of the reader's network. An international name is
    /// kept in its ASCII form, so a look-alike is visible as one.
    static func parse(_ text: String) -> Result<Self, AddressProblem> {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }
        if let scheme = text.range(of: "://") {
            guard text[..<scheme.lowerBound].lowercased() == "https" else { return .failure(.notHTTPS) }
            text = String(text[scheme.upperBound...])
        }
        if text.hasSuffix("/") { text.removeLast() }
        guard !text.contains(where: { "/?#".contains($0) }) else { return .failure(.hasPath) }
        guard !text.contains("@"), !text.contains("["), !text.isEmpty else { return .failure(.malformed) }
        if !text.utf8.allSatisfy({ $0 < 0x80 }) {
            // An international name: its ASCII form, when this Foundation encodes one.
            guard let components = URLComponents(string: "https://\(text)"), let host = components.encodedHost,
                  host.utf8.allSatisfy({ $0 < 0x80 })
            else { return .failure(.malformed) }
            text = components.port.map { "\(host):\($0)" } ?? host
        }
        guard let host = RelayHost(canonicalizing: text) else { return .failure(.malformed) }
        // No top-level domain starts with a digit, and every spelling of an IPv4 address
        // (`192.168.1.1`, `0x7f000001`, `192.168.1.0x1`) ends in a label that does.
        let name = host.name.split(separator: ":").first ?? ""
        if let first = name.split(separator: ".").last?.utf8.first, (0x30 ... 0x39).contains(first) {
            return .failure(.ipAddress)
        }
        return .success(Self(host))
    }

    // MARK: What this device keeps

    static let settingKey = "sync.server"
    static let ownMarkKey = "sync.server.own"

    /// What this device knows of its server.
    enum Kept: Equatable {
        case choice(SyncServerChoice)
        /// A server was chosen and its address is gone. No request is made until the person
        /// names it again or chooses Piru's.
        case lost
    }

    /// Where this install keeps its sync state.
    static var stateDirectory: URL {
        ProfileRegistry.containerURL.appending(path: "Sync")
    }

    /// The server in use: the journal's when sync has run on one, else the setting.
    static func kept(
        settings: DeviceOnlyDefaults = .shared, defaults: UserDefaults = .standard,
        members: SyncMembershipStore = SyncMembershipStore(stateDirectory: stateDirectory),
    ) -> Kept {
        if let journal = members.server { return .choice(journal) }
        return setting(settings: settings, defaults: defaults)
    }

    /// The setting alone, whatever a journal recorded.
    static func setting(settings: DeviceOnlyDefaults = .shared, defaults: UserDefaults = .standard) -> Kept {
        // Before the first unlock the settings file reads as empty: that is "not known", never Piru's.
        guard settings.isReadable else { return .lost }
        if let name = settings.string(forKey: settingKey) {
            guard let host = RelayHost(canonicalizing: name), host.name == name else { return .lost }
            return .choice(Self(host))
        }
        return defaults.bool(forKey: ownMarkKey) ? .lost : .choice(.piru)
    }

    /// The server requests go to, or `nil` while its address is lost.
    static var inUse: Self? {
        if case let .choice(choice) = kept() { choice } else { nil }
    }

    /// Saves the setting. The journal's server is recorded when sync next runs on a journal
    /// (``bind(to:settings:defaults:)``).
    static func save(_ choice: Self, settings: DeviceOnlyDefaults = .shared, defaults: UserDefaults = .standard) {
        switch choice {
        case .piru:
            settings.removeObject(forKey: settingKey)
            defaults.removeObject(forKey: ownMarkKey)
        case let .own(host):
            defaults.set(true, forKey: ownMarkKey)
            settings.set(host.name, forKey: settingKey)
        }
    }

    /// Sync is about to run on the journal `members` keeps: the server it uses, recorded as the
    /// journal's when it had none, with the setting brought in line with it. `nil` while the
    /// address is lost, and sync does not run.
    static func bind(
        to members: SyncMembershipStore, settings: DeviceOnlyDefaults = .shared, defaults: UserDefaults = .standard,
    ) -> Self? {
        guard case let .choice(choice) = kept(settings: settings, defaults: defaults, members: members) else { return nil }
        if members.server == nil {
            try? members.record(server: choice)
        } else if setting(settings: settings, defaults: defaults) != .choice(choice)
            || defaults.bool(forKey: ownMarkKey) != choice.isOwn {
            save(choice, settings: settings, defaults: defaults)
        }
        return choice
    }
}

// MARK: - The check before a server is saved

/// Asks a server whether it is a Piru relay that answers to the address typed, before anything
/// is saved or signed: one unsigned `GET /v1/health`, with redirects refused and the answer cut
/// off at 1 KiB. What the relay says here decides only whether the address is kept; the name a
/// request is signed for is always the address dialed (``RelayHost``).
nonisolated enum SyncServerCheck {
    enum Failure: Error, Equatable {
        /// Nothing answered at the address.
        case noAnswer
        /// The server's certificate was refused.
        case certificate
        /// Something answered that is not a Piru relay.
        case notPiru
        /// A Piru relay older than this app needs.
        case tooOld
        /// A Piru relay set up under another address.
        case otherAddress
    }

    private struct Health: Decodable {
        let version: Int
        let auth: [Int]?
        let hosts: [String]?
    }

    private enum Limit {
        static let bytes = 1 << 10
        static let seconds: TimeInterval = 10
        static let auth = 2
    }

    static func check(_ host: RelayHost, session: URLSession = SyncRelayTransport.sharedSession) async -> Result<Void, Failure> {
        var request = URLRequest(url: host.url.appending(path: "v1/health"))
        request.timeoutInterval = Limit.seconds
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let data: Data
        do {
            let (body, answer) = try await SyncRelayTransport.answer(to: request, in: session, limit: Limit.bytes)
            guard answer.statusCode == 200 else { return .failure(.notPiru) }
            data = body
        } catch let error as URLError {
            return .failure(Self.certificateCodes.contains(error.code) ? .certificate : .noAnswer)
        } catch {
            return .failure(.notPiru)
        }
        guard let health = try? JSONDecoder().decode(Health.self, from: data), health.version == 1 else {
            return .failure(.notPiru)
        }
        guard health.auth?.contains(Limit.auth) == true, let hosts = health.hosts else { return .failure(.tooOld) }
        return hosts.contains(host.name) ? .success(()) : .failure(.otherAddress)
    }

    private static let certificateCodes: Set<URLError.Code> = [
        .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
        .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
    ]
}
