import Foundation
import Testing
@testable import Piru

/// A replica and its store as a dictionary, with the reconciliation exchange run between two of
/// them by hand.
private struct Peer {
    var replica: SyncReplica
    var store: [SyncRecordKey: [String: SyncValue]] = [:]
    var outbox: [SyncBatch] = []

    init(_ device: SyncDeviceID) {
        replica = SyncReplica(journal: journal, device: device)
    }

    mutating func write(_ key: SyncRecordKey, _ fields: [String: SyncValue], now: Int64) {
        store[key, default: [:]].merge(fields) { $1 }
        flush([key], now: now)
    }

    mutating func delete(_ key: SyncRecordKey, now: Int64) {
        store[key] = nil
        flush([key], now: now)
    }

    mutating func flush(_ keys: [SyncRecordKey], now: Int64) {
        let observed = Dictionary(uniqueKeysWithValues: keys.map { ($0, store[$0]) })
        if let batch = replica.capture(observed, membership: members, now: now).batch { outbox.append(batch) }
    }

    mutating func apply(_ applications: [SyncApplication]) {
        for application in applications {
            switch application {
            case let .create(key, values): store[key] = values
            case let .update(key, values): store[key, default: [:]].merge(values) { $1 }
            case let .delete(key, _): store[key] = nil
            }
        }
    }

    mutating func receive(_ batch: SyncBatch, now: Int64) {
        if case let .applied(applications, _) = replica.merge(batch, membership: members, now: now) { apply(applications) }
    }

    mutating func take(_ message: SyncReconcile.Message, now: Int64) -> SyncReplica.StateOutcome {
        guard case let .state(state) = message else { return .init() }
        let outcome = replica.mergeState(state, from: state.device, membership: members, now: now)
        apply(outcome.applications)
        return outcome
    }
}

private let journal = UUID()
private let owner = UUID()
private let reader = UUID()
private let ownerA = SyncDeviceID(), ownerB = SyncDeviceID(), readerPhone = SyncDeviceID()
private let start: Int64 = 1_800_000_000_000
private let types: Set<String> = ["dose", "session", "sessionNote"]

private var members: SyncMembership {
    var membership = SyncMembership(owner: owner)
    for device in [ownerA, ownerB] {
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
    }
    membership.devices[readerPhone] = .init(person: reader, signingKey: Data(), agreementKey: Data())
    membership.writers = [reader]
    return membership
}

/// Bound to the reader (``SyncAuthorship``), so either side may create it; the owner may write
/// any record.
private func dose(_ number: Int) -> SyncRecordKey {
    let random = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    return SyncRecordKey(type: "dose", id: SyncAuthorship.id(for: reader, random: random))
}

/// Runs the exchange from `initiator` to `responder`, both ways. Answers how many messages
/// crossed.
@discardableResult
private func reconcile(_ initiator: inout Peer, _ responder: inout Peer, now: Int64) -> Int {
    guard case let .summary(summary) = SyncReconcile.summary(of: initiator.replica, to: nil, types: types) else { return 0 }
    guard case let .prints(prints)? = SyncReconcile.answer(summary, from: responder.replica, types: types) else { return 1 }
    let (send, request) = SyncReconcile.differences(prints, from: initiator.replica, types: types)
    guard !send.isEmpty || !request.isEmpty else { return 2 }
    let outgoing = SyncReconcile.stateMessages(
        for: send, requested: request, replica: initiator.replica, observed: initiator.store.mapValues { .some($0) },
    )
    var messages = 2 + outgoing.count
    var requested: [SyncRecordKey] = []
    for message in outgoing {
        _ = responder.take(message, now: now)
        if case let .state(state) = message { requested += state.requested }
    }
    let back = SyncReconcile.stateMessages(
        for: requested, requested: [], replica: responder.replica, observed: responder.store.mapValues { .some($0) },
    )
    messages += back.count
    for message in back {
        _ = initiator.take(message, now: now)
    }
    return messages
}

@Suite("Sync catch-up")
struct SyncReconcileTests {
    @Test
    func `A new device gets the whole journal in pieces, then one exchange says the two agree`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        for number in 1 ... 450 {
            a.write(dose(number), ["amount": .double(Double(number)), "notes": .null], now: start + Int64(number))
        }
        a.delete(dose(7), now: start + 1000)
        let messages = reconcile(&b, &a, now: start + 2000)
        #expect(messages >= 2 + 3)
        #expect(b.store == a.store)
        #expect(b.replica.ledger.bucketPrints(types: types) == a.replica.ledger.bucketPrints(types: types))
        #expect(reconcile(&b, &a, now: start + 3000) == 2)
        #expect(reconcile(&a, &b, now: start + 3000) == 2)
    }

    @Test
    func `A batch the relay lost comes back through catch-up`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        a.write(dose(1), ["amount": .double(5)], now: start)
        b.receive(a.outbox[0], now: start)
        a.write(dose(1), ["amount": .double(6)], now: start + 10)
        a.write(dose(2), ["amount": .double(9)], now: start + 11)
        reconcile(&b, &a, now: start + 20)
        #expect(b.store == a.store)
        b.receive(a.outbox[1], now: start + 30)
        b.receive(a.outbox[2], now: start + 30)
        #expect(b.store == a.store)
    }

    @Test
    func `Edits on both sides cross both ways and the later one wins`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        a.write(dose(1), ["amount": .double(5), "notes": .null], now: start)
        b.receive(a.outbox[0], now: start)
        a.write(dose(1), ["notes": .string("from A")], now: start + 10)
        b.write(dose(1), ["amount": .double(7)], now: start + 20)
        b.write(dose(2), ["amount": .double(1)], now: start + 21)
        reconcile(&a, &b, now: start + 30)
        #expect(a.store == b.store)
        #expect(a.store[dose(1)] == ["amount": .double(7), "notes": .string("from A")])
    }

    @Test
    func `A linked person forwards only their own writes`() {
        var kiri = Peer(ownerA), sam = Peer(readerPhone), other = Peer(ownerB)
        kiri.write(dose(1), ["amount": .double(100)], now: start)
        sam.receive(kiri.outbox[0], now: start)
        sam.write(dose(2), ["amount": .double(5)], now: start + 10)

        let forged = SyncReconcile.stateMessages(
            for: [dose(1), dose(2)], requested: [], replica: sam.replica, observed: sam.store.mapValues { .some($0) },
        )
        var outcome = SyncReplica.StateOutcome()
        for message in forged {
            let taken = other.take(message, now: start + 20)
            outcome.refused += taken.refused
            outcome.applications += taken.applications
        }
        #expect(outcome.refused == 1)
        #expect(other.store[dose(1)] == nil)
        #expect(other.store[dose(2)] == ["amount": .double(5)])
    }

    @Test
    func `An owner device forwards a linked person's writes as theirs`() {
        var kiri = Peer(ownerA), sam = Peer(readerPhone), other = Peer(ownerB)
        sam.write(dose(3), ["amount": .double(5)], now: start)
        kiri.receive(sam.outbox[0], now: start)
        reconcile(&other, &kiri, now: start + 10)
        #expect(other.store[dose(3)] == ["amount": .double(5)])
        #expect(other.replica.ledger[dose(3)]?.author == reader)
        other.receive(SyncBatch(journal: journal, device: readerPhone, sequence: 2, changes: [
            SyncChange(record: dose(3), fields: ["amount": .init(value: .double(6), stamp: .init(millis: start + 20, counter: 0, device: readerPhone))]),
        ]), now: start + 30)
        #expect(other.store[dose(3)] == ["amount": .double(6)])
    }

    @Test
    func `Records of a type one side does not sync never read as different`() {
        var newer = Peer(ownerA), older = Peer(ownerB)
        newer.write(dose(1), ["amount": .double(5)], now: start)
        older.receive(newer.outbox[0], now: start)
        let inventory = SyncRecordKey(type: "inventory", id: UUID())
        newer.write(inventory, ["count": .int(3)], now: start + 10)
        guard case let .summary(summary) = SyncReconcile.summary(of: newer.replica, to: nil, types: types.union(["inventory"])) else {
            Issue.record("No summary")
            return
        }
        guard case let .summary(common)? = SyncReconcile.answer(summary, from: older.replica, types: types) else {
            Issue.record("The older build answers with its own summary")
            return
        }
        #expect(common.types == types.sorted())
        guard case let .prints(prints)? = SyncReconcile.answer(common, from: newer.replica, types: types.union(["inventory"])) else {
            Issue.record("No answer")
            return
        }
        #expect(prints.buckets.isEmpty)
    }

    @Test
    func `A deletion prints the same whether or not the device saw the creation`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        a.write(dose(1), ["amount": .double(5)], now: start)
        a.delete(dose(1), now: start + 10)
        b.receive(a.outbox[1], now: start + 20)
        #expect(b.replica.ledger[dose(1)]?.created == nil)
        #expect(a.replica.ledger[dose(1)]?.fingerprint(of: dose(1)) == b.replica.ledger[dose(1)]?.fingerprint(of: dose(1)))

        var c = Peer(ownerB)
        c.receive(a.outbox[0], now: start + 20)
        c.delete(dose(1), now: start + 30)
        #expect(a.replica.ledger[dose(1)]?.fingerprint(of: dose(1)) == c.replica.ledger[dose(1)]?.fingerprint(of: dose(1)))
    }

    @Test
    func `Two deletions in one bucket both reach a new device`() throws {
        var a = Peer(ownerA), b = Peer(ownerB)
        let bucket = SyncReconcile.bucket(of: dose(1))
        let twin = try #require((2 ..< 5000).first { SyncReconcile.bucket(of: dose($0)) == bucket })
        for number in [1, twin] {
            a.write(dose(number), ["amount": .double(1)], now: start + Int64(number))
            a.delete(dose(number), now: start + 10000 + Int64(number))
        }
        reconcile(&b, &a, now: start + 20000)
        #expect(b.replica.ledger[dose(1)]?.deleted != nil)
        #expect(b.replica.ledger[dose(twin)]?.deleted != nil)
    }

    @Test
    func `A retired phone's writes still merge when forwarded, and it sends nothing new`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        a.write(dose(1), ["amount": .double(5)], now: start)
        var retired = members
        retired.devices[ownerA]?.retired = true
        guard case let .state(state) = SyncReconcile.stateMessages(
            for: [dose(1)], requested: [], replica: a.replica, observed: a.store.mapValues { .some($0) },
        )[0] else { return }
        let byOwner = SyncReconcile.State(journal: journal, device: ownerB, changes: state.changes, requested: [])
        var d = Peer(readerPhone)
        let outcome = d.replica.mergeState(byOwner, from: ownerB, membership: retired, now: start + 10)
        #expect(outcome.applications.count == 1 && outcome.deferred == 0)
        #expect(b.replica.merge(a.outbox[0], membership: retired, now: start + 10) == .refused)
    }

    @Test
    func `State for another journal or from this device itself is refused`() {
        var b = Peer(ownerB)
        let stamp = HybridTimestamp(millis: start, counter: 0, device: ownerA)
        let change = SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp)
        let elsewhere = SyncReconcile.State(journal: UUID(), device: ownerA, changes: [change], requested: [])
        #expect(b.replica.mergeState(elsewhere, from: ownerA, membership: members, now: start).refused == 1)
        let mine = SyncReconcile.State(journal: journal, device: ownerB, changes: [change], requested: [])
        #expect(b.replica.mergeState(mine, from: ownerB, membership: members, now: start).refused == 1)
        #expect(b.replica.ledger[dose(1)] == nil)
    }

    @Test
    func `A reference the store could not set yet crosses as the reference`() {
        var a = Peer(ownerA), b = Peer(ownerB)
        let session = SyncRecordKey(type: "session", id: UUID())
        a.write(dose(1), ["amount": .double(5), "session": .uuid(session.id)], now: start)
        a.store[dose(1)]?["session"] = .null
        a.replica.markUnapplied(dose(1), field: "session", storeValue: .null, mergedValue: nil, target: session)
        reconcile(&b, &a, now: start + 10)
        #expect(b.store[dose(1)]?["session"] == .uuid(session.id))
    }

    @Test
    func `Two empty journals agree at once, and malformed steps change nothing`() {
        let a = Peer(ownerA), b = Peer(ownerB)
        guard case var .summary(summary) = SyncReconcile.summary(of: a.replica, to: nil, types: types) else { return }
        guard case let .prints(agreed)? = SyncReconcile.answer(summary, from: b.replica, types: types) else {
            Issue.record("Two empty journals answer that they agree")
            return
        }
        #expect(agreed.buckets.isEmpty && agreed.records.isEmpty)
        summary = SyncReconcile.Summary(journal: journal, device: ownerA, types: summary.types, buckets: [])
        #expect(SyncReconcile.answer(summary, from: b.replica, types: types) == nil)
        let stray = SyncReconcile.Prints(journal: journal, device: ownerB, types: ["dose"], buckets: [-1, 999], records: [
            .init(record: dose(1), fingerprint: SyncFingerprint(1)),
        ])
        let (send, request) = SyncReconcile.differences(stray, from: a.replica, types: types)
        #expect(send.isEmpty && request.isEmpty)
    }

    @Test
    func `State from a device not admitted waits, and a reading far ahead waits`() {
        var b = Peer(ownerB)
        let stranger = SyncDeviceID()
        let stamp = HybridTimestamp(millis: start, counter: 0, device: stranger)
        let state = SyncReconcile.State(journal: journal, device: stranger, changes: [
            SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp),
        ], requested: [])
        #expect(b.replica.mergeState(state, from: stranger, membership: members, now: start).deferred == 1)

        let ahead = HybridTimestamp(millis: start + HybridClock.maxDriftMillis + 1, counter: 0, device: ownerA)
        let early = SyncReconcile.State(journal: journal, device: ownerA, changes: [
            SyncChange(record: dose(2), fields: ["amount": .init(value: .double(1), stamp: ahead)], created: ahead),
        ], requested: [])
        #expect(b.replica.mergeState(early, from: ownerA, membership: members, now: start).deferred == 1)
        #expect(b.replica.ledger[dose(2)] == nil)
    }
}

/// Values pinned against an independent implementation (Python, in the commit that added them),
/// so iOS and Android, which both run this code, also agree with it byte for byte.
@Suite("Sync catch-up: pinned encodings")
struct SyncReconcilePinnedTests {
    private let device = SyncDeviceID(UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
    private let person = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    /// The key the reference was computed for: an owner's record id, bound to nobody.
    private let pinned = SyncRecordKey(type: "dose", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)

    @Test
    func `Fingerprints, buckets and digests match the reference`() {
        #expect(SyncReconcile.fnv(Data()) == 0xCBF2_9CE4_8422_2325)
        #expect(SyncReconcile.bucket(of: pinned) == 16)
        #expect(SyncValue.double(5).digest == 0xCDAE_F30C_1071_2EF6)
        let stamp = HybridTimestamp(millis: start, counter: 0, device: device)
        let entry = SyncLedger.Entry(
            fields: ["amount": .init(SyncFieldWrite(value: .double(5), stamp: stamp))], created: stamp, author: person,
        )
        #expect(entry.fingerprint(of: pinned) == 0x71A1_F084_8D75_B4C3)
        #expect(SyncLedger.Entry(deleted: stamp).fingerprint(of: pinned) == 0x41B0_E4F7_4E92_441E)
    }

    @Test
    func `A summary has one encoding`() throws {
        let message = try SyncReconcile.Message.summary(.init(
            journal: #require(UUID(uuidString: "33333333-3333-3333-3333-333333333333")), device: device, types: ["dose"],
            buckets: [SyncFingerprint(0xAB), SyncFingerprint(0)],
        ))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = try #require(String(bytes: encoder.encode(message), encoding: .utf8))
        #expect(text == #"{"summary":{"_0":{"buckets":["ab","0"],"device":"11111111-1111-1111-1111-111111111111","journal":"33333333-3333-3333-3333-333333333333","types":["dose"]}}}"#)
        #expect(try JSONDecoder().decode(SyncReconcile.Message.self, from: Data(text.utf8)) == message)
    }

    @Test
    func `A fingerprint is refused in any form but its own`() {
        for text in [#""0AB""#, #""ab ""#, #""-1""#, #"171"#, #""10000000000000000""#] {
            #expect((try? JSONDecoder().decode(SyncFingerprint.self, from: Data(text.utf8))) == nil, "\(text)")
        }
    }

    /// Device ids break clock ties by their uppercase string; that order must be the byte order,
    /// which a platform printing lowercase hex would also keep.
    @Test
    func `Id order by string is byte order in either case`() {
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 2000 {
            let lhs = UUID(), rhs = UUID()
            _ = random.next()
            let bytes = withUnsafeBytes(of: lhs.uuid) { l in withUnsafeBytes(of: rhs.uuid) { r in l.lexicographicallyPrecedes(r) } }
            #expect((lhs.uuidString < rhs.uuidString) == bytes)
            #expect((lhs.uuidString.lowercased() < rhs.uuidString.lowercased()) == bytes)
        }
    }
}
