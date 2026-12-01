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
        let (outcome, _) = try store.receive(batch, into: &replica, membership: membership, now: now + 10)
        guard case .applied(_, refused: 0) = outcome else {
            Issue.record("Batch \(batch.sequence): \(outcome)")
            return
        }
    }
}
