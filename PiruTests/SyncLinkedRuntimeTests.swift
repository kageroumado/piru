import CryptoKit
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Piru

private func makeDevice() -> SyncIdentity {
    SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
}

private extension SyncMembershipRecord {
    mutating func admitDevice(_ identity: SyncIdentity, by signer: SyncIdentity, now: Int64) throws {
        try admit(
            identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: signer, now: now,
        )
    }
}

/// A transport that keeps what is sent, for the gossip tests.
private final nonisolated class RecordingTransport: SyncTransport {
    private let sent = Mutex<[(envelope: Data, devices: [SyncDeviceID])]>([])

    var sends: [(envelope: Data, devices: [SyncDeviceID])] {
        sent.withLock { $0 }
    }

    /// The membership records sent to `device`.
    func records(sentTo device: SyncDeviceID) -> [SyncMembershipRecord] {
        sends.filter { $0.devices.contains(device) }.compactMap {
            guard case let .membership(record) = SyncControlEnvelope.peek($0.envelope) else { return nil }
            return record
        }
    }

    func send(_ envelope: Data, to devices: [SyncDeviceID]) async throws {
        sent.withLock { $0.append((envelope, devices)) }
    }

    func incoming() async throws -> [SyncIncoming] {
        []
    }

    func acknowledge(_: [String]) async throws {}
}

private func scratchMembers() throws -> SyncMembershipStore {
    let directory = FileManager.default.temporaryDirectory.appending(path: "sync-linked-runtime-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return SyncMembershipStore(directory: directory)
}

/// The unpairing steps a directory asked for, and whether the person was still paired at each.
@MainActor
private final class UnpairingLog {
    weak var directory: ProfileDirectory?
    var calls: [(person: UUID, stillPaired: Bool)] = []

    func unpair(_ person: UUID) {
        calls.append((person, directory?.person(id: person) != nil))
    }
}

/// A profile directory over a scratch folder, whose unpairing step is `unpairing`.
@MainActor
private func scratchDirectory(
    identities: ShareIdentityStore = ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
    unpairing: @escaping @MainActor (UUID) async throws -> Void = { _ in },
) throws -> ProfileDirectory {
    let folder = FileManager.default.temporaryDirectory.appending(path: "profile-dir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let defaults = try #require(UserDefaults(suiteName: "piru.tests.linked-runtime.\(UUID().uuidString)"))
    let directory = ProfileDirectory(
        directory: folder, defaults: defaults, identities: identities,
        opener: { _, url in StoreRecovery.openContainer(at: url).container }, unpairing: unpairing,
    )
    directory.openActiveStore()
    return directory
}

@Suite("Sync linked people: at runtime", .serialized)
@MainActor
struct SyncLinkedRuntimeTests {
    // MARK: Unpairing and leaving

    @Test
    func `A sync stop that fails keeps the person paired`() async throws {
        let sam = ShareIdentity.make()
        let profiles = try scratchDirectory { _ in throw SyncPeopleModel.UnpairError.syncNotStopped }
        try profiles.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: profiles.owner.id,
        )
        await #expect(throws: SyncPeopleModel.UnpairError.self) { try await profiles.removePerson(id: sam.personID) }
        #expect(profiles.person(id: sam.personID) != nil)
    }

    @Test
    func `Unpairing asks sync to stop and leave first, and the mirror never brings the person back`() async throws {
        let sam = ShareIdentity.make()
        let log = UnpairingLog()
        let profiles = try scratchDirectory { log.unpair($0) }
        log.directory = profiles
        try profiles.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: profiles.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: sam.personID, me: UUID(), sharerName: "Sam", sharerKey: sam.publicKey.rawRepresentation,
        )
        let none = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(SyncLinkedMirror.container(for: link, directory: profiles, adopted: none) != nil)

        try await profiles.removePerson(id: sam.personID)

        #expect(log.calls.map(\.person) == [sam.personID])
        #expect(log.calls.first?.stillPaired == true)
        #expect(profiles.person(id: sam.personID) == nil)
        // A link still running, or a notice of it, files no one: there is no pairing to file.
        #expect(SyncLinkedMirror.container(for: link, directory: profiles, adopted: none) == nil)
        #expect(profiles.person(id: sam.personID) == nil)
        #expect(SyncLinkedMirror.pairedPeers(directory: profiles, adopted: none).isEmpty)
    }

    /// Sam's phone and Mac share Sam's journal with Kiri, whose phone follows. Kiri leaves: her
    /// entries move out of the mirror, the link goes, the same invite installs nothing again, and
    /// the Sam device that takes her leave stops sharing, so nothing more is sealed to her phone.
    @Test
    func `Leaving ends the mirror, and the sharer stops sending`() throws {
        let samPhone = makeDevice(), samMac = makeDevice(), kiriPhone = makeDevice(), stranger = makeDevice()
        let samPerson = UUID(), kiri = UUID()
        var sams = try SyncMembershipRecord.found(
            journal: UUID(), person: samPerson, identity: samPhone, name: "Phone", platform: "iOS", now: 1,
        )
        try sams.admitDevice(samMac, by: samPhone, now: 2)
        let kiris = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: kiriPhone, name: "Phone", platform: "iOS", now: 1,
        )
        let own = try sams.resolve()
        var links = SyncLinksRecord(journal: sams.journal)
        let share = try links.share(with: kiri, scope: .everything, follows: kiris.anchor, by: samPhone, own: own, now: 3)
        SyncLinkedFollow.follow(kiri, links: &links, own: own, followed: kiris, by: samPhone, now: 4)
        #expect(links.resolve(own).person(of: kiriPhone.device) == kiri)

        // Kiri's side: the link, and the mirror holding one entry of each.
        let directory = try scratchDirectory()
        let samPair = ShareIdentity.make()
        try directory.savePerson(
            personID: samPair.personID, name: "Sam", avatar: .monogram(for: "Sam"),
            publicKey: samPair.publicKey.rawRepresentation, pairedAs: directory.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: sams.journal, sharer: samPair.personID, me: kiri, sharerName: "Sam",
            sharerKey: samPair.publicKey.rawRepresentation,
        )
        let members = try scratchMembers()
        let part = links.part(for: kiri, in: links.resolve(own))
        #expect(try members.installLinked(link, record: sams, links: part))
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        let mine = DoseEntry(substance: "Mine", amount: 1)
        mine.id = SyncAuthorship.id(for: kiri)
        mirror.mainContext.insert(mine)
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()

        // Leave, as the coordinator does it.
        let kept = try #require(try SyncLinkedMirror.endMirror(link, directory: directory))
        try members.leave(link, stateDirectory: members.directory.deletingLastPathComponent())
        let check = try #require(directory.container(for: kept.id, writable: false))
        #expect(try ModelContext(check).fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Mine"])
        #expect(try ModelContext(mirror).fetch(FetchDescriptor<DoseEntry>()).isEmpty)
        #expect(members.linkedJournals.isEmpty)
        let left = try #require(members.leftJournals[sams.journal])
        #expect(left.person == kiri)
        #expect(left.share == share)
        #expect(Set(left.owed.map(\.device)) == [samPhone.device, samMac.device])
        #expect(try !members.installLinked(link, record: sams, links: part))
        #expect(members.linkedJournals.isEmpty)

        // Sam's Mac takes the leave; one from a device not Kiri's changes nothing.
        #expect(!SyncLinkedFollow.leave(kiri, from: stranger.device, links: &links, own: own, by: samMac, now: 5))
        #expect(!SyncLinkedFollow.leave(kiri, from: samPhone.device, links: &links, own: own, by: samMac, now: 5))
        #expect(SyncLinkedFollow.leave(kiri, from: kiriPhone.device, links: &links, own: own, by: samMac, now: 5))
        let membership = links.resolve(own).membership(over: own)
        #expect(links.resolve(own).people[kiri]?.scope == nil)
        #expect(membership.scope(of: kiriPhone.device) == nil)
        #expect(membership.recipients(besides: samPhone.device) == [samMac.device])
        #expect(!SyncLinkedFollow.leave(kiri, from: kiriPhone.device, links: &links, own: own, by: samMac, now: 6))
    }

    // MARK: Pairings among the owner's devices

    /// Kiri paired with Bob on her Mac. Her phone takes the Mac's pairings, and reads and writes
    /// the same link mailboxes the Mac does; a link to Bob files him there under the Mac's
    /// pairing, which the phone never sends on as its own.
    @Test
    func `A second owner device that took the pairings names the same link mailbox`() throws {
        let bob = ShareIdentity.make()
        let macIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let macProfiles = try scratchDirectory(identities: macIdentities)
        let macPairing = try macIdentities.identity(for: macProfiles.owner.id)
        try macProfiles.savePerson(
            personID: bob.personID, name: "Bob", avatar: .monogram(for: "Bob"), publicKey: bob.publicKey.rawRepresentation,
            pairedAs: macProfiles.owner.id,
        )
        let pairings = try #require(SyncLinkedMirror.ownPairings(directory: macProfiles, identities: macIdentities))
        #expect(pairings.map(\.person) == [bob.personID])

        let mac = makeDevice(), phone = makeDevice(), kiri = UUID()
        var record = try SyncMembershipRecord.found(journal: UUID(), person: kiri, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admitDevice(phone, by: mac, now: 2)
        let phoneIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let phoneProfiles = try scratchDirectory(identities: phoneIdentities)
        _ = try phoneIdentities.identity(for: phoneProfiles.owner.id)
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(SyncLinkedMirror.pairedPeers(directory: phoneProfiles, identities: phoneIdentities, adopted: adopted).isEmpty)
        #expect(try adopted.take(pairings, from: mac.device, own: record.resolve()))

        let none = SyncAdoptedPairings(storage: InMemorySecretStorage())
        let onMac = try #require(SyncLinkedMirror.pairedPeers(directory: macProfiles, identities: macIdentities, adopted: none).first)
        let onPhone = try #require(
            SyncLinkedMirror.pairedPeers(directory: phoneProfiles, identities: phoneIdentities, adopted: adopted).first,
        )
        #expect(onPhone.person == bob.personID)
        #expect(onPhone.identity.personID == macPairing.personID)
        #expect(try onPhone.outboxMailbox() == onMac.outboxMailbox())
        #expect(try onPhone.outboxMailbox() == SyncPersonLink.mailbox(to: bob.personID, identity: macPairing, peerKey: bob.publicKey))
        #expect(try onPhone.inboxKey()?.publicKey.rawRepresentation == onMac.inboxKey()?.publicKey.rawRepresentation)
        #expect(try onPhone.inboxKey()?.publicKey.rawRepresentation
            == SyncPersonLink.mailboxKey(to: macPairing.personID, identity: bob, peerKey: macPairing.publicKey).publicKey.rawRepresentation)

        // A link names Bob and the Mac's pairing: the phone files Bob under it.
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: bob.personID, me: macPairing.personID, sharerName: "Bob",
            sharerKey: bob.publicKey.rawRepresentation,
        )
        #expect(SyncLinkedMirror.container(for: link, directory: phoneProfiles, adopted: adopted) != nil)
        #expect(phoneProfiles.person(id: bob.personID)?.pairedAs == macPairing.personID)
        #expect(SyncLinkedMirror.ownPairings(directory: phoneProfiles, identities: phoneIdentities) == [])
        #expect(try SyncLinkedMirror.pairedPeers(directory: phoneProfiles, identities: phoneIdentities, adopted: adopted)
            .first?.outboxMailbox() == onMac.outboxMailbox())

        // A link that names Bob under any other pairing files no one.
        let elsewhere = try scratchDirectory()
        let forged = SyncLinkedJournal(
            journal: UUID(), sharer: bob.personID, me: UUID(), sharerName: "Bob", sharerKey: bob.publicKey.rawRepresentation,
        )
        #expect(SyncLinkedMirror.container(for: forged, directory: elsewhere, adopted: adopted) == nil)
        #expect(elsewhere.person(id: bob.personID) == nil)
    }

    @Test
    func `Pairings from a reader's device, a removed device or no sender are refused`() throws {
        let mac = makeDevice(), phone = makeDevice(), tablet = makeDevice(), reader = makeDevice(), owner = UUID()
        var record = try SyncMembershipRecord.found(journal: UUID(), person: owner, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admitDevice(phone, by: mac, now: 2)
        try record.admitDevice(tablet, by: mac, now: 3)
        try record.remove(tablet.device, by: mac, now: 4)
        let own = try record.resolve()

        let bob = ShareIdentity.make(), kiri = ShareIdentity.make()
        let pairings = [SyncPairing(person: bob.personID, name: "Bob", key: bob.publicKey.rawRepresentation, identity: kiri)]
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(try !adopted.take(pairings, from: reader.device, own: own))
        #expect(try !adopted.take(pairings, from: tablet.device, own: own))
        #expect(try !adopted.take(pairings, from: nil, own: own))
        #expect(adopted.all.isEmpty)

        // A pairing whose key does not read is left out; the rest of the list is taken.
        let broken = SyncPairing(person: UUID(), name: "Eve", key: Data(count: 3), identity: kiri)
        #expect(try adopted.take(pairings + [broken], from: phone.device, own: own))
        #expect(adopted.all.map(\.pairing.person) == [bob.personID])
        #expect(adopted.all.map(\.source) == [phone.device])

        // The phone unpaired Bob: its next list holds no one, and nothing it sent is kept.
        #expect(try adopted.take([], from: phone.device, own: own))
        #expect(adopted.all.isEmpty)
    }

    @Test
    func `Pairings taken from a device the journal has since removed are dropped`() throws {
        let mac = makeDevice(), phone = makeDevice(), tablet = makeDevice(), owner = UUID()
        var record = try SyncMembershipRecord.found(journal: UUID(), person: owner, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admitDevice(phone, by: mac, now: 2)
        try record.admitDevice(tablet, by: mac, now: 3)
        let before = try record.resolve()

        let bob = ShareIdentity.make(), sam = ShareIdentity.make(), kiri = ShareIdentity.make()
        let fromPhone = [SyncPairing(person: bob.personID, name: "Bob", key: bob.publicKey.rawRepresentation, identity: kiri)]
        let fromTablet = [SyncPairing(person: sam.personID, name: "Sam", key: sam.publicKey.rawRepresentation, identity: kiri)]
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(try adopted.take(fromPhone, from: phone.device, own: before))
        #expect(try adopted.take(fromTablet, from: tablet.device, own: before))
        #expect(try !adopted.prune(own: before))
        #expect(Set(adopted.all.map(\.pairing.person)) == [bob.personID, sam.personID])

        try record.remove(tablet.device, by: mac, now: 4)
        let after = try record.resolve()
        #expect(try adopted.prune(own: after))
        #expect(adopted.all.map(\.pairing.person) == [bob.personID])
        #expect(adopted.all.map(\.source) == [phone.device])
        #expect(adopted.pairing(for: sam.personID) == nil)
        #expect(try !adopted.prune(own: after))

        // With every source gone nothing is kept, and an empty store has nothing to drop.
        try record.remove(phone.device, by: mac, now: 5)
        #expect(try adopted.prune(own: record.resolve()))
        #expect(adopted.all.isEmpty)
        #expect(try !adopted.prune(own: record.resolve()))
    }

    // MARK: Gossip

    /// Kiri's journal, shared from her Mac with Sam, whose phone follows. Kiri adds her phone; then
    /// Sam adds his tablet, which the Mac admits. The record is unchanged since the phone was added,
    /// yet the tablet is sent it, so it knows Kiri's phone and opens what the phone sends.
    @Test
    func `A reader device admitted after an owner device was added learns that device`() async throws {
        let mac = makeDevice(), phone = makeDevice(), samPhone = makeDevice(), samTablet = makeDevice()
        let kiri = UUID(), sam = UUID(), samOwner = UUID()
        var record = try SyncMembershipRecord.found(journal: UUID(), person: kiri, identity: mac, name: "Mac", platform: "macOS", now: 1)
        var sams = try SyncMembershipRecord.found(journal: UUID(), person: samOwner, identity: samPhone, name: "Phone", platform: "iOS", now: 1)
        var links = SyncLinksRecord(journal: record.journal)
        try links.share(with: sam, scope: .everything, follows: sams.anchor, by: mac, own: record.resolve(), now: 2)
        try SyncLinkedFollow.follow(sam, links: &links, own: record.resolve(), followed: sams, by: mac, now: 3)
        let members = try scratchMembers()
        try members.save(record)
        try members.saveLinks(links)
        let transport = RecordingTransport()
        func gossip() async throws {
            try await SyncMembershipGossip.share(journal: record.journal, members: members, identity: mac, transport: transport)
        }
        try await gossip()
        #expect(transport.records(sentTo: samPhone.device).count == 1)

        try record.admitDevice(phone, by: mac, now: 4)
        try members.save(record)
        try await gossip()
        #expect(try transport.records(sentTo: phone.device).last?.resolve().isActive(phone.device) == true)
        #expect(try transport.records(sentTo: samPhone.device).last?.resolve().isActive(phone.device) == true)

        try sams.admitDevice(samTablet, by: samPhone, now: 5)
        try sams.present(by: samTablet, now: 6)
        let own = try record.resolve()
        #expect(SyncLinkedFollow.follow(sam, links: &links, own: own, followed: sams, by: mac, now: 7))
        try members.saveLinks(links)
        let before = transport.sends.count
        try await gossip()
        let toTablet = transport.records(sentTo: samTablet.device)
        #expect(toTablet.count == 1)
        #expect(try toTablet.first?.resolve().isActive(phone.device) == true)
        // Nobody already holding the record as it is gets it again.
        #expect(transport.sends.dropFirst(before).allSatisfy { send in
            guard case .membership = SyncControlEnvelope.peek(send.envelope) else { return true }
            return send.devices == [samTablet.device]
        })
    }

    /// Sharing with a person stopped before any device of theirs was admitted, with no record of
    /// theirs to follow, leaves the stop with nowhere to go: it stays owed rather than marked sent.
    @Test
    func `A stop with nowhere to go stays owed`() async throws {
        let mac = makeDevice()
        let record = try SyncMembershipRecord.found(journal: UUID(), person: UUID(), identity: mac, name: "Mac", platform: "macOS", now: 1)
        let person = UUID()
        var links = SyncLinksRecord(journal: record.journal)
        try links.share(with: person, scope: .everything, by: mac, own: record.resolve(), now: 2)
        try links.stop(sharingWith: person, by: mac, own: record.resolve(), now: 3)
        let members = try scratchMembers()
        try members.save(record)
        try members.saveLinks(links)
        try await SyncMembershipGossip.share(journal: record.journal, members: members, identity: mac, transport: RecordingTransport())
        let part = try links.part(for: person, in: links.resolve(record.resolve()))
        #expect(members.linksNeedSending(part, record: record, to: person))
    }

    /// Stop Sharing needs no running sync: the stop is signed into the saved record, where a
    /// store opened later, as the next pass opens it, finds sharing ended and the stop owed.
    @Test
    func `A stop signed with sync off is in the saved record for the next pass`() throws {
        let mac = makeDevice()
        let record = try SyncMembershipRecord.found(journal: UUID(), person: UUID(), identity: mac, name: "Mac", platform: "macOS", now: 1)
        let person = UUID()
        var links = SyncLinksRecord(journal: record.journal)
        let share = try links.share(with: person, scope: .everything, by: mac, own: record.resolve(), now: 2)
        let members = try scratchMembers()
        try members.save(record)
        try members.saveLinks(links)
        try members.setPendingInvite(
            SyncPendingInvite(id: UUID(), journal: record.journal, share: share, scope: .everything, sentAt: 2), for: person,
        )

        try members.stopSharing(with: person, journal: record.journal, by: mac, now: 3)

        let later = SyncMembershipStore(directory: members.directory)
        let resolved = try #require(try later.record(for: record.journal)).resolve()
        let stopped = later.links(for: record.journal)
        #expect(stopped.resolve(resolved).shares[person]?.scope == nil)
        #expect(later.pendingInvites[person] == nil)
        #expect(try later.linksNeedSending(stopped.part(for: person, in: stopped.resolve(resolved)), record: record, to: person))
        #expect(throws: SyncLinksRecord.SignError.notShared) {
            try later.stopSharing(with: person, journal: record.journal, by: mac, now: 4)
        }
    }
}

@Suite("Sync linked people: shares waiting to be named")
struct SyncArrivedSharesTests {
    @Test
    func `A share waits to be named once, until it is seen or it ends`() throws {
        let name = "arrived-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let sam = UUID(), alex = UUID()
        SyncArrivedShares.add(sam, in: defaults)
        SyncArrivedShares.add(alex, in: defaults)
        SyncArrivedShares.add(sam, in: defaults)
        #expect(SyncArrivedShares.all(in: defaults) == [sam, alex])
        #expect(SyncArrivedShares.ids(in: defaults.string(forKey: SyncArrivedShares.key) ?? "") == [sam, alex])

        SyncArrivedShares.acknowledge(sam, in: defaults)
        #expect(SyncArrivedShares.all(in: defaults) == [alex])
        // Alex stopped sharing before the owner looked.
        SyncArrivedShares.keep(only: [sam], in: defaults)
        #expect(SyncArrivedShares.all(in: defaults).isEmpty)
        #expect(defaults.object(forKey: SyncArrivedShares.key) == nil)
    }
}
