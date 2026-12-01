import CryptoKit
import Foundation
import Testing
@testable import Piru

/// A replica plus the store it writes into, as plain dictionaries: what the engine asks of a
/// real store, without SwiftData.
private struct SimulatedDevice {
    var replica: SyncReplica
    var store: [SyncRecordKey: [String: SyncValue]] = [:]
    var outbox: [SyncBatch] = []
    var touched: Set<SyncRecordKey> = []
    var refused: [SyncRecordKey] = []

    init(journal: UUID, device: SyncDeviceID) {
        replica = SyncReplica(journal: journal, device: device)
    }

    mutating func write(_ key: SyncRecordKey, _ fields: [String: SyncValue]) {
        store[key, default: [:]].merge(fields) { $1 }
        touched.insert(key)
    }

    mutating func delete(_ key: SyncRecordKey) {
        store[key] = nil
        touched.insert(key)
    }

    mutating func flush(now: Int64) {
        let observed = Dictionary(uniqueKeysWithValues: touched.map { ($0, store[$0]) })
        touched = []
        let (batch, capture) = replica.capture(observed, membership: membership, now: now)
        for key in capture.staleRecords {
            store[key] = nil
        }
        refused += capture.refusedRecords
        if let batch { outbox.append(batch) }
    }

    @discardableResult
    mutating func receive(_ batch: SyncBatch, membership: SyncMembership, now: Int64) -> SyncReplica.ReceiveOutcome {
        let outcome = replica.receive(batch, membership: membership, now: now)
        if case let .applied(applications, _) = outcome {
            for application in applications {
                switch application {
                case let .create(key, values): store[key] = values
                case let .update(key, values): store[key, default: [:]].merge(values) { $1 }
                case let .delete(key, _): store[key] = nil
                }
            }
        }
        return outcome
    }
}

private let journal = UUID()
private let owner = UUID()
private let reader = UUID()
private let ownerA = SyncDeviceID(), ownerB = SyncDeviceID(), ownerC = SyncDeviceID()
private let readerPhone = SyncDeviceID(), readerTablet = SyncDeviceID()
private let start: Int64 = 1_800_000_000_000

private var membership: SyncMembership {
    var membership = SyncMembership(owner: owner)
    for device in [ownerA, ownerB, ownerC] {
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
    }
    for device in [readerPhone, readerTablet] {
        membership.devices[device] = .init(person: reader, signingKey: Data(), agreementKey: Data())
    }
    membership.writers = [reader]
    return membership
}

private func dose(_ number: Int) -> SyncRecordKey {
    SyncRecordKey(type: "dose", id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!)
}

@Suite("Sync engine: clock")
struct HybridClockTests {
    @Test
    func `Readings keep rising when the wall clock goes back`() {
        var clock = HybridClock(device: ownerA)
        let first = clock.tick(now: start)
        let second = clock.tick(now: start - 5000)
        let third = clock.tick(now: start - 5000)
        #expect(first < second && second < third)
        #expect(third.millis == start)
    }

    @Test
    func `A write after a received reading orders after it`() throws {
        var clock = HybridClock(device: ownerA)
        let remote = HybridTimestamp(millis: start + 30000, counter: 4, device: ownerB)
        try clock.receive(remote, now: start)
        #expect(clock.tick(now: start) > remote)
    }

    @Test
    func `A reading more than an hour ahead is refused`() {
        var clock = HybridClock(device: ownerA)
        let remote = HybridTimestamp(millis: start + HybridClock.maxDriftMillis + 1, counter: 0, device: ownerB)
        #expect(throws: HybridClock.ReceiveError.self) { try clock.receive(remote, now: start) }
        #expect(clock.latest.millis == 0)
    }
}

@Suite("Sync engine: values and batches")
struct SyncValueTests {
    @Test
    func `Every value survives the wire bit for bit`() throws {
        let values: [SyncValue] = [
            .null, .bool(true), .int(.min), .double(.nan), .double(-0.0), .double(0.1 + 0.2),
            .string("Ketamina · 氯胺酮"), .date(Date(timeIntervalSinceReferenceDate: 1.0 / 3.0)),
            .uuid(UUID()), .data(Data([0, 255, 7])), .strings(["a", "", "b"]),
        ]
        let decoded = try JSONDecoder().decode([SyncValue].self, from: JSONEncoder().encode(values))
        #expect(decoded == values)
        #expect(decoded.map(\.digest) == values.map(\.digest))
        #expect(SyncValue.double(0) != .double(-0.0))
        #expect(SyncValue.string("1") != .int(1))
    }

    @Test
    func `A signed batch opens only with its device's key and untouched bytes`() throws {
        let key = Curve25519.Signing.PrivateKey()
        var device = SimulatedDevice(journal: journal, device: ownerA)
        device.write(dose(1), ["amount": .double(5)])
        device.flush(now: start)
        let sealed = try SignedSyncBatch.seal(#require(device.outbox.first), with: key)
        let keys: (SyncDeviceID) -> Curve25519.Signing.PublicKey? = { $0 == ownerA ? key.publicKey : nil }

        #expect(try sealed.open(signingKeys: keys) == device.outbox.first)
        var tampered = sealed.payload
        tampered[tampered.count / 2] ^= 1
        let forged = SignedSyncBatch(device: ownerA, payload: tampered, signature: sealed.signature)
        #expect(throws: SignedSyncBatch.OpenError.badSignature) { try forged.open(signingKeys: keys) }
        let impostor = SignedSyncBatch(device: ownerB, payload: sealed.payload, signature: sealed.signature)
        #expect(throws: SignedSyncBatch.OpenError.unknownDevice) { try impostor.open(signingKeys: keys) }
    }

    @Test
    func `A batch carrying another device's reading is refused even when signed`() throws {
        let key = Curve25519.Signing.PrivateKey()
        let stolen = HybridTimestamp(millis: start, counter: 0, device: ownerB)
        let change = SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: stolen)])
        let batch = SyncBatch(journal: journal, device: ownerA, sequence: 1, changes: [change])
        let sealed = try SignedSyncBatch.seal(batch, with: key)
        #expect(throws: SignedSyncBatch.OpenError.wrongDevice) { try sealed.open(signingKeys: { _ in key.publicKey }) }
    }

    @Test
    func `Batches apply once each and in order`() {
        var tracker = SyncSequenceTracker()
        let batch = { (sequence: UInt64) in SyncBatch(journal: journal, device: ownerA, sequence: sequence, changes: []) }
        #expect(tracker.verdict(for: batch(2)) == .gap(missingFrom: 1))
        #expect(tracker.verdict(for: batch(1)) == .next)
        tracker.markApplied(batch(1))
        #expect(tracker.verdict(for: batch(1)) == .duplicate)
        #expect(tracker.verdict(for: batch(2)) == .next)
    }

    /// The device key also answers the relay's challenges. A signature it gave over bytes
    /// someone else chose must never open as a batch.
    @Test
    func `A signature over the bare payload opens nothing`() throws {
        let key = Curve25519.Signing.PrivateKey()
        let batch = SyncBatch(journal: journal, device: ownerA, sequence: 1, changes: [])
        let payload = try SignedSyncBatch.seal(batch, with: key).payload
        let bare = try SignedSyncBatch(device: ownerA, payload: payload, signature: key.signature(for: payload))
        #expect(throws: SignedSyncBatch.OpenError.badSignature) { try bare.open(signingKeys: { _ in key.publicKey }) }
    }
}

@Suite("Sync engine: capture and merge")
struct SyncLedgerTests {
    @Test
    func `A new record sends every field, an edit sends only what changed`() throws {
        var device = SimulatedDevice(journal: journal, device: ownerA)
        device.write(dose(1), ["substance": .string("Caffeine"), "amount": .double(100), "notes": .null])
        device.flush(now: start)
        let creation = try #require(device.outbox.last?.changes.first)
        #expect(creation.created != nil && creation.fields.count == 3)

        device.touched.insert(dose(1))
        device.flush(now: start + 1)
        #expect(device.outbox.count == 1)

        device.write(dose(1), ["notes": .string("with breakfast")])
        device.flush(now: start + 2)
        let edit = try #require(device.outbox.last?.changes.first)
        #expect(edit.created == nil && Set(edit.fields.keys) == ["notes"])
        #expect(device.outbox.map(\.sequence) == [1, 2])
    }

    @Test
    func `Concurrent edits converge field by field, latest reading winning`() {
        var a = SimulatedDevice(journal: journal, device: ownerA)
        var b = SimulatedDevice(journal: journal, device: ownerB)
        a.write(dose(1), ["amount": .double(100), "notes": .null, "unit": .string("mg")])
        a.flush(now: start)
        b.receive(a.outbox[0], membership: membership, now: start)

        a.write(dose(1), ["amount": .double(150)])
        a.flush(now: start + 10)
        b.write(dose(1), ["amount": .double(120), "notes": .string("late")])
        b.flush(now: start + 20)

        b.receive(a.outbox[1], membership: membership, now: start + 30)
        a.receive(b.outbox[0], membership: membership, now: start + 30)
        #expect(a.store == b.store)
        #expect(a.store[dose(1)]?["amount"] == .double(120))
        #expect(a.store[dose(1)]?["notes"] == .string("late"))
    }

    @Test
    func `An edit that overtakes its record's creation waits for it`() {
        var a = SimulatedDevice(journal: journal, device: ownerA)
        var b = SimulatedDevice(journal: journal, device: ownerB)
        var c = SimulatedDevice(journal: journal, device: ownerC)
        a.write(dose(1), ["amount": .double(100), "notes": .null])
        a.flush(now: start)
        b.receive(a.outbox[0], membership: membership, now: start)
        b.write(dose(1), ["notes": .string("from B")])
        b.flush(now: start + 5)

        c.receive(b.outbox[0], membership: membership, now: start + 6)
        #expect(c.store[dose(1)] == nil)
        c.receive(a.outbox[0], membership: membership, now: start + 6)
        #expect(c.store == b.store)
        #expect(c.store[dose(1)]?["notes"] == .string("from B"))
    }

    @Test
    func `A deletion is final: a concurrent edit never brings the record back`() {
        var a = SimulatedDevice(journal: journal, device: ownerA)
        var b = SimulatedDevice(journal: journal, device: ownerB)
        a.write(dose(1), ["amount": .double(100)])
        a.flush(now: start)
        b.receive(a.outbox[0], membership: membership, now: start)

        a.delete(dose(1))
        a.flush(now: start + 10)
        b.write(dose(1), ["amount": .double(200)])
        b.flush(now: start + 20)

        a.receive(b.outbox[0], membership: membership, now: start + 30)
        b.receive(a.outbox[1], membership: membership, now: start + 30)
        #expect(a.store[dose(1)] == nil && b.store[dose(1)] == nil)

        b.store[dose(1)] = ["amount": .double(200)]
        b.touched.insert(dose(1))
        b.flush(now: start + 40)
        #expect(b.store[dose(1)] == nil)
        #expect(b.outbox.count == 1)
    }

    @Test
    func `A stand-in the store held is not sent until someone edits it`() throws {
        var a = SimulatedDevice(journal: journal, device: ownerA)
        var b = SimulatedDevice(journal: journal, device: ownerB)
        a.write(dose(1), ["route": .string("a-route-from-a-newer-build"), "amount": .double(1)])
        a.flush(now: start)
        b.receive(a.outbox[0], membership: membership, now: start)
        b.store[dose(1)]?["route"] = .string("oral")
        b.replica.markUnapplied(
            dose(1), field: "route", storeValue: .string("oral"), mergedValue: .string("a-route-from-a-newer-build"), target: nil,
        )
        #expect(b.replica.ledger.unappliedValues.map(\.value) == [.string("a-route-from-a-newer-build")])

        b.write(dose(1), ["amount": .double(2)])
        b.flush(now: start + 10)
        #expect(try Set(#require(b.outbox.last?.changes.first).fields.keys) == ["amount"])

        b.write(dose(1), ["route": .string("insufflation")])
        b.flush(now: start + 20)
        #expect(b.outbox.last?.changes.first?.fields["route"]?.value == .string("insufflation"))
    }

    @Test
    func `Shuffled delivery of random edits ends with every store equal`() {
        for seed in UInt64(1) ... 40 {
            var random = SeededRandom(seed: seed)
            var devices = [ownerA, ownerB, readerPhone].map { SimulatedDevice(journal: journal, device: $0) }
            var now = start
            var created = 0
            for _ in 0 ..< 30 {
                now += Int64(random.next(upperBound: 3))
                let index = random.next(upperBound: devices.count)
                let held = devices[index].store.keys.sorted().filter { key in
                    devices[index].replica.device != readerPhone || devices[index].replica.ledger[key]?.author == reader
                }
                let field = ["amount", "notes", "unit"][random.next(upperBound: 3)]
                let value = SyncValue.int(Int64(random.next(upperBound: 1000)))
                if held.isEmpty || random.next(upperBound: 4) == 0 {
                    created += 1
                    var fields: [String: SyncValue] = ["amount": .null, "notes": .null, "unit": .null]
                    fields[field] = value
                    devices[index].write(dose(created), fields)
                } else if random.next(upperBound: 6) == 0 {
                    devices[index].delete(held[random.next(upperBound: held.count)])
                } else {
                    devices[index].write(held[random.next(upperBound: held.count)], [field: value])
                }
                devices[index].flush(now: now)
                deliverSome(&devices, random: &random, now: now)
            }
            deliverAll(&devices, now: now + 1)
            #expect(devices[0].store == devices[1].store, "seed \(seed)")
            #expect(devices[1].store == devices[2].store, "seed \(seed)")
            let refused = devices.flatMap(\.refused)
            #expect(refused.isEmpty, "seed \(seed)")
        }
    }

    private func deliverSome(_ devices: inout [SimulatedDevice], random: inout SeededRandom, now: Int64) {
        for receiver in devices.indices where random.next(upperBound: 2) == 0 {
            let sender = random.next(upperBound: devices.count)
            guard sender != receiver else { continue }
            for batch in devices[sender].outbox.shuffled(using: &random) {
                devices[receiver].receive(batch, membership: membership, now: now)
            }
        }
    }

    private func deliverAll(_ devices: inout [SimulatedDevice], now: Int64) {
        for receiver in devices.indices {
            for sender in devices.indices where sender != receiver {
                for batch in devices[sender].outbox {
                    devices[receiver].receive(batch, membership: membership, now: now)
                }
            }
        }
    }
}

@Suite("Sync engine: who may write")
struct SyncMembershipTests {
    @Test
    func `A linked person logs new doses and edits only their own`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        var sam = SimulatedDevice(journal: journal, device: readerPhone)
        kiri.write(dose(1), ["amount": .double(100)])
        kiri.flush(now: start)
        sam.receive(kiri.outbox[0], membership: membership, now: start)

        sam.write(dose(2), ["amount": .double(5)])
        sam.write(dose(1), ["amount": .double(999)])
        sam.flush(now: start + 10)
        #expect(sam.refused == [dose(1)])
        #expect(sam.outbox[0].changes.map(\.record) == [dose(2)])
        sam.write(dose(2), ["amount": .double(6)])
        sam.flush(now: start + 20)

        let first = kiri.receive(sam.outbox[0], membership: membership, now: start + 30)
        #expect(first == .applied([.create(dose(2), ["amount": .double(5)])], refused: 0))
        kiri.receive(sam.outbox[1], membership: membership, now: start + 30)
        #expect(kiri.store[dose(1)]?["amount"] == .double(100))
        #expect(kiri.store[dose(2)]?["amount"] == .double(6))
    }

    @Test
    func `A linked person's second device edits their dose whichever arrives first`() {
        var phone = SimulatedDevice(journal: journal, device: readerPhone)
        var tablet = SimulatedDevice(journal: journal, device: readerTablet)
        var early = SimulatedDevice(journal: journal, device: ownerA)
        var late = SimulatedDevice(journal: journal, device: ownerB)
        phone.write(dose(1), ["amount": .double(5), "notes": .null])
        phone.flush(now: start)
        tablet.receive(phone.outbox[0], membership: membership, now: start)
        tablet.write(dose(1), ["notes": .string("from the tablet")])
        tablet.flush(now: start + 10)

        early.receive(tablet.outbox[0], membership: membership, now: start + 20)
        early.receive(phone.outbox[0], membership: membership, now: start + 20)
        late.receive(phone.outbox[0], membership: membership, now: start + 20)
        late.receive(tablet.outbox[0], membership: membership, now: start + 20)
        #expect(early.store == late.store)
        #expect(early.store[dose(1)]?["notes"] == .string("from the tablet"))
    }

    @Test
    func `A forged creation and deletion never remove the owner's record`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        var first = SimulatedDevice(journal: journal, device: ownerB)
        var second = SimulatedDevice(journal: journal, device: ownerC)
        kiri.write(dose(1), ["amount": .double(100)])
        kiri.flush(now: start)
        let backdated = HybridTimestamp(millis: 0, counter: 0, device: readerPhone)
        let claim = SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: backdated)], created: backdated)
        let removal = SyncChange(record: dose(1), deleted: .init(millis: start + 5, counter: 0, device: readerPhone))
        let forged = SyncBatch(journal: journal, device: readerPhone, sequence: 1, changes: [claim, removal])

        first.receive(forged, membership: membership, now: start + 10)
        #expect(first.store[dose(1)] == nil)
        first.receive(kiri.outbox[0], membership: membership, now: start + 10)
        second.receive(kiri.outbox[0], membership: membership, now: start + 10)
        second.receive(forged, membership: membership, now: start + 10)
        #expect(first.store == second.store)
        #expect(first.store[dose(1)] == ["amount": .double(100)])
    }

    @Test
    func `A backdated creation never takes the owner's record`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        var otherPhone = SimulatedDevice(journal: journal, device: ownerC)
        kiri.write(dose(1), ["amount": .double(100), "notes": .null])
        kiri.flush(now: start)

        let backdated = HybridTimestamp(millis: 0, counter: 0, device: readerPhone)
        let claim = SyncChange(
            record: dose(1),
            fields: ["amount": .init(value: .double(999), stamp: backdated), "notes": .init(value: .string("mine"), stamp: backdated)],
            created: backdated,
        )
        let forged = SyncBatch(journal: journal, device: readerPhone, sequence: 1, changes: [claim])
        let edit = SyncChange(record: dose(1), fields: ["notes": .init(value: .string("still mine"), stamp: .init(
            millis: start + 50, counter: 0, device: readerPhone,
        ))])
        let followUp = SyncBatch(journal: journal, device: readerPhone, sequence: 2, changes: [edit])

        otherPhone.receive(forged, membership: membership, now: start + 100)
        otherPhone.receive(kiri.outbox[0], membership: membership, now: start + 100)
        otherPhone.receive(followUp, membership: membership, now: start + 100)
        kiri.receive(forged, membership: membership, now: start + 100)
        kiri.receive(followUp, membership: membership, now: start + 100)

        #expect(otherPhone.store == kiri.store)
        #expect(kiri.store[dose(1)] == ["amount": .double(100), "notes": .null])
    }

    @Test
    func `A device outside the journal changes nothing`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        let stamp = HybridTimestamp(millis: start, counter: 0, device: SyncDeviceID())
        let change = SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp)
        let batch = SyncBatch(journal: journal, device: stamp.device, sequence: 1, changes: [change])
        #expect(kiri.receive(batch, membership: membership, now: start) == .applied([], refused: 1))
        #expect(kiri.store.isEmpty)
    }

    @Test
    func `A reading with an exhausted counter is skipped on every device alike`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        let stamp = HybridTimestamp(millis: start, counter: .max, device: ownerB)
        let change = SyncChange(record: dose(1), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp)
        let batch = SyncBatch(journal: journal, device: ownerB, sequence: 1, changes: [change])
        #expect(kiri.receive(batch, membership: membership, now: start) == .refused)
        #expect(kiri.receive(batch, membership: membership, now: start) == .duplicate)
        #expect(kiri.store.isEmpty)
    }

    /// The reading sits an hour ahead with a counter one short of the limit. Kiri's clock moves
    /// past it, and what Kiri writes next must still pass every other clock's counter check.
    @Test
    func `A reading near the counter limit never gets the receiver's next writes refused`() {
        var kiri = SimulatedDevice(journal: journal, device: ownerA)
        var mac = SimulatedDevice(journal: journal, device: ownerB)
        let stamp = HybridTimestamp(
            millis: start + HybridClock.maxDriftMillis, counter: HybridClock.maxCounter - 1, device: readerPhone,
        )
        let change = SyncChange(record: dose(9), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp)
        let poisoned = SyncBatch(journal: journal, device: readerPhone, sequence: 1, changes: [change])
        kiri.receive(poisoned, membership: membership, now: start)

        kiri.write(dose(1), ["amount": .double(100)])
        kiri.flush(now: start + 1)
        let written = kiri.outbox[0].changes.flatMap(\.stamps)
        #expect(written.allSatisfy { $0 > stamp && $0.counter < HybridClock.maxCounter })
        mac.receive(kiri.outbox[0], membership: membership, now: start + 2)
        #expect(mac.store[dose(1)] == ["amount": .double(100)])
    }

    /// One reading is far ahead of the wall clock and another has a counter no clock makes. The
    /// batch is skipped for good whichever one a device meets first, so no device waits on it
    /// while another moves on to the sender's next batch.
    @Test
    func `An exhausted counter skips the batch whatever other readings it carries`() {
        let ahead = HybridTimestamp(millis: start + 10 * HybridClock.maxDriftMillis, counter: 0, device: readerPhone)
        let exhausted = HybridTimestamp(millis: start, counter: .max, device: readerPhone)
        let changes = [SyncChange(record: dose(1), deleted: ahead), SyncChange(record: dose(2), deleted: exhausted)]
        for order in [changes, Array(changes.reversed())] {
            var kiri = SimulatedDevice(journal: journal, device: ownerA)
            let batch = SyncBatch(journal: journal, device: readerPhone, sequence: 1, changes: order)
            #expect(kiri.receive(batch, membership: membership, now: start) == .refused)
        }
    }
}

/// SplitMix64, so a failing shuffle replays from its seed.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func next(upperBound: Int) -> Int {
        Int(next(upperBound: UInt64(upperBound)))
    }
}
