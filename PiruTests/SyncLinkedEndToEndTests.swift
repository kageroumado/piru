import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// A device with its own store, state and relay transport.
private final class LinkedPhone {
    let identity = SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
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
    /// their paired identities, Sam's phone admits Kiri's phone as Kiri's own journal record
    /// holds it, each logs into the journal, Kiri's edit of Sam's dose is refused, and after Stop
    /// Sharing nothing new reaches Kiri.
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
            samMac.identity.device, signingKey: samMac.identity.signingKey.publicKey.rawRepresentation,
            agreementKey: samMac.identity.agreementKey.publicKey.rawRepresentation, name: "Mac", platform: "macOS",
            by: samPhone.identity, now: 2,
        )

        // Share My Journal: the share, then the invite through the link mailbox.
        var links = SyncLinksRecord(journal: journal)
        let share = try links.share(with: kiriPair.personID, scope: .everything, by: samPhone.identity, own: record.resolve(), now: 3)
        let invite = SyncPersonLink.Invite(
            id: UUID(), journal: journal, record: record, links: links.projection(for: kiriPair.personID), share: share,
            scope: .everything,
        )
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
        #expect(try arrived.links.resolve(arrived.record.resolve()).shares[kiriPair.personID]?.scope == .everything)

        // The accept carries Kiri's own journal record, signed by her phone; Sam's phone shares
        // again following it, and admits the devices it holds under Kiri's pairing id.
        var kiris = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: kiriPhone.identity, name: "Kiri's iPhone", platform: "iOS", now: 1,
        )
        try kiris.present(by: kiriPhone.identity, now: 2)
        try await kiriPhone.transport.send(
            blob: SyncPersonLink.seal(
                .accept(.init(invite: arrived.id, journal: journal, share: arrived.share, record: kiris, identity: kiriPhone.identity)),
                from: kiriPair,
                to: samPair.personID, key: samPair.publicKey,
            ),
            toMailboxes: [SyncPersonLink.mailbox(to: samPair.personID, identity: kiriPair, peerKey: samPair.publicKey)],
        )
        let samInbox = try linkInbox(for: samPhone, pair: samPair, peer: kiriPair, relay: relay)
        let answers = try await samInbox.inbox(after: nil, wait: 0)
        guard case let .accept(accept) = try SyncPersonLink.open(
            #require(Data(base64URLEncoded: answers.first?.blob ?? "")), with: samPair, from: kiriPair.personID,
            key: kiriPair.publicKey.rawRepresentation,
        ) else { Issue.record("not an accept"); return }
        #expect(accept.isSigned)
        try SyncLinkedFollow.accept(
            accept.record, from: kiriPair.personID, answering: accept.share, links: &links, own: record.resolve(), followed: nil,
            by: samPhone.identity, now: 4,
        )
        let resolvedLinks = try links.resolve(record.resolve())
        #expect(resolvedLinks.people[kiriPair.personID]?.follows == kiris.anchor)
        #expect(resolvedLinks.person(of: kiriPhone.identity.device) == kiriPair.personID)
        let shared = try resolvedLinks.membership(over: record.resolve())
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
        try links.stop(sharingWith: kiriPair.personID, by: samPhone.identity, own: record.resolve(), now: 8)
        let stopped = try links.resolve(record.resolve()).membership(over: record.resolve())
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

    /// A favorite removed and added again, and a routine renamed and named back, keep living on
    /// both of the owner's devices: each comes back under the next generation's id, since the
    /// first one's deletion stands for good.
    @Test
    func `A content-keyed record made again after its deletion survives on every device`() async throws {
        let relay = FakeRelay()
        let journal = UUID(), samPerson = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let samMac = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var membership = SyncMembership(owner: samPerson)
        membership.devices[samPhone.identity.device] = samPhone.identity.member(person: samPerson)
        membership.devices[samMac.identity.device] = samMac.identity.member(person: samPerson)
        for phone in [samPhone, samMac] {
            phone.use(membership)
        }
        try catchUp(samPhone, with: samMac, now: now - 1)
        let context = samPhone.app
        func step(_ offset: Int64) async throws {
            try await samPhone.send(now: now + offset)
            try await samMac.receive(now: now + offset)
        }

        let favorite = FavoriteSubstance(substance: "Caffeine")
        let routine = DoseRoutine(name: "Morning")
        context.insert(favorite)
        context.insert(routine)
        try context.save()
        try await step(1)
        context.delete(favorite)
        routine.name = "Evening"
        try context.save()
        try await step(2)
        #expect(try FavoriteSubstance.fetchAllForSync(in: samMac.app).isEmpty)
        #expect(try DoseRoutine.fetchAllForSync(in: samMac.app).map(\.name) == ["Evening"])

        context.insert(FavoriteSubstance(substance: "Caffeine"))
        routine.name = "Morning"
        try context.save()
        try await step(3)
        try await step(4)
        #expect(try FavoriteSubstance.fetchAllForSync(in: context).map(\.syncGeneration) == [1])
        #expect(try DoseRoutine.fetchAllForSync(in: context).map(\.name) == ["Morning"])
        #expect(try FavoriteSubstance.fetchAllForSync(in: samMac.app).map(\.substance) == ["Caffeine"])
        #expect(try DoseRoutine.fetchAllForSync(in: samMac.app).map(\.name) == ["Morning"])
    }

    /// Sessions together: only sessions shared with *this* reader reach them; sessions shared with
    /// someone else, private sessions, private deletions, and owner-only models never leak.
    @Test
    func `Sessions together never seals an unshared session to the reader`() async throws {
        let relay = FakeRelay()
        let journal = UUID(), samPerson = UUID(), kiri = UUID(), alex = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let samMac = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let kiriPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let alexPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var membership = SyncMembership(owner: samPerson)
        membership.devices[samPhone.identity.device] = samPhone.identity.member(person: samPerson)
        membership.devices[samMac.identity.device] = samMac.identity.member(person: samPerson)
        membership.devices[kiriPhone.identity.device] = kiriPhone.identity.member(person: kiri)
        membership.devices[alexPhone.identity.device] = alexPhone.identity.member(person: alex)
        membership.writers = [kiri, alex]
        membership.readers = [kiri: .sessions, alex: .everything]
        for phone in [samPhone, samMac, kiriPhone, alexPhone] {
            phone.use(membership)
        }
        let kiriExperience = UUID(), otherExperience = UUID()
        samPhone.engine.sharedExperienceIDs = { person in
            person == kiri ? [kiriExperience] : []
        }
        // Sam's two devices are new to the journal: each holds its edits until its first catch-up.
        try catchUp(samPhone, with: samMac, now: now - 1)

        let context = samPhone.app
        let alone = Session(startDate: .now, title: "Alone")
        let together = Session(startDate: .now, title: "Together")
        together.sharedExperienceID = kiriExperience
        let withOther = Session(startDate: .now, title: "With Bob")
        withOther.sharedExperienceID = otherExperience
        context.insert(alone)
        context.insert(together)
        context.insert(withOther)
        let private1 = DoseEntry(substance: "Private", amount: 1)
        private1.session = alone
        let shared1 = DoseEntry(substance: "Shared", amount: 1)
        shared1.session = together
        let otherDose = DoseEntry(substance: "OtherPerson", amount: 1)
        otherDose.session = withOther
        let inventory = InventoryItem(substance: "Caffeine", unit: "mg")
        let profile = UserProfileRecord(bodyWeightKg: 65)
        context.insert(private1)
        context.insert(shared1)
        context.insert(otherDose)
        context.insert(inventory)
        context.insert(profile)
        try context.save()

        try await samPhone.send(now: now)
        try await samMac.receive(now: now + 1)
        try await kiriPhone.receive(now: now + 1)
        try await alexPhone.receive(now: now + 1)
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])
        #expect(try Session.fetchAllForSync(in: kiriPhone.app).map(\.title) == ["Together"])
        #expect(try InventoryItem.fetchAllForSync(in: samMac.app).count == 1)
        #expect(try UserProfileRecord.fetchAllForSync(in: samMac.app).first?.bodyWeightKg == 65)
        #expect(try InventoryItem.fetchAllForSync(in: alexPhone.app).isEmpty)
        #expect(try UserProfileRecord.fetchAllForSync(in: alexPhone.app).isEmpty)
        #expect(try InventoryItem.fetchAllForSync(in: kiriPhone.app).isEmpty)

        // Deleting a private dose never leaks a deletion batch to a `.sessions` reader.
        let beforePrivateDelete = kiriPhone.engine.replica.tracker
        context.delete(private1)
        try context.save()
        try await samPhone.send(now: now + 2)
        try await kiriPhone.receive(now: now + 3)
        #expect(kiriPhone.engine.replica.tracker == beforePrivateDelete)

        // A dose bound to Kiri inside a session Sam never shared opens none of Sam's entries in it.
        let unshared = Session(startDate: .now, title: "Unshared")
        context.insert(unshared)
        let samsOwn = DoseEntry(substance: "SamsOwn", amount: 1)
        samsOwn.session = unshared
        let kirisOwn = DoseEntry(substance: "KirisOwn", amount: 1)
        kirisOwn.id = SyncAuthorship.id(for: kiri)
        kirisOwn.session = unshared
        context.insert(samsOwn)
        context.insert(kirisOwn)
        try context.save()
        let keys = try samPhone.engine.sharedSessionRecords(for: kiri, includeDeleted: true)
        #expect(!keys.contains(samsOwn.syncKey))
        #expect(!keys.contains(unshared.syncKey))
        context.delete(samsOwn)
        context.delete(kirisOwn)
        context.delete(unshared)
        try context.save()

        // A catch-up opened by Kiri's phone carries the same view (neither private nor other-person sessions).
        try catchUp(kiriPhone, with: samPhone, now: now + 4)
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])
        #expect(try Session.fetchAllForSync(in: kiriPhone.app).map(\.title) == ["Together"])

        // Deleting the shared dose, then the shared session, reaches Kiri: the tombstones keep
        // what routes them to her.
        context.delete(shared1)
        try context.save()
        try await samPhone.send(now: now + 5)
        try await kiriPhone.receive(now: now + 6)
        #expect(try kiriPhone.doses().isEmpty)
        context.delete(together)
        try context.save()
        try await samPhone.send(now: now + 7)
        try await kiriPhone.receive(now: now + 8)
        #expect(try Session.fetchAllForSync(in: kiriPhone.app).isEmpty)
    }

    /// Add People for a linked profile: a session whose audience names Kiri reaches her phone under
    /// Only Sessions with her, with nothing logged by her and no shared experience id. The audience
    /// reaches Sam's Mac, which then reads the same set, and never a reader's device; `.everything`
    /// is unchanged. Taking Kiri out stops what the session sends her, and deleting a session she
    /// was added to reaches her.
    @Test
    func `A session the owner adds a linked person to is shared with them at once`() async throws {
        let relay = FakeRelay()
        let journal = UUID(), samPerson = UUID(), kiri = UUID(), alex = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let samMac = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let kiriPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let alexPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var membership = SyncMembership(owner: samPerson)
        membership.devices[samPhone.identity.device] = samPhone.identity.member(person: samPerson)
        membership.devices[samMac.identity.device] = samMac.identity.member(person: samPerson)
        membership.devices[kiriPhone.identity.device] = kiriPhone.identity.member(person: kiri)
        membership.devices[alexPhone.identity.device] = alexPhone.identity.member(person: alex)
        membership.writers = [kiri, alex]
        membership.readers = [kiri: .sessions, alex: .everything]
        for phone in [samPhone, samMac, kiriPhone, alexPhone] {
            phone.use(membership)
        }
        try catchUp(samPhone, with: samMac, now: now - 1)

        let context = samPhone.app
        let alone = Session(startDate: .now, title: "Alone")
        let together = Session(startDate: .now, title: "Together")
        let later = Session(startDate: .now, title: "Later")
        for session in [alone, together, later] {
            context.insert(session)
        }
        let privateDose = DoseEntry(substance: "Private", amount: 1)
        privateDose.session = alone
        let sharedDose = DoseEntry(substance: "Shared", amount: 1)
        sharedDose.session = together
        context.insert(privateDose)
        context.insert(sharedDose)
        context.insert(SessionAudienceMember(person: kiri, session: together))
        context.insert(SessionAudienceMember(person: kiri, session: later))
        try context.save()
        #expect(together.sharedExperienceID == nil)

        try await samPhone.send(now: now)
        for phone in [samMac, kiriPhone, alexPhone] {
            try await phone.receive(now: now + 1)
        }
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])
        #expect(try Set(Session.fetchAllForSync(in: kiriPhone.app).compactMap(\.title)) == ["Together", "Later"])
        #expect(try SessionAudienceMember.fetchAllForSync(in: kiriPhone.app).isEmpty)
        #expect(try Set(Session.fetchAllForSync(in: alexPhone.app).compactMap(\.title)) == ["Alone", "Together", "Later"])
        #expect(try SessionAudienceMember.fetchAllForSync(in: alexPhone.app).isEmpty)

        // Sam's Mac holds the audience and reads the same set for Kiri as Sam's phone.
        let macTogether = try #require(Session.fetchForSync([together.id], in: samMac.app).first)
        #expect(macTogether.audiencePeople == [kiri])
        #expect(try samMac.engine.sharedSessionRecords(for: kiri) == samPhone.engine.sharedSessionRecords(for: kiri))
        #expect(try samMac.engine.readable(by: kiriPhone.identity.device)?.contains(together.syncKey) == true)

        // A catch-up Kiri's phone opens carries no audience either.
        try catchUp(kiriPhone, with: samPhone, now: now + 2)
        #expect(try SessionAudienceMember.fetchAllForSync(in: kiriPhone.app).isEmpty)
        #expect(try kiriPhone.doses().map(\.substance) == ["Shared"])

        // Taken out: Sam's later edits to the session and its doses no longer reach Kiri.
        together.removeFromAudience(kiri)
        together.title = "Renamed"
        let afterDose = DoseEntry(substance: "After", amount: 1)
        afterDose.session = together
        context.insert(afterDose)
        try context.save()
        #expect(try samPhone.engine.readable(by: kiriPhone.identity.device)?.contains(together.syncKey) == false)
        try await samPhone.send(now: now + 3)
        try await kiriPhone.receive(now: now + 4)
        try await samMac.receive(now: now + 4)
        #expect(try Session.fetchForSync([together.id], in: kiriPhone.app).first?.title == "Together")
        #expect(try !kiriPhone.doses().contains { $0.substance == "After" })
        #expect(try Session.fetchForSync([together.id], in: samMac.app).first?.audiencePeople.isEmpty == true)

        // Deleting a session Kiri was added to takes it off her phone: its tombstone still routes to her.
        context.delete(later)
        try context.save()
        try await samPhone.send(now: now + 5)
        try await kiriPhone.receive(now: now + 6)
        #expect(try Session.fetchForSync([later.id], in: kiriPhone.app).isEmpty)
    }

    /// Readers see each other's entries: a dose Kiri logs into Sam's journal reaches Alex's phone
    /// in its catch-up with Sam's phone. Once sharing with Kiri stops, both Sam and Alex keep Kiri
    /// in `writers` with retired devices (production `SyncLinksRecord.part` behavior); a catch-up of
    /// Alex's tablet brings Sam's new dose without Kiri's, and a catch-up of Alex's phone settles
    /// without thrashing over Kiri's historical entry.
    @Test
    func `Readers see each other's entries in catch-up while the journal is shared with both`() async throws {
        let relay = FakeRelay()
        let journal = UUID(), samPerson = UUID(), kiri = UUID(), alex = UUID()
        let samPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let kiriPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let alexPhone = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        let alexTablet = try LinkedPhone(journal: journal, membership: SyncMembership(owner: samPerson), relay: relay)
        var membership = SyncMembership(owner: samPerson)
        membership.devices[samPhone.identity.device] = samPhone.identity.member(person: samPerson)
        membership.devices[kiriPhone.identity.device] = kiriPhone.identity.member(person: kiri)
        membership.devices[alexPhone.identity.device] = alexPhone.identity.member(person: alex)
        membership.devices[alexTablet.identity.device] = alexTablet.identity.member(person: alex)
        membership.writers = [kiri, alex]
        membership.readers = [kiri: .everything, alex: .everything]
        for phone in [samPhone, kiriPhone, alexPhone, alexTablet] {
            phone.use(membership)
        }
        // Each reader device's first catch-up, with one of the owner's devices.
        try catchUp(kiriPhone, with: samPhone, now: now - 3)

        kiriPhone.app.saving(DoseEntry(substance: "Theanine", amount: 200))
        try await kiriPhone.sendAsReader(now: now, person: kiri)
        try await samPhone.receive(now: now + 1)
        #expect(try samPhone.doses().map(\.substance) == ["Theanine"])
        try catchUp(alexPhone, with: samPhone, now: now + 2)
        let theanine = try #require(alexPhone.doses().first)
        #expect(theanine.substance == "Theanine")
        #expect(SyncAuthorship.isBound(theanine.id, to: kiri))

        // Stop Sharing with Kiri: production `part(for: alex)` keeps Kiri in `writers` with retired
        // devices on both Sam and Alex.
        var stopped = membership
        stopped.readers[kiri] = nil
        stopped.devices[kiriPhone.identity.device]?.retired = true
        samPhone.use(stopped)
        alexPhone.use(stopped)
        alexTablet.use(stopped)
        samPhone.app.saving(DoseEntry(substance: "Caffeine", amount: 100))
        try samPhone.engine.captureLocalChanges(now: now + 3)
        try catchUp(alexTablet, with: samPhone, now: now + 4)
        #expect(try alexTablet.doses().map(\.substance) == ["Caffeine"])

        // Alex's phone already holds Kiri's Theanine; catching up with Sam pulls Caffeine and settles
        // cleanly without thrashing over Kiri's stopped-writer entry.
        try catchUp(alexPhone, with: samPhone, now: now + 5)
        let rounds = try catchUpRounds(alexPhone, with: samPhone, now: now + 6)
        #expect(rounds == 2)
        #expect(try Set(alexPhone.doses().map(\.substance)) == ["Theanine", "Caffeine"])
    }

    /// Runs a whole catch-up from `initiator` to `responder`, handing envelopes over directly.
    @discardableResult
    private func catchUp(_ initiator: LinkedPhone, with responder: LinkedPhone, now: Int64) throws -> Int {
        try catchUpRounds(initiator, with: responder, now: now)
    }

    private func catchUpRounds(_ initiator: LinkedPhone, with responder: LinkedPhone, now: Int64) throws -> Int {
        var crossing = try [initiator.engine.startReconciliation(with: responder.identity.device, now: now)]
        var toResponder = true
        var rounds = 0
        while !crossing.isEmpty, rounds < 20 {
            let receiver = toResponder ? responder : initiator
            crossing = try crossing.flatMap { try receiver.engine.receive($0, now: now).map(\.envelope) }
            toResponder.toggle()
            rounds += 1
        }
        return rounds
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

private extension ModelContext {
    func saving(_ model: some PersistentModel) {
        insert(model)
        try? save()
    }
}
