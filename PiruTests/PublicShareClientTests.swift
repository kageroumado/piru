import CryptoKit
import Foundation
import os
import SwiftData
import Testing
@testable import Piru

/// A share server at a host of its own, answering from a script: each request takes the next
/// answer its method and path ask for.
private final nonisolated class ShareServerStub: Sendable {
    typealias Answer = RelayStub.Answer

    let host = "shares-\(UUID().uuidString.lowercased()).test"
    private let script: OSAllocatedUnfairLock<[String: [Answer]]>
    /// Answers kept back until ``release()``.
    private let held = OSAllocatedUnfairLock(initialState: [@Sendable () -> Void]())

    /// `answers` by `"<METHOD> <path>"`, where every share's path is `/api/s/{id}`. A request
    /// whose list has run out gets the list's last answer again. A request whose key is in
    /// `holding` arrives and is recorded at once, and is answered at ``release()``.
    init(_ answers: [String: [Answer]], holding: Set<String> = []) {
        script = OSAllocatedUnfairLock(initialState: answers)
        RelayStub.register(host: host) { [script, held] request, answer in
            let path = request.target.hasPrefix("/api/s/") && !["/api/s/health", "/api/s/challenge"].contains(request.target)
                ? "/api/s/{id}" : request.target
            let key = "\(request.method) \(path)"
            let reply = script.withLock { script -> Answer in
                guard var list = script[key], let first = list.first else { return (599, Data(), [:]) }
                if list.count > 1 { list.removeFirst() }
                script[key] = list
                return first
            }
            if holding.contains(key) {
                held.withLock { $0.append { answer(reply) } }
            } else {
                answer(reply)
            }
        }
    }

    /// A request still held when the test lets go of its stub is answered then, so no request
    /// outlives its test.
    deinit {
        release()
    }

    /// Answers every request held so far.
    func release() {
        let answers = held.withLock { held in
            defer { held.removeAll() }
            return held
        }
        for answer in answers {
            answer()
        }
    }

    var server: PublicShareServer {
        PublicShareServer(host: RelayHost(canonicalizing: host)!)
    }

    var client: PublicShareClient {
        PublicShareClient(server: server, session: RelayStub.session())
    }

    var requests: [RelayStub.Recorded] {
        RelayStub.requests(for: URL(string: "https://\(host)")!)
    }

    func requests(_ method: String) -> [RelayStub.Recorded] {
        requests.filter { $0.method == method && $0.target.hasPrefix("/api/s/") && !$0.target.hasSuffix("/challenge") }
    }

    static func challenge(bits: Int = 0) -> Answer {
        (200, Data(#"{"challenge":"AAAAAGlPq4D3q0Yb1cJx0G0m3m2q5r7Lk9wZc1hU","bits":\#(bits),"expires":1900000000}"#.utf8), [:])
    }

    static func refusal(_ status: Int, _ error: String, headers: [String: String] = [:]) -> Answer {
        (status, Data(#"{"error":"\#(error)"}"#.utf8), headers)
    }
}

private extension RelayStub.Recorded {
    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The share id a request named.
    var shareID: String {
        String(target.dropFirst("/api/s/".count))
    }
}

@Suite("Public links: share server requests")
struct PublicShareClientTests {
    /// What a create is handed: the client seals it under each id it tries.
    private static func frame() throws -> Data {
        try PublicShareWire.frame(PublicShareWire.deflate(Data(#"{"v":1}"#.utf8)))
    }

    private static let key = Data(repeating: 7, count: 32)
    private static let token = Data(repeating: 9, count: 32)
    /// 2030-01-01T00:00:00Z, a whole hour.
    private static let end = 1_893_456_000

    // MARK: Create

    @Test
    func `A create sends the token its id derives from, keeps the end the server names, and seals under its id`() async throws {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [(201, Data(), ["X-Share-Expires": "\(Self.end)", "ETag": "\"x\""])],
        ])
        let created = try await stub.client.create(frame: Self.frame(), key: Self.key, lifetime: .seconds(7200))
        #expect(created.receipt.expiresAt == Date(timeIntervalSince1970: TimeInterval(Self.end)))
        #expect(created.receipt.idleExpiresAt == nil)

        let put = try #require(stub.requests("PUT").first)
        #expect(put.shareID == created.id)
        #expect(put.header("If-None-Match") == "*")
        #expect(created.id == PublicShareLink.shareID(for: created.manageToken))
        #expect(put.header("Authorization") == "Bearer \(PublicShareLink.bearer(created.manageToken))")
        #expect(put.header("X-Manage-Token-Hash") == nil)
        #expect(put.header("X-TTL-Seconds") == "7200")
        #expect(put.header("X-PoW-Challenge") == nil && put.header("X-PoW-Solution") == nil)
        #expect(put.body.count == PublicShareWire.wireLengths[0])
        #expect(try PublicShareWire.open(put.body, id: created.id, key: Self.key) == Data(#"{"v":1}"#.utf8))
        // Nothing the server is sent carries the key, and only Authorization carries the token.
        let keyText = PublicShareBase64.encode(Self.key)
        let tokenText = PublicShareBase64.encode(created.manageToken)
        for request in stub.requests {
            #expect(!request.target.contains(keyText) && !request.headers.values.contains { $0.contains(keyText) })
            #expect(!request.headers.contains { $0.key != "Authorization" && $0.value.contains(tokenText) })
        }
    }

    @Test
    func `A link that ends when idle takes the idle end the server names`() async throws {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [(201, Data(), ["X-Share-Idle-Expires": "1893456000"])],
        ])
        let created = try await stub.client.create(frame: Self.frame(), key: Self.key, lifetime: .untilIdle)
        #expect(created.receipt.expiresAt == nil)
        #expect(created.receipt.idleExpiresAt == Date(timeIntervalSince1970: 1_893_456_000))
        #expect(stub.requests("PUT").first?.header("X-TTL-Seconds") == "0")
    }

    @Test
    func `A lifetime is sent within the server's hour to a year, and none when unchanged`() async throws {
        let cases: [(PublicShareClient.Lifetime, String?)] = [
            (.seconds(10), "3600"), (.seconds(100_000_000), "31536000"), (.unchanged, nil),
        ]
        for (lifetime, header) in cases {
            let stub = ShareServerStub([
                "GET /api/s/challenge": [ShareServerStub.challenge()],
                "PUT /api/s/{id}": [(201, Data(), [:])],
            ])
            _ = try await stub.client.create(frame: Self.frame(), key: Self.key, lifetime: lifetime)
            #expect(stub.requests("PUT").first?.header("X-TTL-Seconds") == header)
        }
    }

    @Test
    func `An id the server already holds is replaced by a new one, sealed again`() async throws {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [ShareServerStub.refusal(409, "the id is taken"), (201, Data(), [:])],
        ])
        let created = try await stub.client.create(frame: Self.frame(), key: Self.key)
        let puts = stub.requests("PUT")
        try #require(puts.count == 2)
        #expect(puts[0].shareID != puts[1].shareID)
        #expect(puts[0].header("Authorization") != puts[1].header("Authorization"))
        #expect(created.id == puts[1].shareID)
        #expect(created.id == PublicShareLink.shareID(for: created.manageToken))
        #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.open(puts[1].body, id: puts[0].shareID, key: Self.key) }
        #expect(try PublicShareWire.open(puts[1].body, id: puts[1].shareID, key: Self.key) == Data(#"{"v":1}"#.utf8))
    }

    @Test
    func `A server that holds every id tried gives up after three`() async {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [ShareServerStub.refusal(409, "the id is taken")],
        ])
        await #expect(throws: PublicShareError.idTaken) {
            try await stub.client.create(frame: Self.frame(), key: Self.key)
        }
        #expect(stub.requests("PUT").count == 3)
    }

    @Test
    func `A proof of work is solved for the id it goes with`() async throws {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge(bits: 8)],
            "PUT /api/s/{id}": [(201, Data(), [:])],
        ])
        let created = try await stub.client.create(frame: Self.frame(), key: Self.key)
        let put = try #require(stub.requests("PUT").first)
        let challenge = try #require(put.header("X-PoW-Challenge"))
        let solution = try #require(put.header("X-PoW-Solution"))
        #expect(PublicShareProofOfWork.isSolved(challenge: challenge, id: created.id, solution: solution, bits: 8))
    }

    @Test
    func `A challenge that ran out is solved again once, and a second refusal ends the create`() async throws {
        let once = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge(bits: 1)],
            "PUT /api/s/{id}": [ShareServerStub.refusal(400, "challenge"), (201, Data(), [:])],
        ])
        _ = try await once.client.create(frame: Self.frame(), key: Self.key)
        #expect(once.requests("PUT").count == 2)

        let twice = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge(bits: 1)],
            "PUT /api/s/{id}": [ShareServerStub.refusal(400, "challenge")],
        ])
        await #expect(throws: PublicShareError.proofOfWork) {
            try await twice.client.create(frame: Self.frame(), key: Self.key)
        }
        #expect(twice.requests("PUT").count == 2)
    }

    @Test
    func `A rate limit carries the wait the server names`() async {
        let stub = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [ShareServerStub.refusal(429, "rate limited", headers: ["Retry-After": "120"])],
        ])
        await #expect(throws: PublicShareError.rateLimited(retryAfterSeconds: 120)) {
            try await stub.client.create(frame: Self.frame(), key: Self.key)
        }
    }

    @Test
    func `Full storage and a too large blob read as what they are`() async {
        let full = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [ShareServerStub.refusal(503, "storage is full", headers: ["Retry-After": "300"])],
        ])
        await #expect(throws: PublicShareError.unavailable(retryAfterSeconds: 300)) {
            try await full.client.create(frame: Self.frame(), key: Self.key)
        }
        let large = ShareServerStub([
            "GET /api/s/challenge": [ShareServerStub.challenge()],
            "PUT /api/s/{id}": [ShareServerStub.refusal(413, "body too large")],
        ])
        await #expect(throws: PublicShareError.tooLarge) {
            try await large.client.create(frame: Self.frame(), key: Self.key)
        }
    }

    // MARK: Update and delete

    @Test
    func `An update carries the token as a bearer and takes the end from the answer`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), ["X-Share-Expires": "\(Self.end)"])]])
        let id = "AAECAwQFBgcICQoL"
        let wire = try PublicShareWire.seal(json: Data(#"{"v":1}"#.utf8), id: id, key: Self.key)
        let receipt = try await stub.client.update(id: id, wire: wire, manageToken: Self.token)
        #expect(receipt.expiresAt == Date(timeIntervalSince1970: TimeInterval(Self.end)))
        let put = try #require(stub.requests("PUT").first)
        #expect(put.shareID == id)
        #expect(put.header("Authorization") == "Bearer \(PublicShareLink.bearer(Self.token))")
        #expect(put.header("If-None-Match") == nil)
        #expect(put.header("X-TTL-Seconds") == nil)
        #expect(put.body == wire)
    }

    @Test
    func `An update or a delete of a share the server no longer holds reads as gone`() async throws {
        let stub = ShareServerStub([
            "PUT /api/s/{id}": [ShareServerStub.refusal(404, "not found")],
            "DELETE /api/s/{id}": [ShareServerStub.refusal(404, "not found")],
        ])
        let id = "AAECAwQFBgcICQoL"
        let wire = try PublicShareWire.seal(json: Data(#"{"v":1}"#.utf8), id: id, key: Self.key)
        await #expect(throws: PublicShareError.gone) { try await stub.client.update(id: id, wire: wire, manageToken: Self.token) }
        await #expect(throws: PublicShareError.gone) { try await stub.client.delete(id: id, manageToken: Self.token) }
    }

    @Test
    func `A delete answered 204 is done, and a wrong token is unauthorized`() async throws {
        let done = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]])
        try await done.client.delete(id: "AAECAwQFBgcICQoL", manageToken: Self.token)
        #expect(done.requests("DELETE").first?.header("Authorization") == "Bearer \(PublicShareLink.bearer(Self.token))")

        let refused = ShareServerStub(["DELETE /api/s/{id}": [ShareServerStub.refusal(401, "unauthorized")]])
        await #expect(throws: PublicShareError.unauthorized) {
            try await refused.client.delete(id: "AAECAwQFBgcICQoL", manageToken: Self.token)
        }
    }

    // MARK: Health

    @Test
    func `Health reads a share server of this protocol, and nothing else`() async throws {
        let body = #"""
        {"version":1,"release":"1.0.0","maxBytes":65565,"powBits":0,"defaultTTLSeconds":2592000,
         "maxTTLSeconds":31536000,"allowsIndefinite":true,"inactivityExpirySeconds":7776000}
        """#
        let good = ShareServerStub(["GET /api/s/health": [(200, Data(body.utf8), [:])]])
        let health = try await good.client.health()
        #expect(health.allowsIndefinite)
        #expect(health.maxTTLSeconds == 31_536_000)

        let other = ShareServerStub(["GET /api/s/health": [(200, Data(body.replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8), [:])]])
        await #expect(throws: PublicShareError.notShareServer) { try await other.client.health() }
        let page = ShareServerStub(["GET /api/s/health": [(200, Data("<html></html>".utf8), [:])]])
        await #expect(throws: PublicShareError.notShareServer) { try await page.client.health() }
    }
}

// MARK: - The service

@Suite("Public links: service")
@MainActor
struct PublicShareServiceTests {
    private static func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    private static func settings() -> DeviceOnlyDefaults {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-service-\(UUID().uuidString)")
        return DeviceOnlyDefaults(file: DeviceOnlyDefaults.file(in: folder), writes: true)
    }

    /// A session with one dose of caffeine an hour ago, and a live link to it on `stub` that ends
    /// a week after `now`.
    private static func journal(on stub: ShareServerStub, in context: ModelContext, now: Date) throws -> (Session, PublishedShare) {
        let session = Session(startDate: now.addingTimeInterval(-3600))
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-3600))
        dose.session = session
        context.insert(dose)
        let share = PublishedShare(
            sessionID: session.id, shareID: "AAECAwQFBgcICQoL", host: stub.server.name,
            keyData: Data(repeating: 1, count: 32), manageTokenData: Data(repeating: 2, count: 32),
            createdAt: now.addingTimeInterval(-60), updatedAt: now.addingTimeInterval(-60),
            expiresAt: now.addingTimeInterval(7 * 86400),
        )
        context.insert(share)
        try context.save()
        return (session, share)
    }

    private static func service(_ owed: PublicShareOwedRevocations = .init(storage: InMemorySecretStorage())) -> PublicShareService {
        PublicShareService(session: RelayStub.session(), owed: owed, choice: { .piru }, settings: settings(), lens: { .real })
    }

    @Test
    func `An update the server answers 404 removes the link's row`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [ShareServerStub.refusal(404, "not found")]])
        let container = try Self.container()
        let context = container.mainContext
        let (session, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = Self.service()
        await #expect(throws: PublicShareFailure.linkGone) { try await service.update(share, in: context) }
        #expect(try context.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
        #expect(service.link(for: session.id, in: context) == nil)
    }

    @Test
    func `An update stores the end the server names and what it sent`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), ["X-Share-Expires": "1893456000"])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (_, share) = try Self.journal(on: stub, in: context, now: now)
        try await Self.service().update(share, lifetime: .seconds(86400), in: context, now: now)
        #expect(share.expiresAt == Date(timeIntervalSince1970: 1_893_456_000))
        #expect(share.updatedAt == now)
        #expect(share.contentDigest?.count == 32)
        let put = try #require(stub.requests("PUT").first)
        #expect(put.header("X-TTL-Seconds") == "86400")
        // What was sent opens with the row's own key and shows the session.
        let json = try PublicShareWire.open(put.body, id: share.shareID, key: share.keyData)
        let snapshot = try #require(PublicSessionSnapshot.decode(json))
        #expect(snapshot.doses.count == 1)
    }

    /// A service whose share server is `stub`'s, named for a relay of the user's own, so a pass
    /// over live sessions follows links held there.
    private static func followingService(
        on stub: ShareServerStub, lens: @escaping @MainActor () -> JournalLens = { .real },
    ) -> PublicShareService {
        let settings = settings()
        PublicShareHost.save(stub.server, settings: settings)
        return PublicShareService(
            session: RelayStub.session(), owed: .init(storage: InMemorySecretStorage()),
            choice: { .own(RelayHost(canonicalizing: "relay.example.org")!) }, settings: settings, lens: lens,
        )
    }

    @Test
    func `A pass uploads a link that follows its session`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (_, share) = try Self.journal(on: stub, in: context, now: now)
        share.autoUpdateWhileLive = true
        try context.save()
        _ = await Self.followingService(on: stub).followLiveSessions(in: context, now: now)
        #expect(stub.requests("PUT").count == 1)
    }

    @Test
    func `Switching auto-update off sends nothing, then or on the next pass`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (_, share) = try Self.journal(on: stub, in: context, now: now)
        share.autoUpdateWhileLive = true
        try context.save()
        let service = Self.followingService(on: stub)
        try service.stopAutoUpdate(share, in: context)
        #expect(!share.autoUpdateWhileLive)
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(stub.requests.isEmpty)
        #expect(share.contentDigest == nil)
    }

    /// A snapshot link to a session of two doses, uploaded once, and the second dose.
    private static func snapshotOfTwo(
        on stub: ShareServerStub, service: PublicShareService, in context: ModelContext, now: Date,
    ) async throws -> (PublishedShare, DoseEntry) {
        let (session, share) = try journal(on: stub, in: context, now: now)
        let second = DoseEntry(substance: "Caffeine", amount: 50, timestamp: now.addingTimeInterval(-1800))
        second.session = session
        context.insert(second)
        try context.save()
        try await service.update(share, in: context, now: now)
        #expect(!share.autoUpdateWhileLive)
        #expect(PublicShareShown(stored: share.shownSnapshot)?.doseIDs.count == 2)
        return (share, second)
    }

    /// The snapshot the `index`th PUT to `stub` showed.
    private static func snapshot(sentBy stub: ShareServerStub, at index: Int, for share: PublishedShare) throws -> PublicSessionSnapshot {
        let puts = stub.requests("PUT")
        try #require(puts.count > index, "PUT \(index) was never sent")
        let put = puts[index]
        let json = try PublicShareWire.open(put.body, id: share.shareID, key: share.keyData)
        return try #require(PublicSessionSnapshot.decode(json))
    }

    /// The doses the `index`th PUT to `stub` showed, by amount.
    private static func amounts(sentBy stub: ShareServerStub, at index: Int, for share: PublishedShare) throws -> [Double?] {
        try snapshot(sentBy: stub, at: index, for: share).doses.map(\.amount)
    }

    /// A pass after an edit made on this device.
    /// The pass the auto-updater starts after a save on this device; the save marked the links.
    @discardableResult
    private static func passAfterEdit(_ service: PublicShareService, in context: ModelContext, now: Date) async -> PublicShareService.LivePass {
        await service.followLiveSessions(in: context, now: now)
    }

    @Test
    func `Deleting a dose re-seals a snapshot link without it`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        #expect(try Self.amounts(sentBy: stub, at: 0, for: share).count == 2)

        context.delete(second)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
        #expect(!share.removalOwed)
        #expect(!share.autoUpdateWhileLive)
        // The removal has been sent; nothing more goes until something else is taken away.
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
    }

    @Test
    func `Adding or editing a dose leaves a snapshot link as it was`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = try #require(second.session)

        let third = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        third.session = session
        context.insert(third)
        second.amount = 75
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)

        // A later removal sends what the link showed less the dose taken away: the dose added
        // since stays off it.
        context.delete(second)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
    }

    @Test
    func `A removal never sends what was edited on a dose the link keeps`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = try #require(second.session)
        let third = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        third.session = session
        context.insert(third)
        try context.save()
        try await service.update(share, in: context, now: now)
        let shown = try Self.snapshot(sentBy: stub, at: 1, for: share)

        second.amount = 75
        second.route = .sublingual
        second.timestamp = now.addingTimeInterval(-1200)
        context.delete(third)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("PUT").count == 3)
        let sent = try Self.snapshot(sentBy: stub, at: 2, for: share)
        let readout = { (dose: PublicSessionSnapshot.Dose) in [dose.name, dose.amountText, dose.route, "\(dose.tSec)"] }
        #expect(sent.doses.map(readout) == shown.doses.prefix(2).map(readout))
    }

    @Test
    func `A deleted dose leaves with what was drawn from it, and times count from the first dose left`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let shown = try Self.snapshot(sentBy: stub, at: 0, for: share)
        #expect(shown.eliminations.contains { $0.name == "Caffeine" && $0.doseCount == 2 })
        let first = try #require(second.session?.orderedDoses.first { $0 !== second })

        context.delete(first)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)

        let sent = try Self.snapshot(sentBy: stub, at: 1, for: share)
        #expect(sent.doses.map(\.amount) == [50])
        #expect(sent.doses.map(\.tSec) == [0])
        // The clearance and the stacked curve counted the dose taken away.
        #expect(sent.eliminations.isEmpty)
        #expect(sent.lanes.isEmpty)
        #expect(sent.classWarnings.isEmpty && sent.pkFindings.isEmpty)
        #expect(sent.doses.compactMap { $0.curve?.samples.max() }.max() == 255)
    }

    @Test
    func `A rewritten note loses its text on a snapshot link, and the new text never reaches it`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        share.includeNotes = true
        let note = SessionNote(timestamp: now.addingTimeInterval(-1200), text: "first words", mood: 4, session: session)
        context.insert(note)
        try context.save()
        try await service.update(share, in: context, now: now)
        let first = try Self.snapshot(sentBy: stub, at: 0, for: share)
        #expect(first.notes.map(\.text) == ["first words"])
        #expect(first.summary == nil)

        // What is added leaves the snapshot as it was.
        let added = SessionNote(timestamp: now.addingTimeInterval(-600), text: "added later", session: session)
        context.insert(added)
        session.note = "written later"
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)

        // A rewrite takes the text off; the rating nobody touched stays.
        note.text = "words with Sam in them"
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
        let sent = try Self.snapshot(sentBy: stub, at: 1, for: share)
        #expect(sent.notes.map(\.text) == [nil])
        #expect(sent.notes.map(\.mood) == [4])
        #expect(sent.summary == nil)
        let published = try #require(String(bytes: sent.encoded(), encoding: .utf8))
        #expect(!published.contains("Sam") && !published.contains("added later") && !published.contains("written later"))
    }

    @Test
    func `A title that changes leaves a snapshot link as it was`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        let named = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-1800))
        named.productName = "Morning tea"
        let ester = DoseEntry(
            substance: "Estradiol", amount: 5, unit: "mg", route: .intramuscular, saltForm: "Valerate",
            timestamp: now.addingTimeInterval(-1200),
        )
        for dose in [named, ester] {
            dose.session = session
            context.insert(dose)
        }
        try context.save()
        try await service.update(share, in: context, now: now)
        let shown = try Self.snapshot(sentBy: stub, at: 0, for: share).doses.map(\.name)
        #expect(shown.count == 3 && shown.contains("Morning tea"))

        named.productName = nil
        ester.saltForm = "Cypionate"
        try context.save()
        #expect(!shown.contains(DoseTitle.resolve(for: ester)))
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)

        // A later removal keeps the names the link showed.
        let first = try #require(session.orderedDoses.first { $0.substance == "Caffeine" })
        context.delete(first)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.snapshot(sentBy: stub, at: 1, for: share).doses.map(\.name) == Array(shown.dropFirst()))
    }

    /// A session of caffeine an hour ago and theanine half an hour ago, with a note and a
    /// summary that name the theanine.
    private static func teaSession(in context: ModelContext, now: Date) throws -> (Session, tea: DoseEntry) {
        let session = Session(startDate: now.addingTimeInterval(-3600))
        context.insert(session)
        let coffee = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-3600))
        let tea = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-1800))
        for dose in [coffee, tea] {
            dose.session = session
            context.insert(dose)
        }
        context.insert(SessionNote(timestamp: now.addingTimeInterval(-1200), text: "the theanine helped", session: session))
        session.note = "Caffeine and theanine"
        try context.save()
        return (session, tea)
    }

    @Test
    func `A title in another language takes nothing from a snapshot link`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, _) = try Self.teaSession(in: context, now: now)
        var options = PublicSessionSnapshotBuilder.Options()
        options.includeNotes = true
        var shown = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        ).shown
        // Written while the app showed another language.
        for index in shown.snapshot.doses.indices where shown.snapshot.doses[index].name == "Caffeine" {
            shown.snapshot.doses[index].name = "Cafeína"
        }
        for index in shown.snapshot.eliminations.indices where shown.snapshot.eliminations[index].name == "Caffeine" {
            shown.snapshot.eliminations[index].name = "Cafeína"
        }
        #expect(shown.snapshot.doses.map(\.name).contains("Cafeína"))
        #expect(shown.taken(by: session, options: options, gone: [], relabel: { _ in nil }).isEmpty)
    }

    @Test
    func `A dose changed to another substance leaves a snapshot link and is never renamed`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, tea) = try Self.teaSession(in: context, now: now)
        let options = PublicSessionSnapshotBuilder.Options()
        let built = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        )

        // The dose is modafinil now, which the owner calls "Moda".
        tea.substance = "Modafinil"
        try context.save()
        let canonical = SubstanceLibrary.lookup("Modafinil")?.name ?? "Modafinil"
        let relabel: @MainActor @Sendable (String) -> String? = { name in name == canonical ? "Moda" : nil }
        let removal = built.shown.taken(by: session, options: options, gone: [], relabel: relabel)
        #expect(removal.doses == [tea.id])
        #expect(removal.renamed.isEmpty)
        let sent = try #require(built.shown.removing(removal)).snapshot
        #expect(sent.doses.map(\.amount) == [100])
        let published = try #require(String(bytes: sent.encoded(), encoding: .utf8))
        #expect(!published.contains("Moda"))
    }

    @Test
    func `A copy that recorded no dose identities drops a dose it would have to rename`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, tea) = try Self.teaSession(in: context, now: now)
        let options = PublicSessionSnapshotBuilder.Options()
        var shown = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        ).shown
        shown.fields?.doses = nil

        tea.substance = "Modafinil"
        try context.save()
        let canonical = SubstanceLibrary.lookup("Modafinil")?.name ?? "Modafinil"
        let relabel: @MainActor @Sendable (String) -> String? = { name in name == canonical ? "Moda" : nil }
        let removal = shown.taken(by: session, options: options, gone: [], relabel: relabel)
        #expect(removal.doses == [tea.id])
        #expect(removal.renamed.isEmpty)
        let sent = try #require(shown.removing(removal)).snapshot
        #expect(sent.doses.map(\.amount) == [100])
        let published = try #require(String(bytes: sent.encoded(), encoding: .utf8))
        #expect(!published.contains("Moda"))
    }

    @Test
    func `Curves are stretched no further than a fresh build would, however many removals`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let session = Session(startDate: now.addingTimeInterval(-10800))
        context.insert(session)
        var doses: [DoseEntry] = []
        for (offset, amount) in [(-10800.0, 100.0), (-7200, 2), (-3600, 2)] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(offset))
            dose.session = session
            context.insert(dose)
            doses.append(dose)
        }
        try context.save()
        let built = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: .init(), colors: [], now: now, relabeled: { _ in false }),
        )
        let tallest = { (shown: PublicShareShown) in shown.snapshot.doses.compactMap { $0.curve?.samples.max() }.max() ?? 0 }

        let once = try #require(built.shown.removing(.init(doses: [doses[0].id])))
        let twice = try #require(once.removing(.init(doses: [doses[1].id])))
        let stretch = try #require(twice.stretch)
        #expect(stretch <= 20.000_001)
        // The second removal finds the cap reached and leaves the curve as the first drew it.
        #expect(tallest(twice) == tallest(once))
        let small = try #require(built.snapshot.doses[2].curve?.samples.max())
        #expect(Double(tallest(twice)) <= Double(small) * 20 / built.stretch + 1)
    }

    @Test
    func `A cleared summary leaves a snapshot link`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, _) = try Self.teaSession(in: context, now: now)
        var options = PublicSessionSnapshotBuilder.Options()
        options.includeNotes = true
        let built = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        )
        #expect(built.snapshot.summary == "Caffeine and theanine")

        session.note = nil
        try context.save()
        let removal = built.shown.taken(by: session, options: options, gone: [], relabel: { _ in nil })
        #expect(removal.summary && removal.noteParts.isEmpty && removal.notes.isEmpty)
        let sent = try #require(built.shown.removing(removal)).snapshot
        #expect(sent.summary == nil)
        #expect(sent.notes == built.snapshot.notes)
        #expect(sent.doses == built.snapshot.doses)
    }

    @Test
    func `A relabel made after a link hides the title the link showed`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, tea) = try Self.teaSession(in: context, now: now)
        tea.productName = "Sencha"
        session.note = "Sencha and caffeine"
        try context.save()
        var options = PublicSessionSnapshotBuilder.Options()
        options.includeNotes = true
        let built = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        )
        #expect(built.snapshot.doses.map(\.name).contains("Sencha"))

        // The owner relabels theanine: the product title the link showed is hidden with it.
        let canonical = SubstanceLibrary.lookup("Theanine")?.name ?? "Theanine"
        let relabel: @MainActor @Sendable (String) -> String? = { name in name == canonical ? "Vitamins" : nil }
        let removal = built.shown.taken(by: session, options: options, gone: [], relabel: relabel)
        #expect(removal.renamed == [tea.id: "Vitamins"])
        let next = try #require(built.shown.removing(removal))
        let published = try #require(String(bytes: next.snapshot.encoded(), encoding: .utf8))
        #expect(!published.contains("Sencha"))
        #expect(next.snapshot.summary == "\(PublicShareHiddenNames.placeholder) and caffeine")
        #expect(next.snapshot.doses.map(\.amount) == built.snapshot.doses.map(\.amount))
        #expect(next.taken(by: session, options: options, gone: [], relabel: relabel).isEmpty)
    }

    @Test
    func `A name hidden since is replaced on a snapshot link as a fresh build would`() async throws {
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        await SubstanceStore.loaded()
        let (session, tea) = try Self.teaSession(in: context, now: now)
        var options = PublicSessionSnapshotBuilder.Options()
        options.includeNotes = true
        let built = try #require(
            PublicSessionSnapshotBuilder.make(session: session, options: options, colors: [], now: now, relabeled: { _ in false }),
        )
        let theanine = { (text: String) in text.localizedCaseInsensitiveContains("theanine") }
        #expect(built.snapshot.doses.map(\.name).contains(where: theanine))

        // The owner renames theanine.
        let canonical = SubstanceLibrary.lookup("Theanine")?.name ?? "Theanine"
        let relabel: @MainActor @Sendable (String) -> String? = { name in name == canonical ? "my tea" : nil }
        let removal = built.shown.taken(by: session, options: options, gone: [], relabel: relabel)
        #expect(removal.doses.isEmpty && removal.notes.isEmpty)
        #expect(removal.renamed == [tea.id: "my tea"])
        let next = try #require(built.shown.removing(removal))
        let sent = next.snapshot

        #expect(sent.doses.map(\.name) == [built.snapshot.doses[0].name, "my tea"])
        #expect(sent.doses.map(\.amount) == built.snapshot.doses.map(\.amount))
        #expect(sent.doses.map(\.tSec) == built.snapshot.doses.map(\.tSec))
        #expect(sent.notes.map(\.text) == ["the \(PublicShareHiddenNames.placeholder) helped"])
        #expect(sent.summary == "Caffeine and \(PublicShareHiddenNames.placeholder)")
        let named = sent.publishedNames + sent.classWarnings.flatMap { [$0.a, $0.b, $0.detail] }
            + sent.pkFindings.flatMap { [$0.subject, $0.with, $0.effect] }
        #expect(!named.contains(where: theanine))
        // Once replaced, the name takes nothing more.
        #expect(next.taken(by: session, options: options, gone: [], relabel: relabel).isEmpty)
    }

    @Test
    func `A removal made while no server can be asked is sent on a later pass`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let relay = ChoiceBox(.piru)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: InMemorySecretStorage()), choice: { relay.choice },
            settings: Self.settings(), lens: { .real },
        )
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)

        relay.choice = nil
        context.delete(second)
        try context.save()
        let offline = await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)
        #expect(share.removalOwed)
        #expect(offline.isFollowing)

        // Not an edit: the pass that comes with the app coming forward.
        relay.choice = .piru
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
        #expect(!share.removalOwed)
    }

    @Test
    func `A server that holds a pass back leaves every link that lost something owed`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [
            (200, Data(), [:]), (200, Data(), [:]), ShareServerStub.refusal(429, "rate_limited"), (200, Data(), [:]),
        ]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (first, firstDose) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = Session(startDate: now.addingTimeInterval(-7200))
        context.insert(session)
        var later: [DoseEntry] = []
        for amount in [30.0, 20] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(-7200 + amount))
            dose.session = session
            context.insert(dose)
            later.append(dose)
        }
        let second = Self.link("BAECAwQFBgcICQoL", token: 3, sessionID: session.id, on: stub)
        second.createdAt = now.addingTimeInterval(-30)
        second.expiresAt = now.addingTimeInterval(7 * 86400)
        context.insert(second)
        try context.save()
        try await service.update(second, in: context, now: now)

        context.delete(firstDose)
        context.delete(later[1])
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        // The first link's re-seal was held back, and the second was never tried.
        #expect(stub.requests("PUT").count == 3)
        #expect(first.removalOwed)
        #expect(second.removalOwed)

        // Not an edit: the pass that comes with the app coming forward.
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(stub.requests("PUT").count == 5)
        #expect(try Self.amounts(sentBy: stub, at: 3, for: first) == [100])
        #expect(try Self.amounts(sentBy: stub, at: 4, for: second) == [30])
        #expect(!first.removalOwed && !second.removalOwed)
    }

    @Test
    func `A deletion's check is saved with the deletion, and outlasts a quit before its pass`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)

        context.delete(second)
        try context.save()
        // Marked by the save itself: nothing is left to save, so a kill now loses nothing.
        #expect(share.removalCheckOwed)
        #expect(PublicShareService.localChanges(of: share) == [second.id])
        #expect(!context.hasChanges)

        // The next launch's service, on its first pass, which no edit asked for.
        _ = await Self.service().followLiveSessions(in: context, now: now)
        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
        #expect(!share.removalCheckOwed && !share.removalOwed)
    }

    @Test
    func `A removal made while another is being sent stays owed`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        var later: [DoseEntry] = []
        for (offset, amount) in [(-1800.0, 50.0), (-900, 25)] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(offset))
            dose.session = session
            context.insert(dose)
            later.append(dose)
        }
        try context.save()
        let made = Task { try await service.update(share, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        stub.release()
        try await made.value

        context.delete(later[0])
        try context.save()
        let pass = Task { await Self.passAfterEdit(service, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 2 }
        // The second removal comes while the first is on its way.
        context.delete(later[1])
        try context.save()
        stub.release()
        #expect(await pass.value.passAgain)
        #expect(share.removalCheckOwed && share.removalOwed)

        let next = Task { await service.followLiveSessions(in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 3 }
        stub.release()
        _ = await next.value
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100, 25])
        #expect(try Self.amounts(sentBy: stub, at: 2, for: share) == [100])
        #expect(!share.removalCheckOwed && !share.removalOwed)
    }

    @Test
    func `A removal found while an earlier link is sent reaches a later link in full`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (firstSession, first) = try Self.journal(on: stub, in: context, now: now)
        let firstDose = DoseEntry(substance: "Caffeine", amount: 50, timestamp: now.addingTimeInterval(-1800))
        firstDose.session = firstSession
        context.insert(firstDose)
        let session = Session(startDate: now.addingTimeInterval(-7200))
        context.insert(session)
        var later: [DoseEntry] = []
        for amount in [30.0, 20, 10] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(-7200 + amount))
            dose.session = session
            context.insert(dose)
            later.append(dose)
        }
        let second = Self.link("BAECAwQFBgcICQoL", token: 3, sessionID: session.id, on: stub)
        second.createdAt = now.addingTimeInterval(-30)
        second.expiresAt = now.addingTimeInterval(7 * 86400)
        context.insert(second)
        try context.save()
        for share in [first, second] {
            let sent = stub.requests("PUT").count
            let made = Task { try await service.update(share, in: context, now: now) }
            try await Self.eventually { stub.requests("PUT").count == sent + 1 }
            stub.release()
            try await made.value
        }

        context.delete(firstDose)
        context.delete(later[2])
        try context.save()
        let pass = Task { await Self.passAfterEdit(service, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 3 }
        // The later link's session loses another dose while the first link's removal is on its way.
        context.delete(later[1])
        try context.save()
        stub.release()
        try await Self.eventually { stub.requests("PUT").count == 4 }
        stub.release()
        _ = await pass.value

        #expect(try Self.amounts(sentBy: stub, at: 2, for: first) == [100])
        #expect(try Self.amounts(sentBy: stub, at: 3, for: second) == [30])
        #expect(!second.removalOwed && !second.removalCheckOwed)
    }

    @Test
    func `A removal reaches a link that follows its session on a server this device does not use`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        // New links go to Piru's server; this one is held by `stub`.
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.autoUpdateWhileLive = true
        try context.save()

        context.delete(second)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("PUT").count == 2)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
        #expect(!share.removalOwed && !share.removalCheckOwed)
    }

    @Test
    func `An edit is looked for only in the sessions it touched`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (edited, editedDose) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = Session(startDate: now.addingTimeInterval(-7200))
        context.insert(session)
        var synced: [DoseEntry] = []
        for amount in [30.0, 20] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(-7200 + amount))
            dose.session = session
            context.insert(dose)
            synced.append(dose)
        }
        let other = Self.link("BAECAwQFBgcICQoL", token: 3, sessionID: session.id, on: stub)
        other.createdAt = now.addingTimeInterval(-30)
        other.expiresAt = now.addingTimeInterval(7 * 86400)
        context.insert(other)
        try context.save()
        try await service.update(other, in: context, now: now)

        // Sync writes through a context of its own: what it brings, or has not brought yet, is
        // no edit of this device's.
        let sync = ModelContext(container)
        let syncedDose = synced[1].id
        try sync.delete(model: DoseEntry.self, where: #Predicate { $0.id == syncedDose })
        try sync.save()
        #expect(!other.removalCheckOwed)

        // An edit here in the same session marks its link, and still takes off only what this
        // device deleted.
        synced[0].amount = 25
        context.delete(editedDose)
        try context.save()
        #expect(other.removalCheckOwed && PublicShareService.localChanges(of: other) == [synced[0].id])
        await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("PUT").count == 3)
        #expect(try Self.amounts(sentBy: stub, at: 2, for: edited) == [100])
        #expect(!other.removalCheckOwed && !other.removalOwed)
    }

    @Test
    func `A link that follows its session is never revoked for doses sync took away`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.followingService(on: stub)
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        share.autoUpdateWhileLive = true
        try context.save()
        _ = await service.followLiveSessions(in: context, now: now)
        try #require(stub.requests("PUT").count == 1)

        // Another device's copy of the session, as sync is still filling it in.
        let sync = ModelContext(container)
        let sessionID = session.id
        try sync.delete(model: DoseEntry.self, where: #Predicate { $0.session?.id == sessionID })
        try sync.save()
        session.title = "Evening"
        try context.save()
        _ = await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("DELETE").isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<PublishedShare>()) == 1)
    }

    @Test
    func `A link written without a kept snapshot takes this build's when it shows the same`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.shownSnapshot = nil
        try context.save()

        _ = await service.followLiveSessions(in: context, now: now)
        #expect(PublicShareShown(stored: share.shownSnapshot)?.doseIDs.count == 2)

        context.delete(second)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
    }

    @Test
    func `A link written without a kept snapshot that shows something else is left as it is`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.shownSnapshot = nil
        second.amount = 75
        try context.save()

        _ = await service.followLiveSessions(in: context, now: now)
        #expect(share.shownSnapshot == nil)
        context.delete(second)
        try context.save()
        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)
    }

    @Test
    func `A snapshot link left with none of the doses it showed is deleted`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = try #require(second.session)
        let added = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        added.session = session
        context.insert(added)
        for dose in session.orderedDoses where dose !== added {
            context.delete(dose)
        }
        try context.save()

        await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("PUT").count == 1)
        #expect(stub.requests("DELETE").count == 1)
        #expect(service.link(for: share.sessionID, in: context) == nil)
    }

    /// The relay a test service reads, changed between calls.
    private final class ChoiceBox {
        var choice: SyncServerChoice?
        init(_ choice: SyncServerChoice?) { self.choice = choice }
    }

    /// Starts `call`, waits for its PUT to reach `stub`, switches auto-update off, then lets the
    /// server answer.
    private static func stopWhileSending(
        _ share: PublishedShare, on stub: ShareServerStub, service: PublicShareService, in context: ModelContext,
        _ call: @escaping @MainActor () async throws -> Void,
    ) async throws {
        let sending = Task { try await call() }
        try await eventually { stub.requests("PUT").count == 1 }
        try service.stopAutoUpdate(share, in: context)
        stub.release()
        try await sending.value
    }

    @Test
    func `Auto-update switched off during Update Link stays off`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        share.autoUpdateWhileLive = true
        try context.save()
        let service = Self.service()
        try await Self.stopWhileSending(share, on: stub, service: service, in: context) {
            try await service.update(share, in: context)
        }
        #expect(!share.autoUpdateWhileLive)
        #expect(share.contentDigest != nil)
    }

    @Test
    func `Auto-update switched off while it was being switched on stays off`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = Self.service()
        try await Self.stopWhileSending(share, on: stub, service: service, in: context) {
            try await service.startAutoUpdate(share, in: context)
        }
        #expect(!share.autoUpdateWhileLive)
    }

    @Test
    func `Only switching auto-update on makes a link follow its session`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = Self.service()
        var options = PublicSessionSnapshotBuilder.Options(share)
        options.autoUpdate = true
        try await service.update(share, options: options, in: context)
        #expect(!share.autoUpdateWhileLive)
        try await service.startAutoUpdate(share, in: context)
        #expect(share.autoUpdateWhileLive)
        #expect(stub.requests("PUT").count == 2)
    }

    @Test
    func `A link in the decoy's journal is neither updated nor deleted`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let fixture = try LensFixture()
        _ = try fixture.directory.addDecoyProfile()
        try fixture.show(.decoy)
        let context = try #require(fixture.directory.openedActiveContainer?.mainContext)
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        share.autoUpdateWhileLive = true
        try context.save()
        #expect(PublicShareAutoUpdater.shownJournal(in: fixture.directory) == nil)
        let directory = fixture.directory
        let service = Self.followingService(on: stub, lens: { directory.lens })
        let pass = await service.followLiveSessions(in: context, now: .now)
        #expect(!pass.isFollowing)
        await #expect(throws: PublicShareFailure.notOffered) { try await service.update(share, in: context) }
        await #expect(throws: PublicShareFailure.notOffered) { try await service.startAutoUpdate(share, in: context) }
        #expect(stub.requests.isEmpty)
        #expect(share.state == .live)
        #expect(share.autoUpdateWhileLive)
    }

    @Test
    func `A deletion asked for in the real journal waits while the decoy shows`() async throws {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let shown = LensBox(.decoy)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: InMemorySecretStorage()), choice: { .piru }, settings: Self.settings(),
            lens: { shown.lens },
        )
        let revoked = await service.revoke(share, in: context)
        #expect(!revoked)
        await service.sweep(in: context)
        #expect(stub.requests.isEmpty)
        #expect(share.state == .revoking)

        shown.lens = .real
        await service.sweep(in: context)
        #expect(stub.requests("DELETE").count == 1)
        #expect(try context.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }

    /// The lens a test service reads, changed between calls.
    private final class LensBox {
        var lens: JournalLens
        init(_ lens: JournalLens) { self.lens = lens }
    }

    @Test
    func `A device that does not know its relay sends nothing`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: InMemorySecretStorage()), choice: { nil }, settings: Self.settings(), lens: { .real },
        )
        await #expect(throws: PublicShareFailure.noServer(.unknown)) { try await service.update(share, in: context) }
        let revoked = await service.revoke(share, in: context)
        #expect(!revoked)
        #expect(stub.requests.isEmpty)
        // The link is marked for deletion and waits for a device that may ask.
        #expect(share.state == .revoking)
    }

    @Test
    func `A revoked link's row goes once the server answers that the share is gone`() async throws {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [ShareServerStub.refusal(404, "not found")]])
        let container = try Self.container()
        let context = container.mainContext
        let (session, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = Self.service()
        let revoked = await service.revoke(share, in: context)
        #expect(revoked)
        #expect(try context.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
        #expect(service.link(for: session.id, in: context) == nil)
        #expect(stub.requests("DELETE").count == 1)
    }

    @Test
    func `A link deleted while its upload is in flight is deleted once the upload answers`() async throws {
        let stub = ShareServerStub(
            ["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]],
            holding: ["PUT /api/s/{id}"],
        )
        let container = try Self.container()
        let context = container.mainContext
        let (session, share) = try Self.journal(on: stub, in: context, now: .now)
        let service = Self.service()
        let sending = Task { try await service.update(share, in: context) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        // The upload holds the row, so the sweep Delete Link starts skips it.
        let revoked = await service.revoke(share, in: context)
        #expect(!revoked)
        #expect(stub.requests("DELETE").isEmpty)

        stub.release()
        try await sending.value
        try await Self.eventually { stub.requests("DELETE").count == 1 }
        try await Self.eventually { (try? context.fetchCount(FetchDescriptor<PublishedShare>())) == 0 }
        #expect(service.link(for: session.id, in: context) == nil)
    }

    @Test
    func `A deletion owed while the Keychain cannot be read never replaces those already owed`() {
        let storage = InMemorySecretStorage()
        let owed = PublicShareOwedRevocations(storage: storage)
        let first = PublicShareOwedRevocations.Entry(host: "piruapp.com", shareID: "AAECAwQFBgcICQoL", manageToken: Data(repeating: 1, count: 32))
        let second = PublicShareOwedRevocations.Entry(host: "piruapp.com", shareID: "BBECAwQFBgcICQoL", manageToken: Data(repeating: 2, count: 32))
        #expect(owed.add([first]).isEmpty)

        storage.setDeviceLocked(true)
        #expect(owed.add([second]) == [second])
        owed.settle(first)
        storage.setDeviceLocked(false)
        #expect(owed.entries() == [first])

        #expect(owed.add([second, first]).isEmpty)
        #expect(owed.entries() == [first, second])
        owed.settle(first)
        #expect(owed.entries() == [second])
        owed.settle(second)
        #expect(storage.stored == nil)
    }

    @Test
    func `The deletions owed past the most kept are given back, earliest first`() {
        let owed = PublicShareOwedRevocations(storage: InMemorySecretStorage())
        let entries = (0 ... PublicShareOwedRevocations.maxCount).map { index in
            PublicShareOwedRevocations.Entry(host: "piruapp.com", shareID: "share-\(index)", manageToken: Data(repeating: 1, count: 32))
        }
        #expect(owed.add(Array(entries.dropLast())).isEmpty)
        #expect(owed.add([entries[PublicShareOwedRevocations.maxCount]]) == [entries[0]])
        #expect(owed.entries() == Array(entries.dropFirst()))
    }

    @Test
    func `A journal deleted while its links cannot be recorded asks their servers at once and counts them until they answer`() async throws {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        _ = try Self.journal(on: stub, in: context, now: .now)
        let storage = InMemorySecretStorage()
        storage.setDeviceLocked(true)
        let service = Self.service(.init(storage: storage))

        #expect(service.journalWillBeDeleted(in: context) == 1)
        #expect(service.unrevokedLinkCount == 1)
        try await Self.eventually { service.unrevokedLinkCount == 0 }
        #expect(stub.requests("DELETE").count == 1)
        #expect(storage.stored == nil)
    }

    @Test
    func `A journal deleted while no server can be asked counts its links as still up`() async throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        _ = try Self.journal(on: stub, in: context, now: .now)
        let storage = InMemorySecretStorage()
        let service = Self.offlineService(storage)

        #expect(service.journalWillBeDeleted(in: context) == 0)
        await service.askOwed(waitingAtMost: .seconds(1))
        #expect(service.unrevokedLinkCount == 1)
        #expect(!service.holdsUnrecordedLinks)
        #expect(PublicLinksStillUp.notice(service: service) != nil)
        #expect(stub.requests.isEmpty)
    }

    @Test
    func `While the decoy shows, no link of the real journal is counted or asked for`() async {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]])
        let storage = InMemorySecretStorage()
        PublicShareOwedRevocations(storage: storage).add([
            .init(host: stub.server.name, shareID: "AAECAwQFBgcICQoL", manageToken: Data(repeating: 2, count: 32)),
        ])
        let shown = LensBox(.decoy)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: storage), choice: { .piru }, settings: Self.settings(),
            lens: { shown.lens },
        )
        await service.askOwed(waitingAtMost: .seconds(1))
        #expect(service.unrevokedLinkCount == 0)
        #expect(PublicLinksStillUp.notice(service: service) == nil)
        #expect(stub.requests.isEmpty)

        shown.lens = .real
        #expect(service.unrevokedLinkCount == 1)
    }

    @Test
    func `Asking for owed deletions stops waiting at its limit when a server never answers`() async throws {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]], holding: ["DELETE /api/s/{id}"])
        let storage = InMemorySecretStorage()
        PublicShareOwedRevocations(storage: storage).add([
            .init(host: stub.server.name, shareID: "AAECAwQFBgcICQoL", manageToken: Data(repeating: 2, count: 32)),
        ])
        let service = Self.service(.init(storage: storage))
        let start = ContinuousClock.now
        await service.askOwed(waitingAtMost: .milliseconds(300))
        let waited = ContinuousClock.now - start
        #expect(waited >= .milliseconds(300) && waited < .seconds(3))
        #expect(stub.requests("DELETE").count == 1)
        #expect(service.unrevokedLinkCount == 1)

        // The deletion goes on after the wait, and lands once the server answers.
        stub.release()
        try await Self.eventually { service.unrevokedLinkCount == 0 }
    }

    @Test
    func `A link that was being revoked stays revoked when a backup that knew it live replaces the journal`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let backup = try #require(try DataExportImport.publishedShareRecords(in: context))
        share.state = .revoking
        share.autoUpdateWhileLive = false
        try context.save()

        let storage = InMemorySecretStorage()
        let settings = Self.settings()
        PublicShareHost.save(stub.server, settings: settings)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: storage), choice: { nil }, settings: settings, lens: { .real },
        )
        let held = service.linksHeld(in: context)
        let shareID = share.shareID
        #expect(held.revoking == [shareID])
        context.delete(share)
        try context.save()
        try Self.restore(backup, policy: service.restorePolicy(), in: context)
        service.journalReplaced(holding: held, in: context)

        let restored = try #require(try context.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(restored.state == .revoking)
        #expect(!restored.autoUpdateWhileLive)
        #expect(PublicShareOwedRevocations(storage: storage).entries().map(\.shareID) == [shareID])
    }

    @Test
    func `A restored link keeps what its server shows, and is compared with the restored session`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        share.shownSnapshot = Data("before the removal".utf8)
        share.contentDigest = Data("digest before".utf8)
        try context.save()
        let backup = try #require(try DataExportImport.publishedShareRecords(in: context))
        // A removal went out after the backup was made.
        share.shownSnapshot = Data("after the removal".utf8)
        share.contentDigest = Data("digest after".utf8)
        try context.save()

        let settings = Self.settings()
        PublicShareHost.save(stub.server, settings: settings)
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: InMemorySecretStorage()), choice: { nil }, settings: settings,
            lens: { .real },
        )
        let held = service.linksHeld(in: context)
        context.delete(share)
        try context.save()
        try Self.restore(backup, policy: service.restorePolicy(), in: context)
        service.journalReplaced(holding: held, in: context)

        let restored = try #require(try context.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(restored.shownSnapshot == Data("after the removal".utf8))
        #expect(restored.contentDigest == Data("digest after".utf8))
        #expect(restored.removalCheckOwed)
    }

    @Test
    func `A saved copy restored keeps what each link's server shows`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        let (session, share) = try Self.journal(on: stub, in: context, now: .now)
        share.shownSnapshot = Data("after the removal".utf8)
        share.contentDigest = Data("digest after".utf8)
        try context.save()
        let (copy, canonical) = try Self.savedCopy {
            let old = Self.link(share.shareID, token: 2, sessionID: session.id, on: stub)
            old.shownSnapshot = Data("before the removal".utf8)
            old.contentDigest = Data("digest before".utf8)
            return [old]
        }

        try Self.offlineService(InMemorySecretStorage()).restoreSavedCopy(at: copy, replacing: context) {
            try StoreRecovery.restore(from: copy, to: canonical)
        }

        let restored = try ModelContainer(for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: canonical))
        let row = try #require(try restored.mainContext.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(row.shownSnapshot == Data("after the removal".utf8))
        #expect(row.contentDigest == Data("digest after".utf8))
        #expect(row.removalCheckOwed)
    }

    @Test
    func `A saved copy restored never turns back on an auto-update the owner turned off`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        #expect(!share.autoUpdateWhileLive)
        // The copy was taken while the link followed its session.
        let folder = FileManager.default.temporaryDirectory.appending(path: "share-copy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "default.store.before-1")
        let canonical = folder.appending(path: "default.store")
        try autoreleasepool {
            let saved = try ModelContainer(
                for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: copy, allowsSave: true),
            )
            let copied = Session(id: session.id, startDate: session.startDate)
            saved.mainContext.insert(copied)
            let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-3600))
            dose.session = copied
            saved.mainContext.insert(dose)
            let row = Self.link(share.shareID, token: 2, sessionID: session.id, on: stub)
            row.autoUpdateWhileLive = true
            row.includeNotes = true
            row.expiresAt = now.addingTimeInterval(7 * 86400)
            saved.mainContext.insert(row)
            try saved.mainContext.save()
        }

        let service = Self.followingService(on: stub)
        try service.restoreSavedCopy(at: copy, replacing: context) {
            try StoreRecovery.restore(from: copy, to: canonical)
        }
        let restored = try ModelContainer(
            for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: canonical, allowsSave: true),
        )
        let row = try #require(try restored.mainContext.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(!row.autoUpdateWhileLive && !row.includeNotes)
        _ = await service.followLiveSessions(in: restored.mainContext, now: now)
        #expect(stub.requests("PUT").isEmpty)
    }

    @Test
    func `A restored link stops following its session, so a dose deleted since the backup never goes up`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.followingService(on: stub)
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        share.autoUpdateWhileLive = true
        try context.save()
        let backup = try #require(try DataExportImport.publishedShareRecords(in: context))
        let held = service.linksHeld(in: context)

        // The restored journal still holds a dose the owner deleted after the backup was made.
        context.delete(share)
        let deleted = DoseEntry(substance: "Caffeine", amount: 50, timestamp: now.addingTimeInterval(-1800))
        deleted.session = session
        context.insert(deleted)
        try context.save()
        try Self.restore(backup, policy: service.restorePolicy(), in: context)
        service.journalReplaced(holding: held, in: context)

        let restored = try #require(try context.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(!restored.autoUpdateWhileLive)
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(stub.requests("PUT").isEmpty)
    }

    @Test
    func `A dose deleted while a page that shows it is on its way is named for the page stored`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.followingService(on: stub)
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        share.autoUpdateWhileLive = true
        let added = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        added.session = session
        context.insert(added)
        try context.save()
        let addedID = added.id

        let pass = Task { await service.followLiveSessions(in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        // The stored page does not show it yet; the page on its way does.
        context.delete(added)
        try context.save()
        stub.release()
        #expect(await pass.value.passAgain)

        #expect(PublicShareShown(stored: share.shownSnapshot)?.doseIDs.contains(addedID) == true)
        #expect(PublicShareService.localChanges(of: share).contains(addedID))
        #expect(share.removalCheckOwed)
    }

    @Test
    func `A dose deleted while a link is created leaves it on the next pass`() async throws {
        let stub = ShareServerStub(
            [
                "GET /api/s/challenge": [ShareServerStub.challenge()],
                "PUT /api/s/{id}": [(201, Data(), [:]), (200, Data(), [:])],
            ],
            holding: ["PUT /api/s/{id}"],
        )
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.followingService(on: stub)
        var found = 0
        service.removalFound = { found += 1 }
        let session = Session(startDate: now.addingTimeInterval(-3600))
        context.insert(session)
        var doses: [DoseEntry] = []
        for (offset, amount) in [(-3600.0, 100.0), (-1800, 50)] {
            let dose = DoseEntry(substance: "Caffeine", amount: amount, timestamp: now.addingTimeInterval(offset))
            dose.session = session
            context.insert(dose)
            doses.append(dose)
        }
        try context.save()
        let deletedID = doses[1].id

        let made = Task { _ = try await service.publish(session: session, options: .init(), in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        context.delete(doses[1])
        try context.save()
        stub.release()
        try await made.value
        let share = try #require(try context.fetch(FetchDescriptor<PublishedShare>()).first)

        #expect(share.removalCheckOwed && PublicShareService.localChanges(of: share) == [deletedID])
        #expect(found == 1)
        let pass = Task { await service.followLiveSessions(in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 2 }
        stub.release()
        _ = await pass.value
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [100])
    }

    @Test
    func `Deletions split between two devices take doses off a link, then revoke it`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let first = try #require(second.session?.orderedDoses.first { $0 !== second })
        let firstID = first.id

        // Deleted on a device that has no row for the link: here it is only a missing record
        // until sync's tombstone for it arrives.
        let sync = ModelContext(container)
        try sync.delete(model: DoseEntry.self, where: #Predicate { $0.id == firstID })
        try sync.save()
        #expect(!share.removalCheckOwed)
        service.syncDeleted([firstID], in: container)
        #expect(share.removalCheckOwed && PublicShareService.localChanges(of: share) == [firstID])
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(try Self.amounts(sentBy: stub, at: 1, for: share) == [50])

        // The last dose goes here.
        context.delete(second)
        try context.save()
        _ = await Self.passAfterEdit(service, in: context, now: now)
        #expect(stub.requests("DELETE").count == 1)
    }

    @Test
    func `A dose deleted through the shared delete path marks a link from a journal only opened`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: Self.service(), in: context, now: now)
        let secondID = second.id

        // A launch in the background, for the watch: the journal opened, nothing else followed.
        let opened = Self.service()
        opened.watch(context)
        SessionEditingService.shared.delete(second, in: context)

        #expect(share.removalCheckOwed && PublicShareService.localChanges(of: share) == [secondID])
        #expect(!context.hasChanges)
    }

    @Test
    func `A page sent with no answer counts as public until a send is confirmed`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:]), (500, Data(), [:]), (200, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let session = try #require(second.session)
        let added = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        added.session = session
        context.insert(added)
        try context.save()
        let addedID = added.id

        // The server may hold this page; the stored one does not show the dose it added.
        await #expect(throws: PublicShareFailure.server(.refused(status: 500))) {
            try await service.update(share, in: context, now: now)
        }
        #expect(PublicShareService.attempted(of: share).contains(addedID))
        #expect(share.contentDigest == nil)

        context.delete(added)
        try context.save()
        _ = await Self.passAfterEdit(service, in: context, now: now)

        #expect(stub.requests("PUT").count == 3)
        #expect(try Self.amounts(sentBy: stub, at: 2, for: share) == [100, 50])
        #expect(PublicShareService.attempted(of: share).isEmpty)
        #expect(!share.removalCheckOwed && !share.removalOwed)
    }

    @Test
    func `A page synced while another is sent keeps a dose deleted from the one sent`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        let second = DoseEntry(substance: "Caffeine", amount: 50, timestamp: now.addingTimeInterval(-1800))
        second.session = session
        context.insert(second)
        try context.save()
        let made = Task { try await service.update(share, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        stub.release()
        try await made.value
        let secondID = second.id
        let stored = try #require(PublicShareShown(stored: share.shownSnapshot))
        var less = PublicShareShown.Removal()
        less.doses = [secondID]
        let theirs = try #require(stored.removing(less)).stored()

        // A last, snapshot upload is on its way when another device's page arrives by sync
        // and a dose the upload shows is deleted here.
        let sending = Task { try await service.update(share, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 2 }
        share.shownSnapshot = theirs
        try context.save()
        context.delete(second)
        try context.save()
        stub.release()
        try await sending.value

        #expect(PublicShareService.localChanges(of: share).contains(secondID))
        #expect(PublicShareService.attempted(of: share).contains(secondID))
        #expect(share.removalCheckOwed && share.contentDigest == nil)
        let pass = Task { await service.followLiveSessions(in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 3 }
        stub.release()
        _ = await pass.value
        #expect(try Self.amounts(sentBy: stub, at: 2, for: share) == [100])
    }

    @Test
    func `A link with no page to subtract from is deleted once its session changes here`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.shownSnapshot = nil
        share.contentDigest = nil
        share.localChanges = try JSONEncoder().encode([second.id])
        share.removalCheckOwed = true
        try context.save()

        _ = await service.followLiveSessions(in: context, now: now)

        #expect(stub.requests("DELETE").count == 1)
        #expect(try context.fetch(FetchDescriptor<PublishedShare>()).allSatisfy { $0.state == .revoking })
    }

    @Test
    func `A deletion sync brings to a link with no page to subtract from deletes the link`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.shownSnapshot = nil
        share.contentDigest = nil
        try context.save()

        service.syncDeleted([second.id], in: container)
        #expect(share.removalCheckOwed)
        _ = await service.followLiveSessions(in: context, now: now)

        #expect(stub.requests("DELETE").count == 1)
    }

    @Test
    func `A link a pass deletes is saved as deleting before the server is asked`() async throws {
        let stub = ShareServerStub(
            ["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]],
            holding: ["DELETE /api/s/{id}"],
        )
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, second) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        share.shownSnapshot = nil
        share.contentDigest = nil
        share.localChanges = try JSONEncoder().encode([second.id])
        share.removalCheckOwed = true
        try context.save()

        let pass = Task { await service.followLiveSessions(in: context, now: now) }
        try await Self.eventually { stub.requests("DELETE").count == 1 }
        #expect(share.state == .revoking && !share.removalCheckOwed && !context.hasChanges)
        stub.release()
        _ = await pass.value
    }

    @Test
    func `A session deleted on another device revokes its link, and a session not here yet waits`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])], "DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (share, _) = try await Self.snapshotOfTwo(on: stub, service: service, in: context, now: now)
        let sessionID = share.sessionID

        // The session is missing with no tombstone: it may be one sync has not brought yet.
        let sync = ModelContext(container)
        try sync.delete(model: DoseEntry.self, where: #Predicate { $0.session?.id == sessionID })
        try sync.delete(model: Session.self, where: #Predicate { $0.id == sessionID })
        try sync.save()
        share.removalCheckOwed = true
        try context.save()
        _ = await service.followLiveSessions(in: context, now: now)
        #expect(share.state == .live && share.removalCheckOwed)

        // Its tombstone arrives.
        service.syncDeleted([], sessions: [sessionID], in: container)
        #expect(share.state == .revoking && !share.autoUpdateWhileLive)
    }

    @Test
    func `A tombstone that arrives while a page is sent is kept for the page sent`() async throws {
        let stub = ShareServerStub(["PUT /api/s/{id}": [(200, Data(), [:])]], holding: ["PUT /api/s/{id}"])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let service = Self.service()
        let (session, share) = try Self.journal(on: stub, in: context, now: now)
        let made = Task { try await service.update(share, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 1 }
        stub.release()
        try await made.value
        let added = DoseEntry(substance: "Theanine", amount: 200, timestamp: now.addingTimeInterval(-900))
        added.session = session
        context.insert(added)
        try context.save()
        let addedID = added.id

        // Only the page on its way shows the dose another device deleted.
        let sending = Task { try await service.update(share, in: context, now: now) }
        try await Self.eventually { stub.requests("PUT").count == 2 }
        service.syncDeleted([addedID], in: container)
        stub.release()
        try await sending.value

        #expect(PublicShareService.localChanges(of: share).contains(addedID))
        #expect(share.removalCheckOwed)
    }

    @Test
    func `The ledger names the tombstoned records among those asked for, of the types asked for`() {
        let stamp = HybridTimestamp(millis: 1_800_000_000_000, counter: 0, device: SyncDeviceID())
        let (deletedDose, liveDose, deletedSession) = (UUID(), UUID(), UUID())
        let ledger = SyncLedger(records: [
            SyncRecordKey(type: DoseEntry.syncType, id: deletedDose): SyncLedger.Entry(deleted: stamp),
            SyncRecordKey(type: DoseEntry.syncType, id: liveDose): SyncLedger.Entry(created: stamp),
            SyncRecordKey(type: Session.syncType, id: deletedSession): SyncLedger.Entry(deleted: stamp),
        ])
        let asked = [deletedDose, liveDose, deletedSession, UUID()]
        #expect(ledger.gone(asked, of: [DoseEntry.syncType, SessionNote.syncType]) == [deletedDose])
        #expect(ledger.gone(asked, of: [Session.syncType]) == [deletedSession])
    }

    /// A link to `sessionID` on `stub` with its own id and token.
    private static func link(_ shareID: String, token: UInt8, sessionID: UUID, on stub: ShareServerStub) -> PublishedShare {
        PublishedShare(
            sessionID: sessionID, shareID: shareID, host: stub.server.name, keyData: Data(repeating: 1, count: 32),
            manageTokenData: Data(repeating: token, count: 32),
        )
    }

    /// A saved copy holding `rows`, and where a restore puts it.
    private static func savedCopy(holding rows: () -> [PublishedShare]) throws -> (copy: URL, canonical: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "share-copy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "default.store.before-1")
        try store(at: copy, holding: rows)
        return (copy, folder.appending(path: "default.store"))
    }

    /// Writes a store at `url` holding `rows`, and closes it before returning, so nothing has
    /// it open when a restore moves its files.
    private static func store(at url: URL, holding rows: () -> [PublishedShare]) throws {
        try autoreleasepool {
            let saved = try ModelContainer(for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: url, allowsSave: true))
            for row in rows() {
                saved.mainContext.insert(row)
            }
            try saved.mainContext.save()
        }
    }

    /// The journal a failed restore is asked to replace: its store at `canonical`, closed, and an
    /// open copy of its rows to read the links from. SQLite refuses a store whose files were
    /// moved while this process had it open, so the store itself is never open while a
    /// restore moves it.
    private static func closedJournal(at canonical: URL, on stub: ShareServerStub) throws -> ModelContainer {
        let sessionID = UUID()
        let rows = {
            let revoking = Self.link("FAECAwQFBgcICQoL", token: 7, sessionID: sessionID, on: stub)
            revoking.state = .revoking
            return [revoking, Self.link("GAECAwQFBgcICQoL", token: 8, sessionID: sessionID, on: stub)]
        }
        try store(at: canonical, holding: rows)
        let open = try container()
        for row in rows() {
            open.mainContext.insert(row)
        }
        try open.mainContext.save()
        return open
    }

    /// The links the store at `url` holds, by share id.
    private static func states(at url: URL) throws -> [String: PublishedShare.State] {
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: url))
        let rows = try container.mainContext.fetch(FetchDescriptor<PublishedShare>())
        #expect(rows.allSatisfy { !$0.autoUpdateWhileLive })
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.shareID, $0.state) })
    }

    private static func offlineService(_ storage: InMemorySecretStorage) -> PublicShareService {
        PublicShareService(
            session: RelayStub.session(), owed: .init(storage: storage), choice: { nil }, settings: settings(), lens: { .real },
        )
    }

    @Test
    func `Restoring a saved copy owes the links made after it and keeps revoking those being revoked`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        let (session, kept) = try Self.journal(on: stub, in: context, now: .now)
        // The copy was taken while the first two links were up.
        let (copy, canonical) = try Self.savedCopy {
            [Self.link(kept.shareID, token: 2, sessionID: session.id, on: stub), Self.link("BAECAwQFBgcICQoL", token: 3, sessionID: session.id, on: stub)]
        }
        // Since then the second was deleted while offline, and a third was made.
        let revoking = Self.link("BAECAwQFBgcICQoL", token: 3, sessionID: session.id, on: stub)
        revoking.state = .revoking
        context.insert(revoking)
        let newer = Self.link("CAECAwQFBgcICQoL", token: 4, sessionID: session.id, on: stub)
        context.insert(newer)
        try context.save()

        let storage = InMemorySecretStorage()
        let service = Self.offlineService(storage)
        let missed = try service.restoreSavedCopy(at: copy, replacing: context) {
            try StoreRecovery.restore(from: copy, to: canonical)
        }

        #expect(missed == 0)
        #expect(Set(PublicShareOwedRevocations(storage: storage).entries().map(\.shareID)) == [revoking.shareID, newer.shareID])
        #expect(try Self.states(at: canonical) == [kept.shareID: .live, revoking.shareID: .revoking])
    }

    @Test
    func `A saved copy never brings back live a link whose deletion is already owed`() throws {
        let stub = ShareServerStub([:])
        let sessionID = UUID()
        let (copy, canonical) = try Self.savedCopy {
            [Self.link("DAECAwQFBgcICQoL", token: 5, sessionID: sessionID, on: stub)]
        }
        let storage = InMemorySecretStorage()
        PublicShareOwedRevocations(storage: storage).add([
            .init(host: stub.server.name, shareID: "DAECAwQFBgcICQoL", manageToken: Data(repeating: 5, count: 32)),
        ])
        // The journal in place holds no link at all.
        let container = try Self.container()
        try Self.offlineService(storage).restoreSavedCopy(at: copy, replacing: container.mainContext) {
            try StoreRecovery.restore(from: copy, to: canonical)
        }
        #expect(try Self.states(at: canonical) == ["DAECAwQFBgcICQoL": .revoking])
    }

    @Test
    func `A saved copy restored while the Keychain is locked counts the deletions it could not record`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        _ = try Self.journal(on: stub, in: context, now: .now)
        let (copy, canonical) = try Self.savedCopy { [] }
        let storage = InMemorySecretStorage()
        storage.setDeviceLocked(true)
        let service = Self.offlineService(storage)

        let missed = try service.restoreSavedCopy(at: copy, replacing: context) {
            try StoreRecovery.restore(from: copy, to: canonical)
        }
        #expect(missed == 1)
        #expect(service.unrevokedLinkCount == 1)
        #expect(service.holdsUnrecordedLinks)
    }

    @Test
    func `A saved copy whose restore fails owes nothing it did not owe before`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        _ = try Self.journal(on: stub, in: context, now: .now)
        let (copy, _) = try Self.savedCopy { [] }
        let storage = InMemorySecretStorage()
        let earlier = PublicShareOwedRevocations.Entry(host: stub.server.name, shareID: "EAECAwQFBgcICQoL", manageToken: Data(repeating: 6, count: 32))
        PublicShareOwedRevocations(storage: storage).add([earlier])
        let service = Self.offlineService(storage)

        struct Refused: Error {}
        #expect(throws: Refused.self) {
            try service.restoreSavedCopy(at: copy, replacing: context) { throw Refused() }
        }
        #expect(PublicShareOwedRevocations(storage: storage).entries() == [earlier])
        #expect(service.unrevokedLinkCount == 1)
        #expect(!service.holdsUnrecordedLinks)
    }

    @Test
    func `A saved copy that cannot be moved in puts the journal back and keeps the deletions asked for`() throws {
        let stub = ShareServerStub([:])
        let (copy, canonical) = try Self.savedCopy { [] }
        let journal = try Self.closedJournal(at: canonical, on: stub)
        let storage = InMemorySecretStorage()
        let service = Self.offlineService(storage)

        struct Refused: Error {}
        #expect(throws: Refused.self) {
            try service.restoreSavedCopy(at: copy, replacing: journal.mainContext) {
                // The journal moves aside; nothing moves into its slot.
                try StoreRecovery.restore(from: copy, to: canonical) { source, destination in
                    guard source.deletingLastPathComponent().path == canonical.deletingLastPathComponent().path else { throw Refused() }
                    try FileManager.default.moveItem(at: source, to: destination)
                }
            }
        }
        // The journal is back in its slot, and nothing was left beside it.
        #expect(try Self.states(at: canonical) == ["FAECAwQFBgcICQoL": .revoking, "GAECAwQFBgcICQoL": .live])
        let folder = try FileManager.default.contentsOfDirectory(atPath: canonical.deletingLastPathComponent().path)
        #expect(!folder.contains { StoreRecovery.sidecarReason($0) == "before-manual-restore" })
        #expect(PublicShareOwedRevocations(storage: storage).entries().map(\.shareID) == ["FAECAwQFBgcICQoL"])
    }

    @Test
    func `A saved copy whose journal cannot be put back keeps every deletion owed`() throws {
        let stub = ShareServerStub([:])
        let (copy, canonical) = try Self.savedCopy { [] }
        let journal = try Self.closedJournal(at: canonical, on: stub)
        let storage = InMemorySecretStorage()
        let service = Self.offlineService(storage)

        struct Refused: Error {}
        // The journal moves aside; neither the copy nor the journal moves back into its slot.
        #expect(throws: StoreRecovery.RestoreLeftStoreAside.self) {
            try service.restoreSavedCopy(at: copy, replacing: journal.mainContext) {
                try StoreRecovery.restore(from: copy, to: canonical) { source, destination in
                    guard source.deletingLastPathComponent().path == canonical.deletingLastPathComponent().path,
                          !source.lastPathComponent.contains(".before-manual-restore-")
                    else { throw Refused() }
                    try FileManager.default.moveItem(at: source, to: destination)
                }
            }
        }
        #expect(Set(PublicShareOwedRevocations(storage: storage).entries().map(\.shareID)) == ["FAECAwQFBgcICQoL", "GAECAwQFBgcICQoL"])
    }

    @Test
    func `A restore never brings back a link whose deletion is owed`() throws {
        let stub = ShareServerStub([:])
        let container = try Self.container()
        let context = container.mainContext
        let (_, share) = try Self.journal(on: stub, in: context, now: .now)
        let backup = try #require(try DataExportImport.publishedShareRecords(in: context))
        let entry = PublicShareOwedRevocations.Entry(host: stub.server.name, shareID: share.shareID, manageToken: share.manageTokenData)
        context.delete(share)
        try context.save()

        let owed = PublicShareOwedRevocations(storage: InMemorySecretStorage())
        owed.add([entry])
        let settings = Self.settings()
        PublicShareHost.save(stub.server, settings: settings)
        let service = PublicShareService(session: RelayStub.session(), owed: owed, choice: { nil }, settings: settings, lens: { .real })
        try Self.restore(backup, policy: service.restorePolicy(), in: context)
        #expect(try context.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }

    @Test
    func `A link made after the restore, or a second live link for a session, is not kept and its deletion is owed`() async throws {
        let stub = ShareServerStub(["DELETE /api/s/{id}": [(204, Data(), [:])]])
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let (_, share) = try Self.journal(on: stub, in: context, now: now)
        var replaced = try #require(try DataExportImport.publishedShareRecords(in: context)?.first)
        replaced.id = UUID()
        replaced.shareID = "DAECAwQFBgcICQoL"
        replaced.manageToken = Data(repeating: 4, count: 32)
        var future = replaced
        future.id = UUID()
        future.sessionID = UUID()
        future.shareID = "EAECAwQFBgcICQoL"
        future.manageToken = Data(repeating: 5, count: 32)
        future.createdAt = now.addingTimeInterval(365 * 86400).msSince1970
        // A link already being revoked holds no live place, so it is restored to finish its deletion.
        var revoking = replaced
        revoking.id = UUID()
        revoking.shareID = "FAECAwQFBgcICQoL"
        revoking.state = PublishedShare.State.revoking.rawValue

        let storage = InMemorySecretStorage()
        let settings = Self.settings()
        PublicShareHost.save(stub.server, settings: settings)
        // Requests leave only a device that knows its relay; a deletion is asked of the link's own server.
        let service = PublicShareService(
            session: RelayStub.session(), owed: .init(storage: storage), choice: { .piru }, settings: settings, lens: { .real },
        )
        try Self.restore([replaced, future, revoking], policy: service.restorePolicy(now: now), in: context)

        #expect(try Set(context.fetch(FetchDescriptor<PublishedShare>()).map(\.shareID)) == [share.shareID, revoking.shareID])
        let entries = [replaced, future].map {
            PublicShareOwedRevocations.Entry(host: stub.server.name, shareID: $0.shareID, manageToken: $0.manageToken)
        }
        #expect(Set(PublicShareOwedRevocations(storage: storage).entries()) == Set(entries))
        try await Self.eventually { Set(stub.requests("DELETE").map(\.shareID)) == Set(entries.map(\.shareID)) }
        try await Self.eventually { PublicShareOwedRevocations(storage: storage).entries().isEmpty }
    }

    /// Restores `links` into `context` as a sealed backup's restore takes them.
    private static func restore(_ links: [PiruPublishedShareData], policy: PublicShareRestorePolicy, in context: ModelContext) throws {
        var file = try JSONDecoder().decode(PiruFile.self, from: Data(#"{"piruExportVersion":1}"#.utf8))
        file.publishedShares = links
        try DataExportImport.importNativeRecords(file, context: context, links: policy)
        try context.save()
    }

    /// What ``eventually(_:)`` throws when its condition never holds.
    private struct TimedOut: Error {}

    private static func eventually(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < end else { throw TimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
