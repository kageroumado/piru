import CryptoKit
import Foundation
import GRDB
import SwiftData
import Synchronization
import Testing
@testable import Piru

/// A device: its journal store, its saved sync state and an engine over both. ``restart()`` makes
/// a new engine over the same store and state, as a relaunch after a crash does.
private final class Phone {
    let device = SyncDeviceID()
    let key = Curve25519.Signing.PrivateKey()
    let container: ModelContainer
    let state: SyncStateStore
    var engine: SyncEngine

    init(journal: UUID, membership: SyncMembership) throws {
        container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        state = try SyncStateStore(url: nil)
        engine = SyncEngine(
            container: container, state: state, codec: SignedSyncCodec(device: device, signingKey: key),
            membership: membership, journal: journal, device: device,
        )
    }

    func restart() {
        engine = SyncEngine(
            container: container, state: state, codec: engine.codec, membership: engine.membership,
            journal: engine.replica.journal, device: device,
        )
    }

    /// A context of the app's own, as the journal screens use.
    var app: ModelContext {
        ModelContext(container)
    }

    func doses() throws -> [DoseEntry] {
        try app.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.substance)]))
    }
}

/// Two or more phones of one owner, with the relay as a direct hand-over of each outbox.
private struct Household {
    let journal = UUID()
    let owner = UUID()
    var phones: [Phone] = []
    let now: Int64 = 1_800_000_000_000

    init(count: Int) throws {
        var keyless = SyncMembership(owner: owner)
        let made = try (0 ..< count).map { _ in try Phone(journal: journal, membership: keyless) }
        for phone in made {
            keyless.devices[phone.device] = .init(
                person: owner, signingKey: phone.key.publicKey.rawRepresentation, agreementKey: Data(),
            )
        }
        for phone in made {
            phone.engine.membership = keyless
        }
        phones = made
        for phone in made.dropFirst() {
            try reconcile(phone, with: made[0], at: 0)
        }
    }

    /// Adds a phone whose store already holds data, as one restored from a backup does.
    mutating func join(_ phone: Phone) {
        var membership = phones[0].engine.membership
        membership.devices[phone.device] = .init(
            person: owner, signingKey: phone.key.publicKey.rawRepresentation, agreementKey: Data(),
        )
        phones.append(phone)
        for each in phones {
            each.engine.membership = membership
        }
    }

    /// Captures on `from` and hands its whole outbox to `to`.
    func send(_ from: Phone, to: Phone, at offset: Int64) throws {
        try from.engine.captureLocalChanges(now: now + offset)
        for item in try from.engine.outbox() {
            _ = try to.engine.receive(item.envelope, now: now + offset)
        }
    }

    /// Runs the whole catch-up exchange from `initiator` to `responder`. Answers the number of
    /// envelopes that crossed.
    @discardableResult
    func reconcile(_ initiator: Phone, with responder: Phone, at offset: Int64) throws -> Int {
        var crossing = try [initiator.engine.startReconciliation(with: responder.device, now: now + offset)]
        var count = 0
        var toResponder = true
        while !crossing.isEmpty, count < 50 {
            count += crossing.count
            let receiver = toResponder ? responder : initiator
            crossing = try crossing.flatMap { try receiver.engine.receive($0, now: now + offset).map(\.envelope) }
            toResponder.toggle()
        }
        return count
    }
}

private nonisolated enum Crash: Error {
    case now
}

/// A fault that throws the second time a commit comes: a crash between a merge's two commits.
private nonisolated func crashOnSecondCommit() -> @Sendable (SyncStateStore.Step) throws -> Void {
    let commits = CommitCount()
    return { step in
        guard step == .commit else { return }
        if commits.next() == 2 { throw Crash.now }
    }
}

private final nonisolated class CommitCount: Sendable {
    private let value = Mutex(0)

    /// One more, answering the count.
    func next() -> Int {
        value.withLock { value in
            value += 1
            return value
        }
    }
}

@Suite("Sync engine: saved state and catch-up")
struct SyncEngineStateTests {
    @Test
    func `A batch survives a relaunch, and a relaunch sends nothing new`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        a.restart()
        try a.engine.captureLocalChanges(now: home.now + 1)
        #expect(try a.engine.outbox().map(\.sequence) == [1])
        for item in try a.engine.outbox() {
            _ = try b.engine.receive(item.envelope, now: home.now + 2)
        }
        #expect(try b.doses().map(\.substance) == ["Caffeine"])
        b.restart()
        try b.engine.captureLocalChanges(now: home.now + 3)
        #expect(try b.engine.outbox().isEmpty)
    }

    /// The crash the marker exists for: the store saved the merge, the ledger did not.
    @Test
    func `A crash between the store's save and the ledger's replays without echoing`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        let envelope = try #require(a.engine.outbox().first?.envelope)

        b.state.fault = crashOnSecondCommit()
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: home.now + 1) }
        b.state.fault = nil
        #expect(try b.doses().count == 1)
        #expect(try b.state.applying() != nil)

        b.restart()
        try b.engine.captureLocalChanges(now: home.now + 2)
        #expect(try b.engine.outbox().isEmpty)
        #expect(try b.state.applying() == nil)
        #expect(try b.state.inbox().isEmpty)
        #expect(try b.doses().map(\.amount) == [100])
    }

    /// The merged ledger is saved before the store, so finishing never merges the envelope again:
    /// the sender has left the journal since, and the merge still lands.
    @Test
    func `A crash after the store saved finishes even when the sender has since left`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        let envelope = try #require(a.engine.outbox().first?.envelope)
        b.state.fault = crashOnSecondCommit()
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: home.now + 1) }
        b.state.fault = nil
        b.engine.membership.devices[a.device] = nil
        b.restart()
        try b.engine.captureLocalChanges(now: home.now + 2)
        #expect(try b.engine.outbox().isEmpty)
        #expect(try b.state.applying() == nil)
        #expect(try b.doses().map(\.substance) == ["Caffeine"])
    }

    @Test
    func `A crash between the marker and the store's save writes the merge on relaunch`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        let envelope = try #require(a.engine.outbox().first?.envelope)
        b.state.fault = { if $0 == .storeSave { throw Crash.now } }
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: home.now + 1) }
        b.state.fault = nil
        #expect(try b.doses().isEmpty)
        #expect(try b.state.applying() != nil)
        b.restart()
        try b.engine.captureLocalChanges(now: home.now + 2)
        #expect(try b.doses().map(\.substance) == ["Caffeine"])
        #expect(try b.engine.outbox().isEmpty)
        #expect(try b.state.inbox().isEmpty)
    }

    @Test
    func `A crash before the store's save loses nothing and merges on the next call`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        let envelope = try #require(a.engine.outbox().first?.envelope)

        b.state.fault = { if $0 == .beginApplying { throw Crash.now } }
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: home.now + 1) }
        b.state.fault = nil
        #expect(try b.doses().isEmpty)
        try b.engine.processInbox(now: home.now + 2)
        #expect(try b.doses().map(\.substance) == ["Caffeine"])
        #expect(try b.state.inbox().isEmpty)
    }

    @Test
    func `A failed save of a capture keeps the edit for the next one, numbered once`() throws {
        let home = try Household(count: 1)
        let a = home.phones[0]
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        a.state.fault = { if $0 == .commit { throw Crash.now } }
        #expect(throws: Crash.self) { try a.engine.captureLocalChanges(now: home.now) }
        a.state.fault = nil
        try a.engine.captureLocalChanges(now: home.now + 1)
        try a.engine.captureLocalChanges(now: home.now + 2)
        #expect(try a.engine.outbox().map(\.sequence) == [1])
    }

    @Test
    func `A new phone catches up on a session, its doses and a deletion`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let context = a.app
        let session = Session(startDate: .now, title: "Friday")
        context.insert(session)
        for index in 0 ..< 230 {
            let entry = DoseEntry(substance: "Dose \(index)", amount: Double(index))
            entry.session = session
            context.insert(entry)
        }
        try context.save()
        try a.engine.captureLocalChanges(now: home.now)
        let gone = try #require(context.fetch(FetchDescriptor<DoseEntry>()).first { $0.substance == "Dose 3" })
        context.delete(gone)
        try context.save()

        let crossed = try home.reconcile(b, with: a, at: 10)
        #expect(crossed >= 4)
        #expect(try b.doses().count == 229)
        #expect(try b.doses().allSatisfy { $0.session?.id == session.id })
        #expect(try home.reconcile(b, with: a, at: 20) == 2)
        try b.engine.captureLocalChanges(now: home.now + 30)
        #expect(try b.engine.outbox().isEmpty)
    }

    /// A session's last-dose time is each device's own: a merged deletion of the latest dose moves
    /// it back to the dose before, and keeping it sends nothing.
    @Test
    func `A merged deletion of a session's latest dose moves its last-dose time back`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let context = a.app
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let session = Session(startDate: start, title: "Friday")
        context.insert(session)
        var latest: DoseEntry?
        for offset in [0.0, 3600, 7200] {
            let entry = DoseEntry(substance: "Caffeine", amount: 100, timestamp: start.addingTimeInterval(offset))
            entry.session = session
            context.insert(entry)
            latest = entry
        }
        session.refreshDoseBounds()
        try context.save()
        try home.send(a, to: b, at: 1)
        #expect(try Session.fetchForSync([session.id], in: b.app).first?.lastDoseDate == start.addingTimeInterval(7200))

        try context.delete(#require(latest))
        session.refreshDoseBounds()
        try context.save()
        try home.send(a, to: b, at: 2)

        #expect(try Session.fetchForSync([session.id], in: b.app).first?.lastDoseDate == start.addingTimeInterval(3600))
        try b.engine.captureLocalChanges(now: home.now + 3)
        #expect(try b.engine.outbox().isEmpty)
    }

    /// A favorite added again after its deletion was captured, with a catch-up starting before the
    /// next capture: the catch-up moves it to its next generation rather than removing it.
    @Test
    func `A favorite added again survives a catch-up that starts before the next capture`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let context = a.app
        let favorite = FavoriteSubstance(substance: "Caffeine")
        context.insert(favorite)
        try context.save()
        try home.send(a, to: b, at: 1)
        context.delete(favorite)
        try context.save()
        try home.send(a, to: b, at: 2)

        context.insert(FavoriteSubstance(substance: "Caffeine"))
        try context.save()
        try home.reconcile(a, with: b, at: 3)

        #expect(try FavoriteSubstance.fetchAllForSync(in: a.app).map(\.syncGeneration) == [1])
        try home.send(a, to: b, at: 4)
        #expect(try FavoriteSubstance.fetchAllForSync(in: b.app).map(\.substance) == ["Caffeine"])
    }

    /// A stock item already low when it reaches a new device was announced where it crossed its
    /// threshold; the recompute after the merge acknowledges it without a second alert.
    @Test
    func `A stock item that arrives low raises no alert on the receiving device`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let item = InventoryItem(substance: "Caffeine", lowStockThreshold: 5, baselineQuantity: 2)
        item.lowStockNotified = true
        a.app.insertAndSave(item)
        try home.send(a, to: b, at: 1)

        let context = b.app
        let fired = InventoryService.recompute(forSubstances: ["Caffeine"], in: context, notify: true)
        let received = try #require(InventoryItem.fetchForSync([item.id], in: context).first)
        #expect(fired.isEmpty)
        #expect(received.currentQuantity <= 5)
        #expect(received.lowStockNotified)
    }

    /// A phone restored from an older backup holds a dose the others have since edited, and one
    /// they never had. It sends nothing until it has caught up; then the newer edit wins and only
    /// the dose the others lack goes out.
    @Test
    func `A restored phone catches up before its own edits go out`() throws {
        var home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        a.app.insertAndSave(dose)
        try home.send(a, to: b, at: 1)
        let onB = b.app
        try #require(DoseEntry.fetchForSync([dose.id], in: onB).first).amount = 200
        try onB.save()
        try home.send(b, to: a, at: 2)

        let restored = try Phone(journal: home.journal, membership: a.engine.membership)
        let old = DoseEntry(substance: "Caffeine", amount: 100)
        old.id = dose.id
        restored.app.insertAndSave(old)
        restored.app.insertAndSave(DoseEntry(substance: "Only in the backup", amount: 5))
        home.join(restored)

        try restored.engine.captureLocalChanges(now: home.now + 3)
        #expect(try restored.engine.outbox().isEmpty)
        try home.reconcile(restored, with: a, at: 4)
        try restored.engine.captureLocalChanges(now: home.now + 5)
        #expect(try DoseEntry.fetchForSync([dose.id], in: restored.app).first?.amount == 200)
        try home.send(restored, to: a, at: 6)
        try home.send(restored, to: b, at: 6)
        for phone in [a, b] {
            #expect(try phone.doses().map(\.substance) == ["Caffeine", "Only in the backup"])
            #expect(try DoseEntry.fetchForSync([dose.id], in: phone.app).first?.amount == 200)
        }
    }

    /// A phone that joined a journal whose only other device is gone for good (a new phone
    /// restored from the old one's backup). It holds its edits while that device counts; once the
    /// device is removed there is nothing to catch up with, and its edits go out.
    @Test
    func `A phone stops waiting for its catch-up when its only other device is removed`() throws {
        var home = try Household(count: 1)
        let gone = home.phones[0]
        let restored = try Phone(journal: home.journal, membership: gone.engine.membership)
        restored.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        home.join(restored)
        try restored.engine.captureLocalChanges(now: home.now + 1)
        #expect(restored.engine.replica.awaitingCatchUp)
        #expect(try restored.engine.outbox().isEmpty)

        restored.engine.membership.devices[gone.device]?.retired = true
        try restored.engine.captureLocalChanges(now: home.now + 2)
        #expect(!restored.engine.replica.awaitingCatchUp)
        #expect(try !restored.engine.outbox().isEmpty)
    }

    @Test
    func `A batch from a phone not admitted yet waits, then merges once it is`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        let membership = b.engine.membership
        var without = membership
        without.devices[a.device] = nil
        b.engine.membership = without
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try home.send(a, to: b, at: 0)
        #expect(try b.doses().isEmpty)
        #expect(try b.state.inbox().count == 1)
        b.engine.membership = membership
        try b.engine.processInbox(now: home.now + 1)
        #expect(try b.doses().map(\.substance) == ["Caffeine"])
        #expect(try b.state.inbox().isEmpty)
    }

    @Test
    func `A tampered envelope is dropped and a forged sender refused`() throws {
        let home = try Household(count: 2)
        let (a, b) = (home.phones[0], home.phones[1])
        a.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        try a.engine.captureLocalChanges(now: home.now)
        let envelope = try #require(a.engine.outbox().first?.envelope)
        guard case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: envelope) else {
            Issue.record("Not a batch")
            return
        }
        var payload = signed.payload
        payload[payload.count / 2] ^= 1
        let tampered = try JSONEncoder().encode(SyncEnvelope.batch(.init(device: signed.device, payload: payload, signature: signed.signature)))
        _ = try b.engine.receive(tampered, now: home.now + 1)
        #expect(try b.doses().isEmpty)
        #expect(try b.state.inbox().isEmpty)

        let impostor = SignedSyncCodec(device: a.device, signingKey: Curve25519.Signing.PrivateKey())
        let genuine = try a.engine.startReconciliation(with: b.device, now: home.now + 2)
        let forged = try impostor.seal(SyncReconcile.summary(of: a.engine.replica, to: b.device, types: SyncStore.syncTypes))
        let misaddressed = try a.engine.codec.seal(SyncReconcile.summary(of: a.engine.replica, to: a.device, types: SyncStore.syncTypes))
        #expect(try b.engine.receive(misaddressed, now: home.now + 2).isEmpty)
        #expect(try !b.engine.receive(genuine, now: home.now + 2).isEmpty)
        #expect(try b.engine.receive(forged, now: home.now + 2).isEmpty)
    }

    /// Sam deletes a session Sam created that holds Kiri's dose; Kiri's phone crashes right after
    /// saving. The cleared session stays a waiting reference after relaunch, never a write.
    @Test
    func `A linked person's deletion replayed after a crash never clears the owner's reference`() throws {
        var home = try Household(count: 2)
        let (kiri, sam) = (home.phones[0], home.phones[1])
        let samPerson = UUID()
        var membership = kiri.engine.membership
        membership.devices[sam.device]?.person = samPerson
        membership.writers = [samPerson]
        kiri.engine.membership = membership
        sam.engine.membership = membership
        home.phones = [kiri, sam]

        let session = Session(startDate: .now, title: "Sam's night")
        session.id = SyncAuthorship.id(for: samPerson)
        sam.app.insertAndSave(session)
        try home.send(sam, to: kiri, at: 0)
        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        let context = kiri.app
        dose.session = try Session.fetchForSync([session.id], in: context).first
        context.insert(dose)
        try context.save()
        try kiri.engine.captureLocalChanges(now: home.now + 1)
        let filed = try kiri.engine.outbox().count

        let samContext = sam.app
        try samContext.delete(#require(Session.fetchForSync([session.id], in: samContext).first))
        try samContext.save()
        try sam.engine.captureLocalChanges(now: home.now + 2)
        let deletion = try #require(sam.engine.outbox().last?.envelope)
        kiri.state.fault = crashOnSecondCommit()
        #expect(throws: Crash.self) { _ = try kiri.engine.receive(deletion, now: home.now + 3) }
        kiri.state.fault = nil
        kiri.restart()
        try kiri.engine.captureLocalChanges(now: home.now + 4)
        #expect(try kiri.engine.outbox().count == filed)
        #expect(try DoseEntry.fetchForSync([dose.id], in: kiri.app).first?.session == nil)
        #expect(kiri.engine.replica.ledger[dose.syncKey]?.unapplied["session"]?.target == session.syncKey)
    }

    @Test
    func `Two linked people's phones never catch up with each other`() throws {
        let home = try Household(count: 3)
        let (sam, alex) = (home.phones[1], home.phones[2])
        let samPerson = UUID(), alexPerson = UUID()
        var membership = sam.engine.membership
        membership.devices[sam.device]?.person = samPerson
        membership.devices[alex.device]?.person = alexPerson
        membership.writers = [samPerson, alexPerson]
        for phone in home.phones {
            phone.engine.membership = membership
        }
        sam.app.insertAndSave(DoseEntry(substance: "Caffeine", amount: 100))
        #expect(try alex.engine.receive(sam.engine.startReconciliation(with: alex.device, now: home.now), now: home.now).isEmpty)
        let owner = home.phones[0]
        #expect(try !owner.engine.receive(sam.engine.startReconciliation(with: owner.device, now: home.now), now: home.now).isEmpty)
    }

    @Test
    func `A state file opened by another device starts over`() throws {
        let state = try SyncStateStore(url: nil)
        let journal = UUID(), device = SyncDeviceID(), owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        _ = replica.capture([SyncRecordKey(type: "dose", id: UUID()): ["amount": .double(1)]], membership: membership, now: 1)
        try state.commit(&replica, outbox: [(sequence: 1, envelope: Data([7]))])
        try state.enqueue(Data([9]), now: 5, verified: true)

        let copy = try state.load(journal: journal, device: SyncDeviceID())
        #expect(copy.ledger.records.isEmpty && copy.sentSequence == 0)
        #expect(try state.outbox().isEmpty && state.inbox().isEmpty)
        #expect(try state.load(journal: journal, device: device).ledger.records.isEmpty)
    }

    @Test
    func `The sync state folder is kept out of device backups`() throws {
        let folder = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try SyncStateStore(url: folder.appending(path: "state.sqlite"))
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test
    func `The inbox keeps the newest envelopes and drops old ones`() throws {
        let state = try SyncStateStore(url: nil)
        let now: Int64 = 1_800_000_000_000
        try state.enqueue(Data([1]), now: now - SyncStateStore.inboxMaxAgeMillis - 1, verified: true)
        for index in 0 ..< SyncStateStore.inboxMaxCount + 5 {
            try state.enqueue(Data([UInt8(index % 255)]), now: now, verified: true)
        }
        try state.pruneInbox(now: now)
        let left = try state.inbox()
        #expect(left.count == SyncStateStore.inboxMaxCount)
        #expect(left.allSatisfy { $0.received == now })
    }

    @Test
    func `A stranger's flood of envelopes never pushes out verified ones`() throws {
        let state = try SyncStateStore(url: nil)
        let now: Int64 = 1_800_000_000_000
        try state.enqueue(Data([1]), now: now, verified: true)
        for _ in 0 ..< 1000 {
            try state.enqueue(Data([2]), now: now, verified: false)
        }
        try state.enqueue(Data([3]), now: now - SyncStateStore.unverifiedMaxAgeMillis - 1, verified: false)
        try state.pruneInbox(now: now)
        let left = try state.inbox()
        #expect(left.count(where: { $0.envelope == Data([1]) }) == 1)
        #expect(left.count(where: { $0.envelope == Data([2]) }) == SyncStateStore.unverifiedMaxCount)
        #expect(!left.contains { $0.envelope == Data([3]) })
    }

    @Test
    func `A saved ledger reloads whole, waiting references included`() throws {
        let state = try SyncStateStore(url: nil)
        let journal = UUID(), device = SyncDeviceID(), owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        let entry = SyncRecordKey(type: "dose", id: UUID()), session = SyncRecordKey(type: "session", id: UUID())
        _ = replica.capture([entry: ["amount": .double(1), "session": .uuid(session.id)]], membership: membership, now: 1)
        replica.markUnapplied(entry, field: "session", storeValue: .null, mergedValue: nil, target: session)
        try state.commit(&replica)

        var loaded = try state.load(journal: journal, device: device)
        #expect(loaded.ledger == replica.ledger)
        #expect(loaded.header == replica.header)
        #expect(loaded.takeWaiting(on: session) == [SyncFieldRef(record: entry, field: "session")])
        #expect(try state.load(journal: UUID(), device: device).ledger.records.isEmpty)
    }

    @Test
    func `A sync state file reopens with everything in it`() throws {
        let url = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)/state.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let journal = UUID(), device = SyncDeviceID(), owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        _ = replica.capture([SyncRecordKey(type: "dose", id: UUID()): ["amount": .double(1)]], membership: membership, now: 1)
        do {
            let state = try SyncStateStore(url: url)
            try state.commit(&replica, outbox: [(sequence: 1, envelope: Data([7]))])
            try state.enqueue(Data([9]), now: 5, verified: true)
        }
        let reopened = try SyncStateStore(url: url)
        #expect(try reopened.load(journal: journal, device: device) == replica)
        #expect(try reopened.outbox().map(\.sequence) == [1])
        #expect(try reopened.inbox().map(\.envelope) == [Data([9])])
    }
}

private extension ModelContext {
    func insertAndSave(_ model: some PersistentModel) {
        insert(model)
        try? save()
    }
}

@Suite("Sync: waiting for the account's other device")
struct SyncSameAccountWaitTests {
    /// The line "Waiting for your other device" shows while `sameAccountSinceKey` is set. It goes
    /// when the first catch-up ends, and the admission stays awaited so a late welcome is taken.
    @Test
    func `The wait ends with the first catch-up and keeps the admission awaited`() throws {
        let suite = "sync-wait-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1_800_000_000.0, forKey: SyncCoordinator.sameAccountSinceKey)
        defaults.set("admission", forKey: "sync.sameAccount.admission")

        SyncCoordinator.endSameAccountWait(awaitingCatchUp: true, defaults: defaults)
        #expect(defaults.double(forKey: SyncCoordinator.sameAccountSinceKey) > 0)

        SyncCoordinator.endSameAccountWait(awaitingCatchUp: false, defaults: defaults)
        #expect(defaults.object(forKey: SyncCoordinator.sameAccountSinceKey) == nil)
        #expect(defaults.string(forKey: "sync.sameAccount.admission") == "admission")
    }
}

@Suite("Sync: joining over a record this device founded")
struct SyncInstallOverOwnFoundingTests {
    private static func identity() -> SyncIdentity {
        SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
    }

    @Test
    func `A welcome replaces a record founded here under the same journal id, and its state`() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sync-install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = UUID(), owner = UUID()
        let old = Self.identity(), restored = Self.identity()
        var theirs = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: old, name: "Old", platform: "iOS", now: 1,
        )
        try theirs.admit(
            restored.device, signingKey: restored.signingKey.publicKey.rawRepresentation,
            agreementKey: restored.agreementKey.publicKey.rawRepresentation, name: "New", platform: "iOS",
            by: old, now: 2,
        )
        let members = SyncMembershipStore(stateDirectory: directory)
        let mine = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: restored, name: "New", platform: "iOS", now: 1,
        )
        try members.save(mine)
        try members.oweWelcomes(to: [old.device], journal: journal)
        let stateFile = directory.appending(path: journal.uuidString).appending(path: "state.sqlite")
        var replica = try SyncStateStore(url: stateFile).load(journal: journal, device: restored.device)
        try SyncStateStore(url: stateFile).commit(&replica)
        let held = SyncCoordinator.stateFile("relay-held.json", journal: journal, in: directory)
        try Data("[]".utf8).write(to: held)
        let other = try SyncMembershipRecord.found(
            journal: UUID(), person: owner, identity: restored, name: "New", platform: "iOS", now: 1,
        )
        try members.save(other)
        #expect(mine.anchor != theirs.anchor)

        try members.install(theirs, device: restored.device, stateDirectory: directory)

        let installed = try #require(try members.record(for: journal))
        #expect(installed.anchor == theirs.anchor)
        #expect(try installed.resolve().isActive(restored.device))
        #expect(members.welcomesOwed(journal).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: held.path))
        #expect(try members.record(for: other.journal) == other)
        #expect(members.joinedJournal == journal)
        #expect(try SyncStateStore(url: stateFile).load(journal: journal, device: restored.device).awaitingCatchUp)
    }
}

/// A journal that was replaced (a restore, an undone merge) has each saved sync state reset before
/// sync starts again, and the replacement stays pending until every reset ran: a state left as
/// it was would merge the replaced journal into the one that replaced it.
@Suite("Sync: a replaced journal's saved state")
struct SyncReplacementResetTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "sync-replace-\(UUID().uuidString)")
    private let device = SyncDeviceID()

    private func stateFile(_ journal: UUID) -> URL {
        directory.appending(path: journal.uuidString).appending(path: "state.sqlite")
    }

    /// A saved state of `journal` holding one record, as a device that has synced leaves it.
    private func saveState(of journal: UUID) throws -> SyncReplica {
        let owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        _ = replica.capture([SyncRecordKey(type: "dose", id: UUID()): ["amount": .double(1)]], membership: membership, now: 1)
        try SyncStateStore(url: stateFile(journal)).commit(&replica)
        return replica
    }

    @Test
    func `Every saved state is reset, once or again, and a journal with none needs no identity`() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let synced = UUID(), linked = UUID(), neverSaved = UUID()
        _ = try saveState(of: synced)
        _ = try saveState(of: linked)

        #expect(SyncCoordinator.resetStates(of: [synced, linked, neverSaved], in: directory) { device } == .done)

        let reset = try [synced, linked].map { try SyncStateStore(url: stateFile($0)).load(journal: $0, device: device) }
        for replica in reset {
            #expect(replica.ledger.records.isEmpty)
            #expect(replica.awaitingCatchUp)
        }
        #expect(!FileManager.default.fileExists(atPath: stateFile(neverSaved).path))
        // A start that carries the same replacement out again changes nothing.
        #expect(SyncCoordinator.resetStates(of: [synced, linked], in: directory) { device } == .done)
        #expect(try [synced, linked].map { try SyncStateStore(url: stateFile($0)).load(journal: $0, device: device) } == reset)
        // Nothing to reset: the Keychain is never asked, locked or not.
        #expect(SyncCoordinator.resetStates(of: [neverSaved], in: directory) { throw SecretStorageError.deviceLocked } == .done)
    }

    @Test
    func `An identity that cannot be read stops the reset and leaves the saved state as it was`() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = UUID()
        let saved = try saveState(of: journal)

        #expect(SyncCoordinator.resetStates(of: [journal], in: directory) { throw SecretStorageError.deviceLocked } == .waits)
        #expect(SyncCoordinator.resetStates(of: [journal], in: directory) { throw SecretStorageError.failure(-1) } == .failed)

        #expect(try SyncStateStore(url: stateFile(journal)).load(journal: journal, device: device) == saved)
    }

    @Test
    func `A saved state that cannot be read as one stops the reset`() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = UUID()
        _ = try saveState(of: journal)
        try DatabaseQueue(path: stateFile(journal).path).write { db in
            try db.execute(sql: "UPDATE sync_header SET header = ?", arguments: [Data("{".utf8)])
        }

        #expect(SyncCoordinator.resetStates(of: [journal], in: directory) { device } == .failed)
    }

    /// A linked journal's file that is no database must not stop the owner's sync for good: no
    /// engine can start on such a file, so it holds nothing the replacement has to reset.
    @Test
    func `A file that is no database is left as it is and holds no reset back`() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let damaged = UUID(), synced = UUID()
        try FileManager.default.createDirectory(at: stateFile(damaged).deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data(repeating: 0x5A, count: 4096)
        try bytes.write(to: stateFile(damaged))
        _ = try saveState(of: synced)

        #expect(SyncCoordinator.resetStates(of: [damaged, synced], in: directory) { device } == .done)

        #expect(try Data(contentsOf: stateFile(damaged)) == bytes)
        let reset = try SyncStateStore(url: stateFile(synced)).load(journal: synced, device: device)
        #expect(reset.ledger.records.isEmpty)
        #expect(reset.awaitingCatchUp)
    }
}
