import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

private func makeIdentity() -> SyncIdentity {
    SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
}

private extension SyncMembershipRecord {
    mutating func admit(_ identity: SyncIdentity, person: UUID, by signer: SyncIdentity, now: Int64) throws {
        try admit(
            identity.device, person: person, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: signer, now: now,
        )
    }

    /// Signs a statement as `signer` the way a device that ignores the app's checks would, over
    /// the record's current frontier, and offers it to the record.
    mutating func forge(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, person: UUID?, keys: SyncIdentity? = nil,
        scope: SyncShareScope? = nil, admissionKey: Data? = nil, signer: SyncIdentity,
    ) throws {
        let statement = try SyncMembershipStatement(
            kind: kind, journal: journal, device: device, signer: signer.device, person: person,
            signingKey: keys?.signingKey.publicKey.rawRepresentation, agreementKey: keys?.agreementKey.publicKey.rawRepresentation,
            name: "", platform: "iOS", admissionKey: admissionKey,
            admissionAgreementKey: admissionKey.map { _ in Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation },
            scope: scope?.rawValue, at: 50, seen: resolve().frontier,
        )
        _ = try insert(SignedSyncMembershipStatement.sign(statement, with: signer.signingKey))
    }
}

/// Kiri's journal on her Mac and phone, shared with Sam, whose phone is admitted.
private struct SharedJournal {
    let mac = makeIdentity(), phone = makeIdentity(), samPhone = makeIdentity()
    let kiri = UUID(), sam = UUID(), journal = UUID()
    var record: SyncMembershipRecord

    init(scope: SyncShareScope = .everything) throws {
        record = try .found(journal: journal, person: kiri, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admit(phone, person: kiri, by: mac, now: 2)
        try record.share(with: sam, scope: scope, by: mac, now: 3)
        try record.admit(samPhone, person: sam, by: mac, now: 4)
    }

    /// What a forged statement must leave as it was.
    struct Outcome: Equatable {
        let membership: SyncMembership
        let active: Set<SyncDeviceID>
        let admissionKeys: Set<SyncDeviceID>
        let scopes: [UUID: SyncShareScope?]
    }

    func outcome() throws -> Outcome {
        let resolved = try record.resolve()
        return Outcome(
            membership: resolved.membership, active: Set(resolved.active.map(\.device)),
            admissionKeys: Set(resolved.admissionKeys.keys), scopes: resolved.shares.mapValues(\.scope),
        )
    }
}

@Suite("Sync linked people: membership (rule 7)")
struct SyncLinkedMembershipTests {
    @Test
    func `Sharing makes the person a reader and writer, and their devices recipients`() throws {
        let home = try SharedJournal(scope: .sessions)
        let resolved = try home.record.resolve()
        #expect(resolved.membership.readers == [home.sam: .sessions])
        #expect(resolved.membership.writers == [home.sam])
        #expect(resolved.membership.scope(of: home.samPhone.device) == .sessions)
        #expect(resolved.membership.scope(of: home.phone.device) == .everything)
        #expect(resolved.ownerDevices.map(\.device) == [home.mac.device, home.phone.device])
        #expect(resolved.membership.recipients(besides: home.mac.device).contains(home.samPhone.device))
    }

    @Test
    func `A linked device admits and removes its own person's devices`() throws {
        var home = try SharedJournal()
        let samTablet = makeIdentity()
        try home.record.admit(samTablet, person: home.sam, by: home.samPhone, now: 10)
        #expect(try home.record.resolve().isActive(samTablet.device))
        try home.record.remove(samTablet.device, by: home.samPhone, now: 11)
        #expect(try !home.record.resolve().isActive(samTablet.device))
    }

    /// Sam's own journal decides which of Sam's devices stay in Kiri's: a device Sam removed, or
    /// one Sam's journal holds under another person, goes at once; one Sam's journal has never
    /// seen goes a grace period after this device first found it, however its admission is dated.
    /// The grace covers a device that just joined Sam's journal and was admitted to Kiri's before
    /// this one heard.
    @Test
    func `A reader's device leaves the sharer's journal once its own journal stops vouching for it`() throws {
        var home = try SharedJournal()
        let samTablet = makeIdentity(), samOld = makeIdentity(), stranger = makeIdentity()
        let someoneElse = makeIdentity(), futureDated = makeIdentity()
        var own = try SyncMembershipRecord.found(
            journal: UUID(), person: home.sam, identity: home.samPhone, name: "Phone", platform: "iOS", now: 1,
        )
        try own.admit(samTablet, person: home.sam, by: home.samPhone, now: 2)
        try own.admit(samOld, person: home.sam, by: home.samPhone, now: 3)
        try own.remove(samOld.device, by: home.samPhone, now: 4)
        try own.admit(someoneElse, person: UUID(), by: home.samPhone, now: 5)
        let admitted: Int64 = 1_000_000
        for device in [samTablet, samOld, stranger, someoneElse] {
            try home.record.admit(device, person: home.sam, by: home.samPhone, now: admitted)
        }
        try home.record.admit(futureDated, person: home.sam, by: home.samPhone, now: .max / 2)
        let linked = try home.record.resolve(), ownResolved = try own.resolve()
        let grace = SyncCoordinator.unknownOwnDeviceGraceMillis

        func outdated(at now: Int64, seen: [SyncDeviceID: Int64]) -> Set<SyncDeviceID> {
            Set(SyncCoordinator.outdatedOwnDevices(in: linked, person: home.sam, own: ownResolved, firstSeen: seen, now: now))
        }
        let found = admitted + 1
        let seen = SyncCoordinator.firstSeen(in: linked, person: home.sam, own: ownResolved, known: [:], now: found)
        #expect(Set(seen.keys) == [stranger.device, futureDated.device])
        #expect(outdated(at: found, seen: seen) == [samOld.device, someoneElse.device])
        let later = found + grace + 1
        let kept = SyncCoordinator.firstSeen(in: linked, person: home.sam, own: ownResolved, known: seen, now: later)
        #expect(kept == seen)
        #expect(outdated(at: later, seen: kept) == [samOld.device, someoneElse.device, stranger.device, futureDated.device])
    }

    /// Every statement rule 7 forbids a linked device, each signed as one that ignores the app's
    /// own checks would: none of them changes who is in the journal or what anyone reads.
    @Test(arguments: [
        "admit an owner device", "admit another person's device", "remove an owner device", "rekey",
        "share with someone else", "widen its own scope", "stop sharing with itself", "found",
    ])
    func `A linked device's forbidden statement is refused`(_ forgery: String) throws {
        var home = try SharedJournal(scope: .sessions)
        let before = try home.outcome()
        let stranger = makeIdentity()
        let signer = home.samPhone
        switch forgery {
        case "admit an owner device":
            try home.record.forge(.admit, about: stranger.device, person: home.kiri, keys: stranger, signer: signer)
        case "admit another person's device":
            try home.record.forge(.admit, about: stranger.device, person: UUID(), keys: stranger, signer: signer)
        case "remove an owner device":
            try home.record.forge(.remove, about: home.phone.device, person: nil, signer: signer)
        case "rekey":
            try home.record.forge(
                .rekey, about: signer.device, person: nil,
                admissionKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation, signer: signer,
            )
        case "share with someone else":
            try home.record.forge(.share, about: signer.device, person: UUID(), scope: .everything, signer: signer)
        case "widen its own scope":
            try home.record.forge(.share, about: signer.device, person: home.sam, scope: .everything, signer: signer)
        case "stop sharing with itself":
            try home.record.forge(.stop, about: signer.device, person: home.sam, signer: signer)
        default:
            try home.record.forge(.found, about: signer.device, person: home.sam, keys: signer, signer: signer)
        }
        #expect(try home.outcome() == before)
    }

    @Test
    func `An owner device's statements bind whoever the person is`() throws {
        var home = try SharedJournal()
        let alexPhone = makeIdentity(), alex = UUID()
        try home.record.share(with: alex, scope: .everything, by: home.phone, now: 20)
        try home.record.admit(alexPhone, person: alex, by: home.phone, now: 21)
        let resolved = try home.record.resolve()
        #expect(resolved.membership.readers[alex] == .everything)
        #expect(resolved.isActive(alexPhone.device))
    }

    @Test
    func `A linked device's statements count only for its own person`() throws {
        var home = try SharedJournal()
        let alexPhone = makeIdentity(), alex = UUID()
        try home.record.share(with: alex, scope: .everything, by: home.mac, now: 20)
        try home.record.admit(alexPhone, person: alex, by: home.mac, now: 21)
        let before = try home.outcome()
        try home.record.forge(.remove, about: alexPhone.device, person: nil, signer: home.samPhone)
        try home.record.forge(.admit, about: makeIdentity().device, person: alex, keys: makeIdentity(), signer: home.samPhone)
        #expect(try home.outcome() == before)
    }

    @Test
    func `Stopping retires the person's devices and their statements stop counting`() throws {
        var home = try SharedJournal()
        try home.record.stopSharing(with: home.sam, by: home.phone, now: 30)
        let stopped = try home.record.resolve()
        #expect(stopped.shares[home.sam]?.scope == nil)
        #expect(stopped.membership.devices[home.samPhone.device]?.retired == true)
        #expect(stopped.membership.writers.contains(home.sam))
        #expect(stopped.membership.recipients(besides: home.mac.device) == [home.phone.device])
        #expect(home.record.stopNotice(for: home.sam) != nil)

        let before = try home.outcome()
        let samTablet = makeIdentity()
        try home.record.forge(.admit, about: samTablet.device, person: home.sam, keys: samTablet, signer: home.samPhone)
        #expect(try home.outcome() == before)

        try home.record.share(with: home.sam, scope: .sessions, by: home.mac, now: 40)
        let again = try home.record.resolve()
        #expect(again.membership.readers[home.sam] == .sessions)
        #expect(again.membership.devices[home.samPhone.device]?.retired == false)
    }

    @Test
    func `A linked person admits at most sixteen of their devices`() throws {
        var home = try SharedJournal()
        for index in 0 ..< SyncMembershipRecord.maxLinkedDevices + 2 {
            try? home.record.admit(makeIdentity(), person: home.sam, by: home.samPhone, now: 100 + Int64(index))
        }
        let count = try home.record.resolve().active.count { $0.person == home.sam }
        #expect(count == SyncMembershipRecord.maxLinkedDevices)
    }

    @Test
    func `Only an owner device signs a share or a stop`() throws {
        var home = try SharedJournal()
        #expect(throws: (any Error).self) { try home.record.share(with: UUID(), scope: .everything, by: home.samPhone, now: 50) }
        #expect(throws: (any Error).self) { try home.record.stopSharing(with: home.sam, by: home.samPhone, now: 50) }
    }

    @Test
    func `A merge drops a linked device's overreach before it is stored`() throws {
        let home = try SharedJournal()
        var incoming = home.record
        try incoming.forge(.remove, about: home.phone.device, person: nil, signer: home.samPhone)
        let forged = Set(incoming.statements.keys).subtracting(home.record.statements.keys)
        #expect(forged.count == 1)
        var mine = home.record
        mine.merge(mine.withoutLinkedOverreach(incoming))
        #expect(Set(mine.statements.keys).isDisjoint(with: forged))
    }
}

@Suite("Sync linked people: authorship")
struct SyncAuthorshipTests {
    @Test
    func `An id is bound to the person it was made for and no other`() {
        let sam = UUID(), alex = UUID()
        for _ in 0 ..< 100 {
            let id = SyncAuthorship.id(for: sam)
            #expect(SyncAuthorship.isBound(id, to: sam))
            #expect(!SyncAuthorship.isBound(id, to: alex))
            #expect(!SyncAuthorship.isBound(UUID(), to: sam))
        }
    }

    @Test
    func `A linked writer may create only records bound to them; the owner any`() {
        let owner = UUID(), sam = UUID()
        var membership = SyncMembership(owner: owner)
        membership.writers = [sam]
        let stamp = HybridTimestamp(millis: 1, counter: 0, device: SyncDeviceID())
        func change(_ id: UUID) -> SyncChange {
            SyncChange(record: SyncRecordKey(type: "dose", id: id), fields: ["amount": .init(value: .double(1), stamp: stamp)], created: stamp)
        }
        var ledger = SyncLedger()
        func refused(_ result: SyncLedger.MergeResult) -> Bool {
            if case .refused = result { true } else { false }
        }
        #expect(refused(ledger.merge(change(UUID()), by: sam, in: membership)))
        #expect(refused(ledger.merge(change(SyncAuthorship.id(for: owner)), by: sam, in: membership)))
        #expect(!refused(ledger.merge(change(SyncAuthorship.id(for: sam)), by: sam, in: membership)))
        #expect(!refused(ledger.merge(change(UUID()), by: owner, in: membership)))
    }
}

@Suite("Sync linked people: the link between two paired people")
struct SyncPersonLinkTests {
    @Test
    func `Both paired devices name the same mailbox, and only theirs`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make(), mallory = ShareIdentity.make()
        let fromSam = try SyncPersonLink.mailbox(to: kiri.personID, identity: sam, peerKey: kiri.publicKey)
        let kiriReads = try SyncPersonLink.mailbox(to: kiri.personID, identity: kiri, peerKey: sam.publicKey)
        #expect(fromSam == kiriReads)
        #expect(try SyncPersonLink.mailbox(to: sam.personID, identity: kiri, peerKey: sam.publicKey) != fromSam)
        #expect(try SyncPersonLink.mailbox(to: kiri.personID, identity: mallory, peerKey: kiri.publicKey) != fromSam)
    }

    @Test
    func `An invite opens only for its recipient, from the person paired with`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make(), mallory = ShareIdentity.make()
        let home = try SharedJournal()
        let invite = SyncPersonLink.Invite(id: UUID(), journal: home.journal, record: home.record, scope: .everything)
        let blob = try SyncPersonLink.seal(.invite(invite), from: sam, to: kiri.personID, key: kiri.publicKey)
        #expect(SyncSealedEnvelope.bucket(for: blob.count) == blob.count)
        let opened = try SyncPersonLink.open(blob, with: kiri, from: sam.personID, key: sam.publicKey.rawRepresentation)
        #expect(opened == .invite(invite))
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(blob, with: mallory, from: sam.personID, key: sam.publicKey.rawRepresentation)
        }
        let forged = try SyncPersonLink.seal(.invite(invite), from: mallory, to: kiri.personID, key: kiri.publicKey)
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(forged, with: kiri, from: sam.personID, key: sam.publicKey.rawRepresentation)
        }
    }
}

/// A device with its own store, state and relay transport.
private final class LinkedPhone {
    let identity = makeIdentity()
    let container: ModelContainer
    let engine: SyncEngine
    var transport: SyncRelayTransport

    init(journal: UUID, membership: SyncMembership, relay: FakeRelay) throws {
        container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        engine = try SyncEngine(
            container: container, state: SyncStateStore(url: nil), codec: identity.codec, membership: membership,
            journal: journal, device: identity.device,
        )
        transport = SyncRelayTransport(base: relay.base, identity: identity, membership: membership)
        transport.session = RelayStub.session()
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
    }

    var app: ModelContext {
        ModelContext(container)
    }

    func use(_ membership: SyncMembership) {
        engine.membership = membership
        transport.membership = membership
    }

    /// Captures, then sends the outbox to every audience, as the coordinator does.
    func send(now: Int64) async throws {
        try engine.captureLocalChanges(now: now)
        try await SyncOutboxDelivery.send(
            engine.outbox(), to: SyncCoordinator.audiences(of: engine, stateDirectory: nil), over: transport,
            acknowledge: { try self.engine.acknowledge(sequence: $0) },
        )
    }

    /// Sends what a linked device logs to the sharer's devices and its own person's.
    func sendAsReader(now: Int64, person: UUID) async throws {
        try engine.captureLocalChanges(now: now)
        let me = identity.device
        let recipients = engine.membership.devices.filter { device, member in
            device != me && !member.retired && (member.person == engine.membership.owner || member.person == person)
        }.map(\.key).sorted()
        try await SyncOutboxDelivery.send(
            engine.outbox(), to: recipients, over: transport, undelivered: SyncUndeliveredStore(),
            acknowledge: { try self.engine.acknowledge(sequence: $0) },
        )
    }

    func receive(now: Int64) async throws {
        let arrived = try await transport.incoming()
        for item in arrived {
            _ = try engine.receive(item.envelope, now: now)
        }
        try await transport.acknowledge(arrived.map(\.id))
    }

    func doses() throws -> [DoseEntry] {
        try app.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.substance)]))
    }
}

@Suite("Sync linked people: end to end over a relay", .serialized)
struct SyncLinkedEndToEndTests {
    private let now: Int64 = 1_800_000_000_000

    /// Sam shares his journal with Kiri through the relay: the invite and accept travel between
    /// their paired identities, Sam's phone admits Kiri's, each logs into the journal, Kiri's
    /// edit of Sam's dose is refused, and after Stop Sharing nothing new reaches Kiri.
    @Test
    func `Share, log on each side, keep edit rights, and stop`() async throws {
        let relay = FakeRelay()
        let samPair = ShareIdentity.make(), kiriPair = ShareIdentity.make()
        let journal = UUID(), samPerson = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let samMac = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let kiriPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var record = try SyncMembershipRecord.found(
            journal: journal, person: samPerson, identity: samPhone.identity, name: "Sam's iPhone", platform: "iOS", now: 1,
        )
        try record.admit(
            samMac.identity.device, person: samPerson, signingKey: samMac.identity.signingKey.publicKey.rawRepresentation,
            agreementKey: samMac.identity.agreementKey.publicKey.rawRepresentation, name: "Mac", platform: "macOS",
            by: samPhone.identity, now: 2,
        )

        // Share My Journal: the share, then the invite through the link mailbox.
        try record.share(with: kiriPair.personID, scope: .everything, by: samPhone.identity, now: 3)
        let invite = SyncPersonLink.Invite(id: UUID(), journal: journal, record: record, scope: .everything)
        try await samPhone.transport.send(
            blob: SyncPersonLink.seal(.invite(invite), from: samPair, to: kiriPair.personID, key: kiriPair.publicKey),
            toMailboxes: [SyncPersonLink.mailbox(to: kiriPair.personID, identity: samPair, peerKey: kiriPair.publicKey)],
        )
        let kiriInbox = try linkInbox(for: kiriPhone, pair: kiriPair, peer: samPair, relay: relay)
        let received = try await kiriInbox.inbox(after: nil, wait: 0)
        #expect(received.count == 1)
        let opened = try SyncPersonLink.open(
            #require(Data(base64URLEncoded: received[0].blob)), with: kiriPair, from: samPair.personID,
            key: samPair.publicKey.rawRepresentation,
        )
        guard case let .invite(arrived) = opened else { Issue.record("not an invite"); return }
        #expect(try arrived.record.resolve().shares[kiriPair.personID]?.scope == .everything)

        // The accept names Kiri's phone; Sam's phone admits it under Kiri's pairing id.
        let party = SyncPersonLink.Party(
            device: kiriPhone.identity.device, signingKey: kiriPhone.identity.signingKey.publicKey.rawRepresentation,
            agreementKey: kiriPhone.identity.agreementKey.publicKey.rawRepresentation, name: "Kiri's iPhone", platform: "iOS",
        )
        try await kiriPhone.transport.send(
            blob: SyncPersonLink.seal(
                .accept(.init(invite: arrived.id, journal: journal, devices: [party])), from: kiriPair, to: samPair.personID,
                key: samPair.publicKey,
            ),
            toMailboxes: [SyncPersonLink.mailbox(to: samPair.personID, identity: kiriPair, peerKey: samPair.publicKey)],
        )
        let samInbox = try linkInbox(for: samPhone, pair: samPair, peer: kiriPair, relay: relay)
        let answers = try await samInbox.inbox(after: nil, wait: 0)
        guard case let .accept(accept) = try SyncPersonLink.open(
            #require(Data(base64URLEncoded: answers.first?.blob ?? "")), with: samPair, from: kiriPair.personID,
            key: kiriPair.publicKey.rawRepresentation,
        ) else { Issue.record("not an accept"); return }
        for device in accept.devices {
            try record.admit(
                device.device, person: kiriPair.personID, signingKey: device.signingKey, agreementKey: device.agreementKey,
                name: device.name, platform: device.platform, by: samPhone.identity, now: 4,
            )
        }
        let shared = try record.resolve().membership
        for phone in [samPhone, samMac, kiriPhone] {
            phone.use(shared)
        }
        // Each new device's first catch-up, with one of the owner's devices.
        try catchUp(samMac, with: samPhone, now: now)
        try catchUp(kiriPhone, with: samPhone, now: now)

        // Sam logs a dose: both of Sam's other devices and Kiri's phone get it.
        let samDose = DoseEntry(substance: "Caffeine", amount: 100)
        samPhone.app.saving(samDose)
        try await samPhone.send(now: now)
        try await kiriPhone.receive(now: now + 1)
        try await samMac.receive(now: now + 1)
        #expect(try kiriPhone.doses().map(\.substance) == ["Caffeine"])
        #expect(try samMac.doses().map(\.substance) == ["Caffeine"])

        // Kiri logs one into the mirror: its id is bound to Kiri, and it reaches Sam's devices.
        kiriPhone.app.saving(DoseEntry(substance: "Theanine", amount: 200))
        try await kiriPhone.sendAsReader(now: now + 2, person: kiriPair.personID)
        try await samPhone.receive(now: now + 3)
        try await samMac.receive(now: now + 3)
        let theanine = try #require(samPhone.doses().first { $0.substance == "Theanine" })
        #expect(SyncAuthorship.isBound(theanine.id, to: kiriPair.personID))
        #expect(try samMac.doses().count == 2)

        // Kiri's edit of Sam's dose stays on Kiri's phone; Sam's edit of Kiri's dose lands.
        let kiriContext = kiriPhone.app
        try #require(DoseEntry.fetchForSync([samDose.id], in: kiriContext).first).amount = 999
        try kiriContext.save()
        try await kiriPhone.sendAsReader(now: now + 4, person: kiriPair.personID)
        try await samPhone.receive(now: now + 5)
        #expect(try DoseEntry.fetchForSync([samDose.id], in: samPhone.app).first?.amount == 100)
        let samContext = samPhone.app
        try #require(DoseEntry.fetchForSync([theanine.id], in: samContext).first).amount = 250
        try samContext.save()
        try await samPhone.send(now: now + 6)
        try await kiriPhone.receive(now: now + 7)
        #expect(try DoseEntry.fetchForSync([theanine.id], in: kiriPhone.app).first?.amount == 250)

        // Stop Sharing: Kiri's phone is retired, and Sam's next dose reaches only Sam's Mac.
        try record.stopSharing(with: kiriPair.personID, by: samPhone.identity, now: 8)
        let stopped = try record.resolve().membership
        samPhone.use(stopped)
        samMac.use(stopped)
        #expect(try SyncCoordinator.audiences(of: samPhone.engine, stateDirectory: nil).flatMap(\.recipients) == [samMac.identity.device])
        samPhone.app.saving(DoseEntry(substance: "Melatonin", amount: 1))
        try await samPhone.send(now: now + 9)
        try await kiriPhone.receive(now: now + 10)
        try await samMac.receive(now: now + 10)
        #expect(try !kiriPhone.doses().contains { $0.substance == "Melatonin" })
        #expect(try samMac.doses().contains { $0.substance == "Melatonin" })
    }

    /// Sessions together: a session not marked shared, and its doses, never reach Kiri, in a live
    /// batch or a catch-up; a shared one does.
    @Test
    func `Sessions together never seals an unshared session to the reader`() async throws {
        let relay = FakeRelay()
        let journal = UUID(), samPerson = UUID(), kiri = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let kiriPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var membership = SyncMembership(owner: samPerson)
        membership.devices[samPhone.identity.device] = samPhone.identity.member(person: samPerson)
        membership.devices[kiriPhone.identity.device] = kiriPhone.identity.member(person: kiri)
        membership.writers = [kiri]
        membership.readers = [kiri: .sessions]
        samPhone.use(membership)
        kiriPhone.use(membership)

        let context = samPhone.app
        let alone = Session(startDate: .now, title: "Alone")
        let together = Session(startDate: .now, title: "Together")
        together.sharedExperienceID = UUID()
        context.insert(alone)
        context.insert(together)
        let private1 = DoseEntry(substance: "Private", amount: 1)
        private1.session = alone
        let shared1 = DoseEntry(substance: "Shared", amount: 1)
        shared1.session = together
        context.insert(private1)
        context.insert(shared1)
        try context.save()

        try await samPhone.send(now: now)
        try await kiriPhone.receive(now: now + 1)
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])
        #expect(try Session.fetchAllForSync(in: kiriPhone.app).map(\.title) == ["Together"])

        // A catch-up opened by Kiri's phone carries the same view.
        try catchUp(kiriPhone, with: samPhone, now: now + 2)
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])
        #expect(try Session.fetchAllForSync(in: kiriPhone.app).map(\.title) == ["Together"])
    }

    /// Runs a whole catch-up from `initiator` to `responder`, handing envelopes over directly.
    private func catchUp(_ initiator: LinkedPhone, with responder: LinkedPhone, now: Int64) throws {
        var crossing = try [initiator.engine.startReconciliation(with: responder.identity.device, now: now)]
        var toResponder = true
        var rounds = 0
        while !crossing.isEmpty, rounds < 20 {
            let receiver = toResponder ? responder : initiator
            crossing = try crossing.flatMap { try receiver.engine.receive($0, now: now).map(\.envelope) }
            toResponder.toggle()
            rounds += 1
        }
    }

    private func linkInbox(
        for phone: LinkedPhone, pair: ShareIdentity, peer: ShareIdentity, relay: FakeRelay,
    ) throws -> SyncRelayTransport {
        var inbox = try SyncRelayTransport(
            base: relay.base,
            identity: SyncIdentity(
                device: phone.identity.device,
                signingKey: SyncPersonLink.mailboxKey(to: pair.personID, identity: pair, peerKey: peer.publicKey),
                agreementKey: phone.identity.agreementKey,
            ),
            membership: SyncMembership(owner: UUID()),
        )
        inbox.session = RelayStub.session()
        inbox.clockOffset = SyncRelayClockOffset()
        return inbox
    }
}

/// The 11-16 invariant: a journal shared with the owner is mirrored into the sharer's profile
/// store, which is never the active journal. Every path that reads the owner's doses (curves,
/// interactions, insights, widgets and the Live Activity through the dose log of the active
/// store; check-ins, reminders and inventory through a logged batch's bookkeeping) is checked
/// here against a dose in the mirror.
@Suite("Sync linked people: the mirror", .serialized)
@MainActor
struct SyncLinkedMirrorTests {
    private func pairedDirectory() throws -> (ProfileDirectory, SyncLinkedJournal) {
        let (directory, _) = try makeScratchProfileDirectory()
        let sam = ShareIdentity.make()
        let person = try directory.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: directory.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: person.id, me: UUID(), sharerName: "Sam", sharerKey: sam.publicKey.rawRepresentation,
        )
        return (directory, link)
    }

    @Test
    func `A mirror is never the active journal, and the owner's dose log never holds its doses`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()
        let own = directory.activeContainer.mainContext
        own.insert(DoseEntry(substance: "Kiri's", amount: 1))
        try own.save()

        #expect(directory.activate(link.sharer) == nil)
        #expect(!directory.profiles.map(\.id).contains(link.sharer))
        #expect(DoseLogEntries.shared.entries(in: own).map(\.substance) == ["Kiri's"])
        #expect(try own.fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Kiri's"])
    }

    @Test
    func `A dose logged into a mirror takes no check-in, reminder, inventory or Live Activity`() {
        let sharer = UUID()
        let link = SyncLinkedJournal(journal: UUID(), sharer: sharer, me: UUID(), sharerName: "Sam", sharerKey: Data())
        SyncLinkedSharers.record([link])
        defer { SyncLinkedSharers.record([]) }
        #expect(!DoseLogService.takesBookkeeping(sharer))
        #expect(DoseLogService.takesBookkeeping(UUID()))
        #expect(ProfileScope.$pinned.withValue(sharer) { !ProfileScope.isActive })
    }

    @Test
    func `Starting a mirror empties the sessions shared one at a time`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        mirror.mainContext.insert(Session(startDate: .now, title: "Shared once"))
        mirror.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 1))
        try mirror.mainContext.save()
        try SyncLinkedMirror.startMirror(link, directory: directory)
        let check = ModelContext(mirror)
        #expect(try check.fetch(FetchDescriptor<Session>()).isEmpty)
        #expect(try check.fetch(FetchDescriptor<DoseEntry>()).isEmpty)
    }

    @Test
    func `Ending a mirror keeps the owner's own entries as a local profile`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        let mine = DoseEntry(substance: "Mine", amount: 1)
        mine.id = SyncAuthorship.id(for: link.me)
        mirror.mainContext.insert(mine)
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()

        let kept = try #require(try SyncLinkedMirror.endMirror(link, directory: directory))
        #expect(kept.name == "Sam")
        #expect(directory.profiles.contains { $0.id == kept.id })
        let keptStore = try #require(directory.container(for: kept.id, writable: true))
        #expect(try ModelContext(keptStore).fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Mine"])
        #expect(try ModelContext(mirror).fetch(FetchDescriptor<DoseEntry>()).isEmpty)
    }
}

@Suite("Sync linked people: shuffled runs")
struct SyncLinkedShuffleTests {
    /// Two owner devices and a linked person write in a random order for each seed, the linked
    /// person also trying the owner's records and unbound ids; every batch reaches every device
    /// in a shuffled order. All three end with the same records, and the person's refused writes
    /// are refused the same way everywhere.
    @Test(arguments: 0 ..< 20)
    func `Two owner devices and a linked person converge`(seed: UInt64) {
        let owner = UUID(), person = UUID(), journal = UUID()
        let devices = [SyncDeviceID(), SyncDeviceID(), SyncDeviceID()]
        var membership = SyncMembership(owner: owner)
        membership.devices[devices[0]] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[devices[1]] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[devices[2]] = .init(person: person, signingKey: Data(), agreementKey: Data())
        membership.writers = [person]
        var replicas = devices.map { SyncReplica(journal: journal, device: $0) }
        var batches: [SyncBatch] = []
        var random = LinkedSeededRandom(seed: seed)
        var keys: [SyncRecordKey] = []
        var now: Int64 = 1_800_000_000_000
        for _ in 0 ..< 40 {
            now += 1
            let index = Int(random.next() % 3)
            let isPerson = index == 2
            let key: SyncRecordKey
            if keys.isEmpty || random.next() % 3 == 0 {
                let id = isPerson && random.next() % 4 != 0 ? SyncAuthorship.id(for: person) : UUID()
                key = SyncRecordKey(type: "dose", id: id)
                keys.append(key)
            } else {
                key = keys[Int(random.next() % UInt64(keys.count))]
            }
            let observed: [SyncRecordKey: [String: SyncValue]?] = [key: ["amount": .int(Int64(random.next() % 1000))]]
            if let batch = replicas[index].capture(observed, membership: membership, now: now).batch {
                batches.append(batch)
            }
        }
        for index in replicas.indices {
            for batch in batches.shuffled(using: &random) where batch.device != replicas[index].device {
                _ = replicas[index].merge(batch, membership: membership, now: now + 1)
            }
        }
        let ledgers = replicas.map { $0.ledger.records.mapValues(\.author) }
        #expect(ledgers[0] == ledgers[1], "seed \(seed)")
        #expect(ledgers[1] == ledgers[2], "seed \(seed)")
        for (key, author) in ledgers[0] where author == person {
            #expect(SyncAuthorship.isBound(key.id, to: person), "seed \(seed)")
        }
    }
}

/// SplitMix64, so a failing shuffle replays from its seed.
private struct LinkedSeededRandom: RandomNumberGenerator {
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
}

private extension ModelContext {
    func saving(_ model: some PersistentModel) {
        insert(model)
        try? save()
    }
}
