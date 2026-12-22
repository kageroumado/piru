import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("Sync: the server a device uses")
struct SyncServerChoiceTests {
    // MARK: Fixtures

    /// A scratch container with its own device-only settings, defaults and sync state.
    private final class Scratch {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("server-\(UUID().uuidString)")
        let defaults: UserDefaults
        let settings: DeviceOnlyDefaults
        let members: SyncMembershipStore
        private let suite = "piru.tests.server.\(UUID().uuidString)"

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            settings = DeviceOnlyDefaults.pair(defaults, in: folder)
            members = SyncMembershipStore(stateDirectory: folder.appending(path: "Sync"))
        }

        isolated deinit {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        var kept: SyncServerChoice.Kept {
            SyncServerChoice.kept(settings: settings, defaults: defaults, members: members)
        }

        func save(_ choice: SyncServerChoice) {
            SyncServerChoice.save(choice, settings: settings, defaults: defaults)
        }

        func bind() -> SyncServerChoice? {
            SyncServerChoice.bind(to: members, settings: settings, defaults: defaults)
        }
    }

    private static func own(_ name: String) throws -> SyncServerChoice {
        try .own(#require(RelayHost(canonicalizing: name)))
    }

    private static func parsed(_ text: String) -> SyncServerChoice? {
        try? SyncServerChoice.parse(text).get()
    }

    private static func problem(_ text: String) -> SyncServerChoice.AddressProblem? {
        if case let .failure(problem) = SyncServerChoice.parse(text) { problem } else { nil }
    }

    // MARK: A typed address

    @Test
    func `A typed address is a host and an optional port`() throws {
        #expect(try Self.parsed("relay.example.org") == Self.own("relay.example.org"))
        #expect(try Self.parsed("  Relay.Example.ORG  ") == Self.own("relay.example.org"))
        #expect(try Self.parsed("https://relay.example.org/") == Self.own("relay.example.org"))
        #expect(try Self.parsed("HTTPS://relay.example.org:443") == Self.own("relay.example.org"))
        #expect(try Self.parsed("relay.example.org:8443") == Self.own("relay.example.org:8443"))
        #expect(try Self.parsed("relay.lan") == Self.own("relay.lan"))
        // Piru's own address typed by hand is Piru's server.
        #expect(Self.parsed("relay.kagerou.glass") == .piru)
        #expect(Self.parsed("https://relay.kagerou.glass:443/") == .piru)
        #expect(SyncServerChoice.piru.url == SyncRelayTransport.defaultBaseURL)
    }

    @Test
    func `Anything but a host is refused with its reason`() {
        #expect(Self.problem("") == .empty)
        #expect(Self.problem("   ") == .empty)
        #expect(Self.problem("http://relay.example.org") == .notHTTPS)
        #expect(Self.problem("ftp://relay.example.org") == .notHTTPS)
        #expect(Self.problem("relay.example.org/v1") == .hasPath)
        #expect(Self.problem("https://relay.example.org/?a=1") == .hasPath)
        #expect(Self.problem("relay.example.org#k") == .hasPath)
        #expect(Self.problem("user@relay.example.org") == .malformed)
        #expect(Self.problem("relay example.org") == .malformed)
        #expect(Self.problem("relay_.example.org") == .malformed)
        #expect(Self.problem("relay.example.org:0") == .malformed)
        #expect(Self.problem("192.168.1.1") == .ipAddress)
        #expect(Self.problem("10.0.0.2:8787") == .ipAddress)
        #expect(Self.problem("0x7f000001") == .ipAddress)
        #expect(Self.problem("192.168.1.0x1") == .ipAddress)
        #expect(Self.problem("2130706433") == .ipAddress)
        #expect(Self.problem("[::1]") == .malformed)
    }

    // MARK: What a device keeps

    @Test
    func `A device that never chose uses Piru's server`() throws {
        let scratch = try Scratch()
        #expect(scratch.kept == .choice(.piru))
        #expect(scratch.bind() == .piru)
        #expect(scratch.members.server == .piru)
    }

    @Test
    func `The setting is what a journal founded next uses`() throws {
        let scratch = try Scratch()
        let own = try Self.own("relay.example.org:8443")
        scratch.save(own)
        #expect(scratch.kept == .choice(own))
        #expect(scratch.members.server == nil)
        #expect(scratch.bind() == own)
        #expect(scratch.members.server == own)
        scratch.save(.piru)
        #expect(SyncServerChoice.setting(settings: scratch.settings, defaults: scratch.defaults) == .choice(.piru))
    }

    @Test
    func `A journal keeps its server when the setting is lost, and the setting is restored from it`() throws {
        let scratch = try Scratch()
        let own = try Self.own("relay.example.org")
        scratch.save(own)
        #expect(scratch.bind() == own)
        // The settings file is gone; the journal's record stands.
        scratch.settings.removeObject(forKey: SyncServerChoice.settingKey)
        scratch.defaults.removeObject(forKey: SyncServerChoice.ownMarkKey)
        #expect(scratch.kept == .choice(own))
        #expect(scratch.bind() == own)
        #expect(SyncServerChoice.setting(settings: scratch.settings, defaults: scratch.defaults) == .choice(own))
        #expect(scratch.defaults.bool(forKey: SyncServerChoice.ownMarkKey))
    }

    @Test
    func `With the address lost and no journal, nothing falls back to Piru's server`() throws {
        let scratch = try Scratch()
        try scratch.save(Self.own("relay.example.org"))
        scratch.settings.removeObject(forKey: SyncServerChoice.settingKey)
        #expect(scratch.kept == .lost)
        #expect(scratch.bind() == nil)
        #expect(scratch.members.server == nil)
        // A setting that no longer reads as an address is lost too.
        scratch.settings.set("Relay.Example.org/", forKey: SyncServerChoice.settingKey)
        #expect(scratch.kept == .lost)
        // Choosing Piru's is the person's way out.
        scratch.save(.piru)
        #expect(scratch.kept == .choice(.piru))
    }

    @Test
    func `A journal's record outranks a setting that names another server`() throws {
        let scratch = try Scratch()
        #expect(scratch.bind() == .piru)
        try scratch.save(Self.own("relay.example.org"))
        #expect(scratch.kept == .choice(.piru))
        #expect(scratch.bind() == .piru)
        #expect(SyncServerChoice.setting(settings: scratch.settings, defaults: scratch.defaults) == .choice(.piru))
    }

    // MARK: Keys and marks per server

    @Test
    func `Hello and pairing mailboxes differ on every server and stay as they were on Piru's`() throws {
        let me = ShareIdentity(personID: UUID(), privateKey: Curve25519.KeyAgreement.PrivateKey())
        let them = Curve25519.KeyAgreement.PrivateKey().publicKey
        let first = try Self.own("relay.example.org")
        let second = try Self.own("relay.example.net")
        let hello = try [SyncServerChoice.piru, first, second].map {
            try SyncPersonLink.helloKey(of: me, on: $0).publicKey.rawRepresentation
        }
        #expect(Set(hello).count == 3)
        let pair = try [SyncServerChoice.piru, first, second].map {
            try SyncPersonLink.mailboxKey(to: me.personID, identity: me, peerKey: them, on: $0).publicKey.rawRepresentation
        }
        #expect(Set(pair).count == 3)
        // Piru's derivation is the one every shipped build uses.
        var info = SyncPersonLink.helloMailboxInfo
        withUnsafeBytes(of: me.personID.uuid) { info.append(contentsOf: $0) }
        let seed = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: me.privateKey.rawRepresentation), info: info, outputByteCount: 32,
        )
        let shipped = try seed.withUnsafeBytes { try Curve25519.Signing.PrivateKey(rawRepresentation: Data($0)) }
        #expect(hello[0] == shipped.publicKey.rawRepresentation)
    }

    @Test
    func `A pairing code says which server without naming it`() throws {
        let identity = ShareIdentity(personID: UUID(), privateKey: Curve25519.KeyAgreement.PrivateKey())
        let own = try Self.own("relay.example.org")
        let other = try Self.own("relay.example.net")
        func code(on server: SyncServerChoice) -> PairingCode {
            PairingCode(
                personID: identity.personID, publicKey: identity.publicKey.rawRepresentation, name: "Sam",
                avatar: .monogram(for: "Sam"), server: PairingCode.serverMark(server),
            )
        }
        let mine = code(on: own)
        #expect(mine.server?.count == 8)
        #expect(mine.isOn(own) && !mine.isOn(other) && !mine.isOn(.piru))
        for link in [mine.url, mine.appURL] {
            #expect(!link.absoluteString.contains("example"))
            let read = try #require(PairingCode(url: link))
            #expect(read.server == mine.server)
        }
        // Piru's server adds nothing to the link, so every earlier build's code reads as Piru's.
        let piru = code(on: .piru)
        #expect(piru.server == nil && piru.isOn(.piru) && !piru.isOn(own))
        // With this device's address lost, its code matches no server.
        #expect(PairingCode.serverMark(nil) == Data())
        #expect(throws: SyncPersonLink.LinkError.noServer) { try SyncPersonLink.helloKey(of: identity, on: nil) }
        #expect(piru.appURL.query?.contains("r=") == false)
        // A mark that does not read still says "another server".
        let mark = try #require(mine.server)
        let mangled = try #require(URL(string: mine.appURL.absoluteString.replacingOccurrences(
            of: "r=" + mark.base64URLEncoded, with: "r=AAAA",
        )))
        let read = try #require(PairingCode(url: mangled))
        #expect(!read.isOn(.piru) && !read.isOn(own))
    }

    // MARK: Join links

    @Test
    func `A join link names the device's own server, and Piru's adds nothing`() throws {
        let own = try Self.own("relay.example.org:8443")
        let invite = SyncJoinInvite.random(on: own)
        let link = invite.url.absoluteString
        #expect(link.contains("relay=relay.example.org:8443") || link.contains("relay=relay.example.org%3A8443"))
        #expect(SyncJoinInvite(parsing: link) == invite)
        let outcome = try #require(DeepLink.decode(invite.url))
        #expect(outcome.sheet == .syncJoin(code: invite.code.text, secret: invite.secret, relay: "relay.example.org:8443"))

        let piru = SyncJoinInvite.random(on: .piru)
        #expect(piru.url.query?.contains("relay") == false)
        #expect(SyncJoinInvite(parsing: piru.url.absoluteString)?.server == .piru)
        // Typed words say nothing about a server.
        #expect(SyncJoinInvite(parsing: invite.code.text)?.server == nil)
    }

    @Test
    func `A link whose server does not read counts as its code alone`() throws {
        let invite = SyncJoinInvite.random(on: .piru)
        for relay in ["192.168.1.1", "Relay.Example.org", "relay.example.org/x", "a b", ""] {
            var components = try #require(URLComponents(url: invite.url, resolvingAgainstBaseURL: false))
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "relay", value: relay)]
            let link = try #require(components.url)
            let read = try #require(SyncJoinInvite(parsing: link.absoluteString))
            #expect(read.code == invite.code)
            #expect(read.secret == nil && read.server == nil, "\(relay)")
            // The route keeps the link's own words, so the screen never reads it as Piru's server.
            #expect(DeepLink.decode(link)?.sheet == .syncJoin(code: invite.code.text, secret: nil, relay: relay))
            #expect(SyncJoinInvite.namedServer(relay) == .unreadable)
        }
    }

    @Test
    func `A code for a device on another server stops before any request`() throws {
        let other = try Self.own("relay.example.org")
        let invite = SyncJoinInvite.random(on: other)
        let model = SyncJoinModel()
        model.join(invite.code.text, scanned: invite)
        #expect(model.phase == .stopped(.otherServer(other)))
        #expect(!model.isWorking)
    }

    // MARK: The check before saving

    private static func check(_ body: String, status: Int = 200) async throws -> (Result<Void, SyncServerCheck.Failure>, RelayHost) {
        let base = RelayStub.register { _ in (status, Data(body.utf8), [:]) }
        let name = try #require(base.host())
        let host = try #require(RelayHost(canonicalizing: name))
        return await (SyncServerCheck.check(host, session: RelayStub.session()), host)
    }

    private static func failure(_ result: Result<Void, SyncServerCheck.Failure>) -> SyncServerCheck.Failure? {
        if case let .failure(failure) = result { failure } else { nil }
    }

    @Test
    func `A server is kept only when it is a Piru relay under the address typed`() async throws {
        let (elsewhere, _) = try await Self.check(#"{"version":1,"auth":[1,2],"hosts":["relay.example.org"]}"#)
        #expect(Self.failure(elsewhere) == .otherAddress)
        let (old, _) = try await Self.check(#"{"version":1}"#)
        #expect(Self.failure(old) == .tooOld)
        let (v1Only, _) = try await Self.check(#"{"version":1,"auth":[1],"hosts":["x.test"]}"#)
        #expect(Self.failure(v1Only) == .tooOld)
        let (page, _) = try await Self.check("<html>hello</html>")
        #expect(Self.failure(page) == .notPiru)
        let (missing, _) = try await Self.check("{}", status: 404)
        #expect(Self.failure(missing) == .notPiru)
        let (long, _) = try await Self.check(String(repeating: " ", count: 2048) + #"{"version":1}"#)
        #expect(Self.failure(long) == .notPiru)
    }

    @Test
    func `The check passes for a relay that lists the address dialed, unsigned`() async throws {
        let name = "relay-\(UUID().uuidString.lowercased()).test"
        let host = try #require(RelayHost(canonicalizing: name))
        RelayStub.register(host: name) { _ in
            (200, Data(#"{"version":1,"auth":[1,2],"hosts":["relay.example.org","\#(name)"]}"#.utf8), [:])
        }
        let result = await SyncServerCheck.check(host, session: RelayStub.session())
        #expect(Self.failure(result) == nil)
        let request = try #require(RelayStub.requests(for: host.url).first)
        #expect(request.method == "GET" && request.target == "/v1/health")
        #expect(request.headers["Piru-Key"] == nil && request.headers["Piru-Signature"] == nil)
    }
}
