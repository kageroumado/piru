import Foundation
import PortableData
import Testing

/// The sync engine's store side on PortableData: what the Android app syncs through.
@Suite("Sync between two stores")
struct SyncTests {
    let storeA = TestStore()
    let storeB = TestStore()
    let journal = UUID()
    let deviceA = SyncDeviceID()
    let deviceB = SyncDeviceID()
    let now: Int64 = 1_800_000_000_000

    let owner = UUID()

    var membership: SyncMembership {
        var membership = SyncMembership(owner: owner)
        for device in [deviceA, deviceB] {
            membership.devices[device] = .init(person: membership.owner, signingKey: Data(), agreementKey: Data())
        }
        return membership
    }

    @Test
    func `A failed remote save preserves pending local edits for retry`() throws {
        let context = try ModelContext(storeA.container())
        let entry = DoseEntry(substance: "Caffeine", amount: 100, notes: "local")
        context.insert(entry)
        for operation in ["INSERT", "UPDATE"] {
            try storeA.execute("""
            CREATE TRIGGER reject_remote_\(operation) BEFORE \(operation) ON portable_models
            WHEN json_extract(CAST(NEW.data AS TEXT), '$.notes') = 'remote'
            BEGIN SELECT RAISE(ABORT, 'injected sync save failure'); END
            """)
        }
        var replica = SyncReplica(journal: journal, device: deviceA)
        let before = replica
        let store = SyncStore(context: context)
        let stamp = HybridTimestamp(millis: now + 100, counter: 0, device: deviceB)
        let batch = SyncBatch(journal: journal, device: deviceB, sequence: 1, changes: [
            SyncChange(record: entry.syncKey, fields: ["notes": .init(value: .string("remote"), stamp: stamp)], created: stamp),
        ])
        #expect(throws: (any Error).self) { try store.merge(batch, into: &replica, membership: membership, now: now) }
        #expect(replica == before)
        #expect(try DoseEntry.fetchForSync([entry.id], in: context).first?.notes == "local")
        #expect(try DoseEntry.fetchForSync([entry.id], in: ModelContext(storeA.container())).first?.notes == "local")
        for operation in ["INSERT", "UPDATE"] {
            try storeA.execute("DROP TRIGGER reject_remote_\(operation)")
        }
        let retried = try store.merge(batch, into: &replica, membership: membership, now: now)
        #expect(retried.outgoing.first?.changes.first?.fields["notes"]?.value == .string("local"))
        #expect(try DoseEntry.fetchForSync([entry.id], in: context).first?.notes == "remote")
    }

    @Test
    func `The signed payload wire fixture is byte stable`() throws {
        let journal = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let sender = try SyncDeviceID(#require(UUID(uuidString: "00000000-0000-0000-0000-000000000002")))
        let key = try SyncRecordKey(type: "dose", id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000003")))
        let stamp = HybridTimestamp(millis: -1, counter: 0, device: sender)
        let batch = SyncBatch(journal: journal, device: sender, sequence: .max, changes: [
            SyncChange(record: key, fields: ["note": .init(value: .string("a/b\n😀"), stamp: stamp)], created: stamp),
        ])
        let wire = #"{"changes":[{"created":{"counter":0,"device":"00000000-0000-0000-0000-000000000002","millis":-1},"fields":{"note":{"stamp":{"counter":0,"device":"00000000-0000-0000-0000-000000000002","millis":-1},"value":{"s":"a/b\n😀"}}},"record":{"id":"00000000-0000-0000-0000-000000000003","type":"dose"}}],"device":"00000000-0000-0000-0000-000000000002","journal":"00000000-0000-0000-0000-000000000001","sequence":18446744073709551615}"#
        #expect(try batch.encodedPayload() == Data(wire.utf8))
        #expect(try SyncBatch.decodePayload(Data(wire.utf8)) == batch)
        let duplicate = wire.replacingOccurrences(of: "\"counter\":0", with: "\"counter\":1,\"counter\":0")
        #expect(throws: SyncBatch.DecodeError.self) { try SyncBatch.decodePayload(Data(duplicate.utf8)) }
    }

    @Test
    func `Scalar adapters enforce representability and rating ranges`() throws {
        let note = SessionNote()
        let invalid: [String: SyncValue] = [
            "shulgin": .int(5), "mood": .int(.min), "energy": .int(4),
            "social": .int(-4), "worked": .int(2), "heartRate": .double(1e300),
        ]
        for field in SessionNote.syncFields {
            guard let value = invalid[field.name] else { continue }
            #expect(!field.write(note, value), "\(field.name) accepted \(value)")
            #expect(field.read(note) == .null)
            #expect(field.write(note, .null))
        }
        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        let amount = try #require(DoseEntry.syncFields.first { $0.name == "amount" })
        for value in [Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude, Double(Int64.max)] {
            #expect(!amount.write(dose, .double(value)))
            #expect(dose.amount == 100)
        }
        for value in [0.0, 0.125, 100.0] {
            #expect(amount.write(dose, .double(value)))
            #expect(dose.amount == value)
        }
        let mood = try #require(SessionNote.syncFields.first { $0.name == "mood" })
        for value in -3 ... 3 {
            #expect(mood.write(note, .int(Int64(value))))
            #expect(note.mood == value)
        }
    }

    @Test
    func `A journal crosses, links, edits back and deletes`() throws {
        let contextA = try ModelContext(storeA.container()), contextB = try ModelContext(storeB.container())
        let session = Session(startDate: Date(timeIntervalSinceReferenceDate: 800_000_000.25), title: "Friday")
        let entry = DoseEntry(substance: "Caffeine", amount: 87.5, route: .insufflation, tags: ["a"])
        entry.session = session
        contextA.insert(session)
        contextA.insert(entry)
        try contextA.save()

        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let syncA = SyncStore(context: contextA), syncB = SyncStore(context: contextB)

        let doseFirst = try #require(replicaA.capture(syncA.observe([entry.syncKey]), membership: membership, now: now).batch)
        let sessionNext = try #require(replicaA.capture(syncA.observe([session.syncKey]), membership: membership, now: now + 1).batch)
        try receive(doseFirst, into: &replicaB, store: syncB)
        #expect(try DoseEntry.fetchAllForSync(in: contextB).first?.session == nil)
        try receive(sessionNext, into: &replicaB, store: syncB)
        #expect(try syncA.observeAll(ledger: replicaA.ledger) == syncB.observeAll(ledger: replicaB.ledger))
        #expect(try replicaB.capture(syncB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 2).batch == nil)

        let copy = try #require(DoseEntry.fetchAllForSync(in: contextB).first)
        #expect(copy.session?.id == session.id)
        copy.notes = "from B"
        try contextB.save()
        let edit = try #require(replicaB.capture(syncB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 3).batch)
        #expect(edit.changes.map { Set($0.fields.keys) } == [["notes"]])
        try receive(edit, into: &replicaA, store: syncA)
        #expect(entry.notes == "from B")

        contextA.delete(entry)
        try contextA.save()
        let deletion = try #require(replicaA.capture(syncA.observeAll(ledger: replicaA.ledger), membership: membership, now: now + 4).batch)
        try receive(deletion, into: &replicaB, store: syncB)
        #expect(try DoseEntry.fetchAllForSync(in: ModelContext(storeB.container())).isEmpty)
    }

    private func receive(_ batch: SyncBatch, into replica: inout SyncReplica, store: SyncStore) throws {
        let (outcome, _) = try store.merge(batch, into: &replica, membership: membership, now: now + 10)
        guard case .applied(_, refused: 0) = outcome else {
            Issue.record("Batch \(batch.sequence): \(outcome)")
            return
        }
    }
}

private extension SyncStore {
    /// Merges a batch and writes the result, the way a receiving device does: local edits to
    /// the records the batch touches are captured first, the merge is applied and saved
    /// (rolled back on failure, so pending edits survive for the next capture), and the
    /// references a merged deletion clears are captured after the save. `outgoing` holds what
    /// to send, in order.
    func merge(
        _ batch: SyncBatch, into replica: inout SyncReplica, membership: SyncMembership, now: Int64,
    ) throws -> (outcome: SyncReplica.ReceiveOutcome, outgoing: [SyncBatch]) {
        if context.hasChanges { try context.save() }
        var outgoing: [SyncBatch] = []
        var next = replica
        let touched = Set(batch.changes.map(\.record))
        if let pending = try next.capture(observe(touched), membership: membership, now: now).batch {
            outgoing += next.split(pending)
        }
        let outcome = next.merge(batch, membership: membership, now: now)
        guard case let .applied(applications, _) = outcome else {
            replica = next
            return (outcome, outgoing)
        }
        let causes: [SyncRecordKey: SyncCause]
        do {
            causes = try applyWithoutSaving(applications, to: &next)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        replica = next
        let observed = try observe(Set(causes.keys))
        if let followUp = replica.capture(observed, membership: membership, now: now, causes: causes).batch {
            outgoing += replica.split(followUp)
        }
        return (outcome, outgoing)
    }
}
