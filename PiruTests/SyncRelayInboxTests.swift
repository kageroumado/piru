import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// One device on the fake relay: its journal store, sync state, engine and relay transport.
private final class RelayPhone {
    let identity: SyncIdentity
    let container: ModelContainer
    let engine: SyncEngine
    var transport: SyncRelayTransport

    init(identity: SyncIdentity, journal: UUID, membership: SyncMembership, relay: FakeRelay) throws {
        self.identity = identity
        container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        engine = try SyncEngine(
            container: container, state: SyncStateStore(url: nil), codec: identity.codec,
            membership: membership, journal: journal, device: identity.device,
        )
        transport = SyncRelayTransport(base: relay.base, identity: identity, membership: membership)
        transport.session = RelayStub.session()
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
    }

    var mailbox: String {
        transport.mailbox
    }

    func setMembership(_ membership: SyncMembership) {
        engine.membership = membership
        let held = transport.held, clockOffset = transport.clockOffset
        transport = SyncRelayTransport(base: transport.base, identity: identity, membership: membership)
        transport.session = RelayStub.session()
        transport.held = held
        transport.clockOffset = clockOffset
    }

    /// The coordinator's pass: capture, send the outbox, take the inbox and answer it.
    func pass(now: Int64) async throws {
        try engine.captureLocalChanges(now: now)
        try await sendOutbox()
        let arrived = try await transport.incoming()
        var replies: [SyncReply] = []
        for item in arrived {
            replies += try engine.receive(item.envelope, now: now)
        }
        try await transport.acknowledge(arrived.map(\.id))
        for reply in replies {
            try await transport.send(reply.envelope, to: [reply.to])
        }
        try await sendOutbox()
    }

    func sendOutbox() async throws {
        let others = engine.membership.devices.keys.filter { $0 != identity.device }.sorted()
        guard !others.isEmpty else { return }
        for item in try engine.outbox() {
            try await transport.send(item.envelope, to: others)
            try engine.acknowledge(sequence: item.sequence)
        }
    }

    struct Dose: Hashable {
        let id: UUID
        let substance: String
        let amount: Double
        let timestamp: Date
    }

    func doses() throws -> Set<Dose> {
        try Set(ModelContext(container).fetch(FetchDescriptor<DoseEntry>()).map {
            Dose(id: $0.id, substance: $0.substance, amount: $0.amount, timestamp: $0.timestamp)
        })
    }
}

@Suite("Sync relay: inbox paging and split batches")
struct SyncRelayInboxTests {
    private func identity() throws -> SyncIdentity {
        try SyncIdentity.load(from: InMemorySecretStorage())
    }

    private func membership(_ identities: [SyncIdentity], owner: UUID = UUID()) -> SyncMembership {
        var membership = SyncMembership(owner: owner)
        for identity in identities {
            membership.devices[identity.device] = identity.member(person: owner)
        }
        return membership
    }

    private func transport(_ me: SyncIdentity, knowing others: [SyncIdentity], relay: FakeRelay, now: Date = Date()) -> SyncRelayTransport {
        var transport = SyncRelayTransport(base: relay.base, identity: me, membership: membership([me] + others))
        transport.session = RelayStub.session()
        transport.held = SyncRelayHeldItems()
        transport.clock = { now }
        transport.clockOffset = SyncRelayClockOffset()
        relay.clock = { now }
        return transport
    }

    private func seal(_ text: String, from sender: SyncIdentity, to recipient: SyncIdentity) throws -> Data {
        try SyncSealedEnvelope.seal(Data(text.utf8), from: sender, to: [(recipient.device, recipient.agreementKey.publicKey)])
    }

    private static func mailbox(_ identity: SyncIdentity) -> String {
        RelayRequestSigner.mailbox(of: identity.signingKey.publicKey.rawRepresentation)
    }

    @Test
    func `Items from unknown senders never hold back newer ones`() async throws {
        let relay = FakeRelay()
        let me = try identity(), friend = try identity()
        let strangers = try (0 ..< 5).map { _ in try identity() }
        for index in 0 ..< 150 {
            let stranger = strangers[index % strangers.count]
            try relay.deliver(seal("early \(index)", from: stranger, to: me), to: Self.mailbox(me), from: Self.mailbox(stranger))
        }
        try relay.deliver(seal("hello", from: friend, to: me), to: Self.mailbox(me), from: Self.mailbox(friend))
        let transport = transport(me, knowing: [friend], relay: relay)

        let arrived = try await transport.incoming()
        #expect(arrived.map(\.envelope) == [Data("hello".utf8)])
        #expect(transport.held.count == 150)
        let reads = RelayStub.requests(for: relay.base).map(\.target).filter { $0.hasPrefix("/v1/inbox") }
        #expect(reads == ["/v1/inbox?wait=0", "/v1/inbox?wait=0&after=000000000064", "/v1/inbox?wait=0&after=000000000128"])

        // Once the sender is known, the held items open in order.
        try await transport.acknowledge(arrived.map(\.id))
        let later = self.transport(me, knowing: [friend] + strangers, relay: relay)
        let opened = try await later.incoming()
        #expect(opened.count == 64)
        #expect(opened.first?.envelope == Data("early 0".utf8))
    }

    @Test
    func `A held item is dropped after a week, and at most 256 wait`() async throws {
        let relay = FakeRelay()
        let me = try identity()
        let strangers = try (0 ..< 10).map { _ in try identity() }
        for index in 0 ..< 300 {
            let stranger = strangers[index % strangers.count]
            try relay.deliver(seal("\(index)", from: stranger, to: me), to: Self.mailbox(me), from: Self.mailbox(stranger))
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var transport = transport(me, knowing: [], relay: relay, now: start)
        let held = transport.held
        #expect(try await transport.incoming().isEmpty)
        // One read pages through all 300 and holds them, 30 from each sender, then drops 44 from the
        // senders holding the most.
        #expect(held.count == 256)
        #expect(relay.items(in: Self.mailbox(me)).count == 256)

        transport.clock = { start.addingTimeInterval(SyncRelayHeldItems.maxAge + 1) }
        relay.clock = transport.clock
        #expect(try await transport.incoming().isEmpty)
        #expect(held.count == 0)
        #expect(relay.items(in: Self.mailbox(me)).isEmpty)
    }

    @Test
    func `A flood from one sender never pushes out another's item`() async throws {
        let relay = FakeRelay()
        let me = try identity(), stranger = try identity(), joiner = try identity()
        for index in 0 ..< 1000 {
            try relay.deliver(seal("junk \(index)", from: stranger, to: me), to: Self.mailbox(me), from: Self.mailbox(stranger))
        }
        try relay.deliver(seal("joining", from: joiner, to: me), to: Self.mailbox(me), from: Self.mailbox(joiner))
        let transport = transport(me, knowing: [], relay: relay)
        // Each read pages past what it can, so the flood drains over a few passes.
        for _ in 0 ..< 5 {
            #expect(try await transport.incoming().isEmpty)
        }
        let left = relay.items(in: Self.mailbox(me))
        #expect(left.count == SyncRelayHeldItems.maxPerSender + 1)
        let joining = try #require(left.last)
        #expect(joining.from == Self.mailbox(joiner))
        #expect(transport.held.contains(joining.id))

        // The joiner becomes a member, and its item opens.
        let joined = self.transport(me, knowing: [joiner], relay: relay)
        let opened = try await joined.incoming()
        #expect(opened.map(\.envelope) == [Data("joining".utf8)])
    }

    @Test
    func `Past the overall cap, only the sender holding the most loses items`() {
        let held = SyncRelayHeldItems()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var counter = 0
        func hold(_ count: Int, from sender: String) {
            for _ in 0 ..< count {
                counter += 1
                _ = held.hold(String(format: "%012d", counter), from: sender, now: start.addingTimeInterval(Double(counter)))
            }
        }
        for sender in 0 ..< 8 {
            hold(SyncRelayHeldItems.maxPerSender, from: "flood\(sender)")
        }
        hold(1, from: "joiner")
        let first = String(format: "%012d", counter)
        hold(3, from: "joiner")
        let dropped = held.expired(now: start.addingTimeInterval(10000))
        #expect(dropped.count == 4)
        #expect(held.count == SyncRelayHeldItems.maxCount)
        #expect(held.contains(first))
    }

    @Test
    func `The listener's read waits past what it has seen`() async throws {
        let relay = FakeRelay()
        let me = try identity(), friend = try identity()
        var transport = transport(me, knowing: [friend], relay: relay)
        transport.wait = 25
        #expect(try await transport.waitForItems(after: nil) == nil)
        try relay.deliver(seal("one", from: friend, to: me), to: Self.mailbox(me), from: Self.mailbox(friend))
        let newest = try #require(try await transport.waitForItems(after: nil))
        #expect(try await transport.waitForItems(after: newest) == nil)
        let reads = RelayStub.requests(for: relay.base).map(\.target)
        #expect(reads == ["/v1/inbox?wait=25", "/v1/inbox?wait=25", "/v1/inbox?wait=25&after=\(newest)"])
    }

    @Test
    func `A large batch is split into numbered batches that each seal into one envelope`() throws {
        let owner = UUID()
        let device = SyncDeviceID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: UUID(), device: device)
        var observed: [SyncRecordKey: [String: SyncValue]?] = [:]
        for index in 0 ..< 6000 {
            observed[SyncRecordKey(type: "dose", id: UUID())] = [
                "substance": .string("Substance \(index) " + String(repeating: "x", count: 60)), "amount": .double(Double(index)),
            ]
        }
        let first = try #require(replica.capture(observed, membership: membership, now: 1_800_000_000_000).batch)
        let batches = replica.split(first)
        #expect(batches.count > 1)
        #expect(batches.map(\.sequence) == Array(1 ... UInt64(batches.count)))
        #expect(replica.sentSequence == UInt64(batches.count))
        #expect(batches.flatMap(\.changes) == first.changes)
        let identity = try identity()
        let recipients = try (0 ..< SyncSealedEnvelope.maxRecipients).map { _ in try self.identity() }
        for batch in batches {
            let payload = try identity.codec.seal(batch)
            #expect(try batch.encodedPayload().count <= SyncPayloadBudget.bytes)
            #expect(SyncSealedEnvelope.overhead(recipients: recipients.count) + payload.count <= SyncSealedEnvelope.maxBytes)
        }
    }

    /// 2,500 doses by default, a few seconds; `PIRU_SYNC_LONG=1` runs 20,000 (about 90 s), whose
    /// first catch-up also needs prints in several rounds.
    private static var journalSize: Int {
        ProcessInfo.processInfo.environment["PIRU_SYNC_LONG"] == nil ? 2500 : 20000
    }

    @Test
    func `Prints for more records than one message holds come in rounds`() throws {
        let owner = UUID(), device = SyncDeviceID(), peer = SyncDeviceID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        let journal = UUID()
        var replica = SyncReplica(journal: journal, device: device)
        var observed: [SyncRecordKey: [String: SyncValue]?] = [:]
        for index in 0 ..< 12000 {
            observed[SyncRecordKey(type: "dose", id: UUID())] = ["amount": .double(Double(index))]
        }
        _ = replica.capture(observed, membership: membership, now: 1_800_000_000_000)
        let empty = SyncReplica(journal: journal, device: peer)
        var covered: Set<Int> = []
        var answered: Set<SyncRecordKey> = []
        var summary = SyncReconcile.Summary(
            journal: journal, device: peer, types: ["dose"],
            buckets: empty.ledger.bucketPrints(types: ["dose"]).map(SyncFingerprint.init), recipient: device,
        )
        var rounds = 0
        while true {
            rounds += 1
            guard case let .prints(prints) = try #require(SyncReconcile.answer(summary, from: replica, types: ["dose"])) else {
                Issue.record("expected prints")
                return
            }
            let encoded = try JSONEncoder().encode(SyncReconcile.Message.prints(prints))
            #expect(encoded.count <= SyncPayloadBudget.bytes)
            #expect(covered.isDisjoint(with: prints.buckets))
            covered.formUnion(prints.buckets)
            answered.formUnion(prints.records.map(\.record))
            guard prints.more == true else { break }
            // The peer took these buckets' state: they agree in its next summary.
            var buckets = summary.buckets
            let mine = replica.ledger.bucketPrints(types: ["dose"])
            for bucket in prints.buckets {
                buckets[bucket] = SyncFingerprint(mine[bucket])
            }
            summary = SyncReconcile.Summary(journal: journal, device: peer, types: ["dose"], buckets: buckets, recipient: device)
        }
        #expect(rounds > 1)
        #expect(covered == Set(0 ..< SyncReconcile.bucketCount))
        #expect(answered == Set(observed.keys))
    }

    @Test(.timeLimit(.minutes(5)))
    func `A long journal reaches an empty device through the relay in many envelopes`() async throws {
        let relay = FakeRelay()
        let owner = UUID(), journal = UUID()
        let one = try identity(), two = try identity()
        let alone = membership([one], owner: owner)
        let both = membership([one, two], owner: owner)
        let now: Int64 = 1_800_000_000_000

        // The first device holds the journal alone, so its capture waits in the outbox.
        let first = try RelayPhone(identity: one, journal: journal, membership: alone, relay: relay)
        let context = ModelContext(first.container)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        for index in 0 ..< Self.journalSize {
            let dose = DoseEntry(substance: "Substance \(index % 400)", amount: Double(index % 97) + 0.5)
            dose.timestamp = start.addingTimeInterval(TimeInterval(index * 600))
            context.insert(dose)
        }
        try context.save()
        try first.engine.captureLocalChanges(now: now)
        #expect(try first.engine.outbox().count > 1)

        // The second device joins with nothing; both start a catch-up, then pass until quiet.
        let second = try RelayPhone(identity: two, journal: journal, membership: both, relay: relay)
        first.setMembership(both)
        try await first.transport.send(first.engine.startReconciliation(with: two.device, now: now), to: [two.device])
        try await second.transport.send(second.engine.startReconciliation(with: one.device, now: now), to: [one.device])
        var rounds = 0
        repeat {
            rounds += 1
            try await first.pass(now: now + Int64(rounds))
            try await second.pass(now: now + Int64(rounds))
        } while rounds < 60 && !(relay.items(in: first.mailbox).isEmpty && relay.items(in: second.mailbox).isEmpty)

        #expect(relay.items(in: second.mailbox).isEmpty)
        #expect(relay.sends > 3)
        #expect(relay.largestBlob <= SyncSealedEnvelope.maxBytes)
        let expected = try first.doses()
        #expect(expected.count == Self.journalSize)
        #expect(try second.doses() == expected)
        #expect(!second.engine.replica.awaitingCatchUp)
    }
}
