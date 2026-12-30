import CryptoKit
import Foundation
import os
import Testing
@testable import Piru

/// Answers requests for one test's host from that test's handler, and records what was asked.
/// Each test gets a host of its own, so tests running in parallel never see each other's requests.
///
/// A handler answers at once. A responder may answer later, from any thread: a long-poll it holds
/// costs CFNetwork's protocol thread nothing, since the answer is handed back on the run loop that
/// started the load, as `URLProtocol` requires.
final nonisolated class RelayStub: URLProtocol, @unchecked Sendable {
    struct Recorded: Sendable {
        let method: String
        let target: String
        let headers: [String: String]
        let body: Data
    }

    typealias Answer = (status: Int, body: Data, headers: [String: String])
    typealias Handler = @Sendable (Recorded) -> Answer
    /// Answers a request by calling its second argument once, now or later, from any thread.
    typealias Responder = @Sendable (Recorded, _ answer: @escaping @Sendable (Answer) -> Void) -> Void

    private struct Host {
        var responder: Responder
        var requests: [Recorded] = []
    }

    private static let hosts = OSAllocatedUnfairLock(initialState: [String: Host]())

    /// Every stub test's session. Hosts are per test, so sharing it mixes nothing, and one session
    /// for the process leaves none to invalidate.
    private static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RelayStub.self]
        return URLSession(configuration: configuration)
    }()

    static func register(_ handler: @escaping Handler) -> URL {
        register(responding: { request, answer in answer(handler(request)) })
    }

    static func register(responding responder: @escaping Responder) -> URL {
        let host = "relay-\(UUID().uuidString.lowercased()).test"
        hosts.withLock { $0[host] = Host(responder: responder) }
        return URL(string: "http://\(host)")!
    }

    /// Registers `handler` under a host the test chose, for a caller that dials `https://<host>`.
    static func register(host: String, _ handler: @escaping Handler) {
        register(host: host, responding: { request, answer in answer(handler(request)) })
    }

    /// Registers `responder` under a host the test chose, for a caller that dials `https://<host>`.
    static func register(host: String, responding responder: @escaping Responder) {
        hosts.withLock { $0[host] = Host(responder: responder) }
    }

    static func session() -> URLSession {
        shared
    }

    static func requests(for base: URL) -> [Recorded] {
        hosts.withLock { $0[base.host() ?? ""]?.requests ?? [] }
    }

    /// Set once the load has answered or been stopped, after which the client hears nothing more.
    private let finished = OSAllocatedUnfairLock(initialState: false)

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let target = url.path() + (url.query().map { "?\($0)" } ?? "")
        let recorded = Recorded(
            method: request.httpMethod ?? "GET", target: target,
            headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request),
        )
        let responder = Self.hosts.withLock { hosts -> Responder? in
            hosts[host]?.requests.append(recorded)
            return hosts[host]?.responder
        }
        guard let responder else { return }
        let loop = ClientRunLoop()
        responder(recorded) { answer in
            loop.perform { self.finish(answer, url: url) }
        }
    }

    override func stopLoading() {
        finished.withLock { $0 = true }
    }

    /// Hands `answer` to the client, on the thread that started the load.
    private func finish(_ answer: Answer, url: URL) {
        let first = finished.withLock { done in
            defer { done = true }
            return !done
        }
        guard first else { return }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// The run loop of the thread a load started on, where its client must be called.
    private struct ClientRunLoop: @unchecked Sendable {
        let loop = CFRunLoopGetCurrent()!

        func perform(_ work: @escaping @Sendable () -> Void) {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, work)
            CFRunLoopWakeUp(loop)
        }
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

@Suite("Sync relay: request signing and transport")
struct SyncRelayTransportTests {
    // MARK: Fixtures

    private struct Vector: Decodable {
        let method: String
        let target: String
        let body_base64url: String
        let time: Int64
        let nonce_base64url: String
        let host: String
        let body_sha256_hex: String
        let signing_string_hex: String
        let headers: [String: String]
    }

    private struct CanonicalHosts: Decodable {
        struct Accepted: Decodable {
            let input: String
            let canonical: String
        }

        let accepted: [Accepted]
        let rejected: [String]
    }

    private struct VectorFile: Decodable {
        let context: String
        let ed25519_seed_hex: String
        let ed25519_public_key_base64url: String
        let mailbox: String
        let vectors: [Vector]
        let canonical_host: CanonicalHosts
    }

    private static func fixture(file: StaticString = #filePath) throws -> VectorFile {
        let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            .appending(path: "Fixtures").appending(path: "relay-auth-v2-vector.json")
        return try JSONDecoder().decode(VectorFile.self, from: Data(contentsOf: url))
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index ..< next], radix: 16)!)
            index = next
        }
        return data
    }

    private func identity() throws -> SyncIdentity {
        try SyncIdentity.load(from: InMemorySecretStorage())
    }

    private nonisolated static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private static func session() -> URLSession {
        RelayStub.session()
    }

    /// A transport for `me` whose membership holds `me` and `others`, talking to the stub.
    private func makeTransport(
        _ me: SyncIdentity, others: [SyncIdentity], handler: @escaping RelayStub.Handler,
    ) -> SyncRelayTransport {
        let owner = UUID()
        var membership = SyncMembership(owner: owner)
        for device in [me] + others {
            membership.devices[device.device] = device.member(person: owner)
        }
        var transport = SyncRelayTransport(base: RelayStub.register(handler), identity: me, membership: membership)
        transport.session = Self.session()
        transport.retry = .init(attempts: 3, delay: .milliseconds(1), maxDelay: .milliseconds(5))
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
        return transport
    }

    private static func mailbox(_ identity: SyncIdentity) -> String {
        RelayRequestSigner.mailbox(of: identity.signingKey.publicKey.rawRepresentation)
    }

    /// Checks a recorded request's five headers the way a relay of the name it was signed for does.
    private static func verifies(_ request: RelayStub.Recorded, signedBy identity: SyncIdentity) -> Bool {
        guard let host = request.headers["Piru-Host"].flatMap(RelayHost.init(canonicalizing:)),
              host.name == request.headers["Piru-Host"],
              let key = request.headers["Piru-Key"].flatMap(Data.init(base64URLEncoded:)),
              key == identity.signingKey.publicKey.rawRepresentation,
              let time = request.headers["Piru-Time"].flatMap(Int64.init),
              let nonce = request.headers["Piru-Nonce"],
              Data(base64URLEncoded: nonce)?.count == 16,
              let signature = request.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:))
        else { return false }
        let signed = RelayRequestSigner.signingString(
            method: request.method, target: request.target, time: time, nonce: nonce, host: host, body: request.body,
        )
        return identity.signingKey.publicKey.isValidSignature(signature, for: signed)
    }

    // MARK: Signing

    @Test
    func `The signing string and signature match the shared vector`() throws {
        let file = try Self.fixture()
        #expect(file.context == RelayRequestSigner.context)
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Self.bytes(hex: file.ed25519_seed_hex))
        #expect(key.publicKey.rawRepresentation.base64URLEncoded == file.ed25519_public_key_base64url)
        #expect(RelayRequestSigner.mailbox(of: key.publicKey.rawRepresentation) == file.mailbox)
        #expect(file.mailbox.count == 43)
        #expect(file.vectors.count == 3)
        for vector in file.vectors {
            let body = try #require(Data(base64URLEncoded: vector.body_base64url))
            #expect(Self.hex(Data(SHA256.hash(data: body))) == vector.body_sha256_hex)
            let host = try #require(RelayHost(canonicalizing: vector.host))
            #expect(host.name == vector.host)
            let signed = RelayRequestSigner.signingString(
                method: vector.method, target: vector.target, time: vector.time, nonce: vector.nonce_base64url,
                host: host, body: body,
            )
            #expect(Self.hex(signed) == vector.signing_string_hex)
            let signature = try #require(vector.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)))
            #expect(key.publicKey.isValidSignature(signature, for: signed))
            let nonce = try #require(Data(base64URLEncoded: vector.nonce_base64url))
            let headers = try RelayRequestSigner(key: key).headers(
                method: vector.method, target: vector.target, host: host, body: body, time: vector.time, nonce: nonce,
            )
            #expect(headers["Piru-Host"] == vector.headers["Piru-Host"])
            #expect(headers["Piru-Key"] == vector.headers["Piru-Key"])
            #expect(headers["Piru-Time"] == vector.headers["Piru-Time"])
            #expect(headers["Piru-Nonce"] == vector.headers["Piru-Nonce"])
            let ours = try #require(headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)))
            #expect(key.publicKey.isValidSignature(ours, for: signed))
        }
    }

    /// The relay name a request to `address` is signed for.
    private static func hostName(of address: String) -> String? {
        URL(string: address).flatMap(RelayHost.init(base:))?.name
    }

    @Test
    func `A relay's name has one spelling, the same under every locale`() throws {
        let cases = try Self.fixture().canonical_host
        #expect(!cases.accepted.isEmpty && !cases.rejected.isEmpty)
        for accepted in cases.accepted {
            #expect(RelayHost(canonicalizing: accepted.input)?.name == accepted.canonical, "\(accepted.input)")
        }
        for rejected in cases.rejected {
            #expect(RelayHost(canonicalizing: rejected) == nil, "\(rejected)")
        }
        // The name signed for is the address dialed, with its port over plain http.
        #expect(Self.hostName(of: "https://Relay.Example.org:443/v1/health") == "relay.example.org")
        #expect(Self.hostName(of: "https://relay.example.org:8443") == "relay.example.org:8443")
        #expect(Self.hostName(of: "http://relay.lan") == "relay.lan:80")
        #expect(Self.hostName(of: "ftp://relay.example.org") == nil)
        #expect(Self.hostName(of: "https://[::1]:8787") == nil)
        #expect(RelayHost(base: SyncRelayTransport.defaultBaseURL) == .piru)
        #expect(RelayHost.piru.url == URL(string: "https://relay.kagerou.glass"))
    }

    @Test
    func `A request is signed for the relay it is sent to`() async throws {
        let me = try identity()
        let transport = makeTransport(me, others: []) { _ in (204, Data(), [:]) }
        try await transport.unregisterPush()
        let request = try #require(RelayStub.requests(for: transport.base).first)
        #expect(request.headers["Piru-Host"] == RelayHost(base: transport.base)?.name)
        #expect(Self.verifies(request, signedBy: me))
        // The same bytes signed for another relay's name do not verify.
        let other = try #require(RelayHost(canonicalizing: "relay.other.test"))
        let time = try #require(request.headers["Piru-Time"].flatMap(Int64.init))
        let signature = try #require(request.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)))
        let elsewhere = RelayRequestSigner.signingString(
            method: request.method, target: request.target, time: time, nonce: request.headers["Piru-Nonce"] ?? "",
            host: other, body: request.body,
        )
        #expect(!me.signingKey.publicKey.isValidSignature(signature, for: elsewhere))
    }

    @Test
    func `An answer longer than its endpoint sends is refused`() async throws {
        let me = try identity()
        let long = makeTransport(me, others: []) { _ in
            (200, Data(count: SyncRelayTransport.AnswerLimit.other + 1), [:])
        }
        await #expect(throws: SyncRelayError.badAnswer) { try await long.request("GET", "/v1/anything") }
        #expect(RelayStub.requests(for: long.base).count == 1)
        let fits = makeTransport(me, others: []) { _ in (200, Data(count: SyncRelayTransport.AnswerLimit.other), [:]) }
        #expect(try await fits.request("GET", "/v1/anything").count == SyncRelayTransport.AnswerLimit.other)
    }

    @Test
    func `An inbox page with more items than a page holds, or a malformed id or sender, is refused`() async throws {
        let me = try identity()
        let sender = Self.mailbox(me)
        let item: @Sendable (String, String) -> [String: Any] = { id, from in ["id": id, "blob": "AA", "from": from] }
        let pages: [[[String: Any]]] = [
            (0 ... SyncRelayTransport.AnswerLimit.inboxItems).map { item(String($0), sender) },
            [item("", sender)],
            [item("1&after=2", sender)],
            [item(String(repeating: "1", count: 65), sender)],
            [item("1", "short")],
            [item("1", sender + "A")],
        ]
        for page in pages {
            let body = Self.json(["items": page])
            let transport = makeTransport(me, others: []) { _ in (200, body, [:]) }
            await #expect(throws: SyncRelayError.badAnswer) { try await transport.inbox(after: nil, wait: 0) }
        }
        let full = Self.json(["items": (1 ... SyncRelayTransport.AnswerLimit.inboxItems).map { item(String($0), sender) }])
        let transport = makeTransport(me, others: []) { _ in (200, full, [:]) }
        #expect(try await transport.inbox(after: nil, wait: 0).count == SyncRelayTransport.AnswerLimit.inboxItems)
    }

    @Test
    func `A Retry-After longer than five minutes is taken as five minutes`() async throws {
        let me = try identity()
        let transport = makeTransport(me, others: []) { _ in (503, Data(), ["Retry-After": "86400"]) }
        await #expect(throws: SyncRelayError.unavailable(status: 503, retryAfter: .seconds(300))) {
            try await transport.deleteMailbox()
        }
    }

    @Test
    func `A redirect is never followed`() async throws {
        let delegate = SyncRelayTransport.sharedSession.delegate
        #expect(delegate is RelayRedirectRefusal)
        let asked = try #require(URL(string: "https://relay.example.org/v1/inbox"))
        let answer = try #require(HTTPURLResponse(
            url: asked, statusCode: 307, httpVersion: nil,
            headerFields: ["Location": "https://elsewhere.example/v1/inbox"],
        ))
        let followed: URLRequest? = await withCheckedContinuation { continuation in
            RelayRedirectRefusal().urlSession(
                .shared, task: URLSession.shared.dataTask(with: URL(string: "https://relay.example.org")!),
                willPerformHTTPRedirection: answer, newRequest: URLRequest(url: URL(string: "https://elsewhere.example")!),
            ) { continuation.resume(returning: $0) }
        }
        #expect(followed == nil)
    }

    @Test
    func `A request signature never opens as a batch signature`() throws {
        let file = try Self.fixture()
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Self.bytes(hex: file.ed25519_seed_hex))
        let vector = file.vectors[0]
        let signature = try #require(vector.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)))
        let payload = Self.bytes(hex: vector.signing_string_hex).dropFirst(RelayRequestSigner.context.utf8.count + 1)
        #expect(!key.publicKey.isValidSignature(signature, for: Data("glass.kagerou.piru.sync.batch.v1\n".utf8) + payload))
    }

    // MARK: Transport

    @Test
    func `Sending seals once and fans out to each recipient's mailbox`() async throws {
        let me = try identity()
        let others = try (0 ..< 3).map { _ in try identity() }
        let transport = makeTransport(me, others: others) { _ in (200, Self.json([String: String]()), [:]) }
        let payload = Data("signed batch".utf8)
        try await transport.send(payload, to: others.map(\.device))

        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.method == "POST")
        #expect(request.target == "/v1/send")
        #expect(Self.verifies(request, signedBy: me))
        let sent = try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        #expect(sent["to"] as? [String] == others.map(Self.mailbox))
        let blob = try #require((sent["blob"] as? String).flatMap(Data.init(base64URLEncoded:)))
        #expect(SyncSealedEnvelope.buckets.contains(blob.count))
        for other in others {
            let opened = try SyncSealedEnvelope.open(blob, with: other) { $0 == me.device ? me.agreementKey.publicKey : nil }
            #expect(opened.payload == payload)
        }
    }

    @Test
    func `More recipients than one send takes go in several envelopes`() async throws {
        let me = try identity()
        let others = try (0 ..< 40).map { _ in try identity() }
        let transport = makeTransport(me, others: others) { _ in (200, Self.json([String: String]()), [:]) }
        try await transport.send(Data([1, 2, 3]), to: others.map(\.device))
        let sends = try RelayStub.requests(for: transport.base).map {
            try #require(JSONSerialization.jsonObject(with: $0.body) as? [String: Any])["to"] as? [String]
        }
        #expect(sends.map { $0?.count } == [32, 8])
        #expect(sends.flatMap { $0 ?? [] } == others.map(Self.mailbox))
    }

    @Test
    func `A recipient outside the membership is refused before anything is sent`() async throws {
        let me = try identity(), stranger = try identity()
        let transport = makeTransport(me, others: []) { _ in (200, Self.json([String: String]()), [:]) }
        await #expect(throws: SyncRelayError.unknownRecipient) {
            try await transport.send(Data([1]), to: [stranger.device])
        }
        #expect(RelayStub.requests(for: transport.base).isEmpty)
    }

    @Test
    func `The inbox hands on what opens, keeps unknown senders and drops the rest`() async throws {
        let me = try identity(), friend = try identity(), stranger = try identity(), liar = try identity()
        let good = try SyncSealedEnvelope.seal(Data("hello".utf8), from: friend, to: [(me.device, me.agreementKey.publicKey)])
        let early = try SyncSealedEnvelope.seal(Data("not yet".utf8), from: stranger, to: [(me.device, me.agreementKey.publicKey)])
        let relabeled = try SyncSealedEnvelope.seal(Data("other".utf8), from: liar, to: [(me.device, me.agreementKey.publicKey)])
        let items: [[String: Any]] = [
            ["id": "1", "blob": good.base64URLEncoded, "from": Self.mailbox(friend), "at": 1],
            ["id": "2", "blob": early.base64URLEncoded, "from": Self.mailbox(stranger), "at": 2],
            ["id": "3", "blob": Data(count: 1024).base64URLEncoded, "from": Self.mailbox(friend), "at": 3],
            ["id": "4", "blob": relabeled.base64URLEncoded, "from": Self.mailbox(friend), "at": 4],
            ["id": "5", "blob": "!!", "from": Self.mailbox(friend), "at": 5],
        ]
        let inbox = Self.json(["items": items])
        var transport = makeTransport(me, others: [friend, liar]) { request in
            request.target.hasPrefix("/v1/inbox") ? (200, inbox, [:]) : (204, Data(), [:])
        }
        transport.wait = 25
        let arrived = try await transport.incoming()
        #expect(arrived == [SyncIncoming(id: "1", envelope: Data("hello".utf8), sender: friend.device)])

        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.map(\.target) == ["/v1/inbox?wait=25", "/v1/ack"])
        #expect(requests.allSatisfy { Self.verifies($0, signedBy: me) })
        let acked = try #require(JSONSerialization.jsonObject(with: requests[1].body) as? [String: [String]])
        #expect(acked["ids"] == ["3", "4", "5"])
    }

    @Test
    func `An envelope from a removed device is acknowledged and dropped, and an active one's opens`() async throws {
        let me = try identity(), friend = try identity(), removed = try identity()
        let good = try SyncSealedEnvelope.seal(Data("hello".utf8), from: friend, to: [(me.device, me.agreementKey.publicKey)])
        let statement = try SyncSealedEnvelope.seal(Data("membership".utf8), from: removed, to: [(me.device, me.agreementKey.publicKey)])
        let items: [[String: Any]] = [
            ["id": "1", "blob": statement.base64URLEncoded, "from": Self.mailbox(removed), "at": 1],
            ["id": "2", "blob": good.base64URLEncoded, "from": Self.mailbox(friend), "at": 2],
        ]
        let inbox = Self.json(["items": items])
        var transport = makeTransport(me, others: [friend, removed]) { request in
            request.target.hasPrefix("/v1/inbox") ? (200, inbox, [:]) : (204, Data(), [:])
        }
        transport.membership.devices[removed.device]?.retired = true
        let arrived = try await transport.incoming()
        #expect(arrived == [SyncIncoming(id: "2", envelope: Data("hello".utf8), sender: friend.device)])
        #expect(!transport.held.contains("1"))

        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.map(\.target) == ["/v1/inbox?wait=0", "/v1/ack"])
        let acked = try #require(JSONSerialization.jsonObject(with: requests[1].body) as? [String: [String]])
        #expect(acked["ids"] == ["1"])
    }

    @Test
    func `The long-poll wait is clamped to what the relay allows`() async throws {
        let me = try identity()
        var transport = makeTransport(me, others: []) { _ in (200, Self.json(["items": []]), [:]) }
        #expect(try await transport.incoming().isEmpty)
        transport.wait = 99
        _ = try await transport.incoming()
        #expect(RelayStub.requests(for: transport.base).map(\.target) == ["/v1/inbox?wait=0", "/v1/inbox?wait=25"])
    }

    @Test
    func `Acknowledging, deleting the mailbox and push registration send what the contract says`() async throws {
        let me = try identity()
        let transport = makeTransport(me, others: []) { _ in (204, Data(), [:]) }
        try await transport.acknowledge([])
        try await transport.acknowledge(["a", "b"])
        try await transport.deleteMailbox()
        try await transport.registerPush(token: "ab01", platform: .apns, sandbox: true)
        try await transport.unregisterPush()
        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.map { "\($0.method) \($0.target)" } == [
            "POST /v1/ack", "DELETE /v1/mailbox", "PUT /v1/push", "DELETE /v1/push",
        ])
        #expect(requests.allSatisfy { Self.verifies($0, signedBy: me) })
        let ack = try JSONSerialization.jsonObject(with: requests[0].body) as? [String: [String]]
        #expect(ack == ["ids": ["a", "b"]])
        let push = try #require(JSONSerialization.jsonObject(with: requests[2].body) as? [String: Any])
        #expect(push["platform"] as? String == "apns")
        #expect(push["token"] as? String == "ab01")
        #expect(push["sandbox"] as? Bool == true)
        #expect(requests[1].body.isEmpty)
    }

    @Test(arguments: [
        (413, SyncRelayError.tooLarge, 1),
        (507, SyncRelayError.mailboxFull, 1),
        (401, SyncRelayError.refused(status: 401), 1),
        (429, SyncRelayError.rateLimited(retryAfter: .zero), 3),
        (503, SyncRelayError.unavailable(status: 503, retryAfter: .zero), 3),
    ])
    func `Refusals map to typed errors and only transient ones are retried`(
        status: Int, expected: SyncRelayError, tries: Int,
    ) async throws {
        let me = try identity()
        let transport = makeTransport(me, others: []) { _ in (status, Data(), ["Retry-After": "0"]) }
        await #expect(throws: expected) { try await transport.deleteMailbox() }
        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.count == tries)
        #expect(Set(requests.compactMap { $0.headers["Piru-Nonce"] }).count == tries)
    }

    @Test
    func `A transient failure followed by success succeeds`() async throws {
        let me = try identity()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let transport = makeTransport(me, others: []) { _ in
            calls.withLock { $0 += 1; return $0 } == 1 ? (502, Data(), [:]) : (204, Data(), [:])
        }
        try await transport.deleteMailbox()
        #expect(RelayStub.requests(for: transport.base).count == 2)
    }

    @Test
    func `An answer that is not the contract's is an error`() async throws {
        let me = try identity(), other = try identity()
        let transport = makeTransport(me, others: [other]) { _ in (200, Data("[]".utf8), [:]) }
        await #expect(throws: SyncRelayError.badAnswer) { try await transport.send(Data([1]), to: [other.device]) }
        await #expect(throws: SyncRelayError.badAnswer) { try await transport.incoming() }
    }

    @Test
    func `A send that left some mailboxes out names exactly those devices`() async throws {
        let me = try identity()
        let others = try (0 ..< 3).map { _ in try identity() }
        let left = Self.mailbox(others[1])
        let transport = makeTransport(me, others: others) { _ in (200, Self.json(["full": [left]]), [:]) }
        await #expect(throws: SyncRelayError.undelivered([others[1].device])) {
            try await transport.send(Data([1]), to: others.map(\.device))
        }
        #expect(RelayStub.requests(for: transport.base).count == 1)
    }

    @Test
    func `A Retry-After past the policy's longest wait ends the request at once`() async throws {
        let me = try identity()
        let transport = makeTransport(me, others: []) { _ in (503, Data(), ["Retry-After": "300"]) }
        await #expect(throws: SyncRelayError.unavailable(status: 503, retryAfter: .seconds(300))) { try await transport.deleteMailbox() }
        #expect(RelayStub.requests(for: transport.base).count == 1)
    }

    @Test
    func `A request refused as signed before a relay restart goes through signed afresh`() async throws {
        let me = try identity()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let transport = makeTransport(me, others: []) { _ in
            calls.withLock { $0 += 1; return $0 } == 1 ? (503, Data(), ["Retry-After": "0"]) : (204, Data(), [:])
        }
        try await transport.request("POST", "/v1/join/slot", body: Data("{}".utf8), once: true)
        let requests = RelayStub.requests(for: transport.base)
        #expect(requests.count == 2)
        #expect(Set(requests.compactMap { $0.headers["Piru-Nonce"] }).count == 2)
        #expect(requests.allSatisfy { Self.verifies($0, signedBy: me) })
    }
}

@Suite("Sync relay: an outbox batch some mailboxes had no room for")
struct SyncOutboxDeliveryTests {
    @Test
    func `It goes later to the devices left out alone, and is forgotten once all hold it`() async throws {
        let relay = FakeRelay()
        let me = SyncIdentity(
            device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
        )
        let others = (0 ..< 3).map { _ in
            SyncIdentity(
                device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(),
                agreementKey: Curve25519.KeyAgreement.PrivateKey(),
            )
        }
        let owner = UUID()
        var membership = SyncMembership(owner: owner)
        for device in [me] + others {
            membership.devices[device.device] = device.member(person: owner)
        }
        var transport = SyncRelayTransport(base: relay.base, identity: me, membership: membership)
        transport.session = RelayStub.session()
        transport.clockOffset = SyncRelayClockOffset()
        let mailboxes = others.map { RelayRequestSigner.mailbox(of: $0.signingKey.publicKey.rawRepresentation) }
        let undelivered = SyncUndeliveredStore()
        var acknowledged: [UInt64] = []
        let outbox: [(sequence: UInt64, envelope: Data)] = [(1, Data("one".utf8)), (2, Data("two".utf8))]
        let recipients = others.map(\.device)

        relay.setFull(mailboxes[2])
        await #expect(throws: SyncRelayError.undelivered([others[2].device])) {
            try await SyncOutboxDelivery.send(
                outbox, to: recipients, over: transport, undelivered: undelivered, acknowledge: { acknowledged.append($0) },
            )
        }
        #expect(acknowledged.isEmpty)
        #expect(mailboxes.map { relay.items(in: $0).count } == [1, 1, 0])
        #expect(undelivered.devices(for: 1) == [others[2].device])

        relay.setFull(mailboxes[2], false)
        try await SyncOutboxDelivery.send(
            outbox, to: recipients, over: transport, undelivered: undelivered, acknowledge: { acknowledged.append($0) },
        )
        #expect(acknowledged == [1, 2])
        #expect(mailboxes.map { relay.items(in: $0).count } == [2, 2, 2])
        #expect(undelivered.devices(for: 1) == nil)

        // No mailbox with room: 507, nothing stored, nothing forgotten.
        for mailbox in mailboxes {
            relay.setFull(mailbox)
        }
        await #expect(throws: SyncRelayError.mailboxFull) {
            try await SyncOutboxDelivery.send(
                [(3, Data("three".utf8))], to: recipients, over: transport, undelivered: undelivered,
                acknowledge: { acknowledged.append($0) },
            )
        }
        #expect(acknowledged == [1, 2])
    }
}
