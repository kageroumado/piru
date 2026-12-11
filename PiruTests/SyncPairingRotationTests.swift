import CryptoKit
import Foundation
import SwiftData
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

/// The link messages a build that predates ``SyncPersonLink/Holds`` decodes.
private enum MessageBeforeHolds: Codable {
    case invite(SyncPersonLink.Invite)
    case accept(SyncPersonLink.Accept)
}

/// A pairing as a build that predates ``SyncPairing/keys`` decodes it.
private struct PairingBeforeKeys: Codable {
    let person: UUID
    let name: String
    let key: Data
    let identity: UUID
    let privateKey: Data
}

/// Kiri's journal on her Mac, phone and tablet; the tablet held the Mac's pairing with Bob, and
/// leaves. Bob is paired with Kiri's Mac.
@MainActor
private struct Kiri {
    let mac = makeDevice(), phone = makeDevice(), tablet = makeDevice()
    let person = UUID()
    var record: SyncMembershipRecord
    let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    let directory: ProfileDirectory
    let bob = ShareIdentity.make()
    /// The Mac's pairing identity before the rotation: what the tablet took with it.
    let old: ShareIdentity

    init() throws {
        record = try .found(journal: UUID(), person: person, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admitDevice(phone, by: mac, now: 2)
        try record.admitDevice(tablet, by: mac, now: 3)
        directory = try makeScratchProfileDirectory(identities: identities).0
        old = try identities.identity(for: directory.owner.id)
        try directory.savePerson(
            personID: bob.personID, name: "Bob", avatar: .monogram(for: "Bob"), publicKey: bob.publicKey.rawRepresentation,
            pairedAs: directory.owner.id,
        )
    }

    var journal: UUID {
        record.journal
    }

    mutating func removeTablet() throws {
        try record.remove(tablet.device, by: mac, now: 4)
    }

    /// Rotates the Mac's pairing key, as its pass does once the tablet is out.
    func rotate() throws -> ShareIdentity {
        try #require(try SyncLinkedMirror.rotateOwnerKey(directory: directory, identities: identities)).identity
    }

    func peers(_ acknowledgments: SyncPairingAcknowledgments, adopted: SyncAdoptedPairings? = nil) -> [SyncPairedPeer] {
        SyncLinkedMirror.pairedPeers(
            directory: directory, identities: identities, adopted: adopted ?? SyncAdoptedPairings(storage: InMemorySecretStorage()),
            acknowledgments: acknowledgments, rotations: SyncTakenRotations(storage: InMemorySecretStorage()),
        )
    }
}

@Suite("Sync linked people: pairing key rotation", .serialized)
@MainActor
struct SyncPairingRotationTests {
    @Test
    func `The identity store rotates under the same person id and keeps the keys it replaced`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let profile = UUID()
        #expect(try identities.rotate(profileID: profile) == nil)
        let first = try identities.identity(for: profile)
        #expect(identities.epoch(for: profile) == 0)
        let second = try #require(try identities.rotate(profileID: profile))
        #expect(second.personID == first.personID)
        #expect(second.publicKey.rawRepresentation != first.publicKey.rawRepresentation)
        #expect(identities.existingIdentity(for: profile)?.publicKey.rawRepresentation == second.publicKey.rawRepresentation)
        let third = try #require(try identities.rotate(profileID: profile))
        #expect(identities.epoch(for: profile) == 2)
        #expect(identities.retiredIdentities(for: profile).map(\.publicKey.rawRepresentation)
            == [first.publicKey.rawRepresentation, second.publicKey.rawRepresentation])
        #expect(identities.retiredIdentities(for: profile).allSatisfy { $0.personID == first.personID })

        try identities.forgetRetired(profileID: profile)
        #expect(identities.retiredIdentities(for: profile).isEmpty)
        #expect(identities.existingIdentity(for: profile)?.publicKey.rawRepresentation == third.publicKey.rawRepresentation)
        #expect(identities.epoch(for: profile) == 2)
    }

    @Test
    func `A rotation from a removed device is refused, and one signed by an active device is taken`() throws {
        var kiri = try Kiri()
        let before = try kiri.record.resolve()
        try kiri.removeTablet()
        let after = try kiri.record.resolve()
        let rotated = try kiri.rotate()

        let byMac = try SyncPairingRotation(pairing: rotated, epoch: 1, journal: kiri.journal, device: kiri.mac)
        #expect(byMac.isSigned(in: after))
        #expect(byMac.replaces(nil, in: after))

        // The departed tablet announces a key of its own, under the identity it took along.
        let thiefKey = ShareIdentity(personID: kiri.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let byTablet = try SyncPairingRotation(pairing: thiefKey, epoch: 99, journal: kiri.journal, device: kiri.tablet)
        #expect(!byTablet.isSigned(in: after))
        #expect(!byTablet.replaces(nil, in: after))
        #expect(!byTablet.replaces(byMac, in: after))

        // Taken before the removal was known, it gives way to the Mac's once the record says so.
        #expect(byTablet.replaces(nil, in: before))
        #expect(!byMac.replaces(byTablet, in: before))
        #expect(byMac.replaces(byTablet, in: after))

        // Another journal's record, a changed key or a device outside the record sign nothing.
        let elsewhere = try SyncMembershipRecord.found(
            journal: UUID(), person: kiri.person, identity: kiri.mac, name: "Mac", platform: "macOS", now: 1,
        ).resolve()
        #expect(!byMac.isSigned(in: elsewhere))
        let changed = SyncPairingRotation(
            identity: byMac.identity, journal: byMac.journal, epoch: byMac.epoch, key: thiefKey.publicKey.rawRepresentation,
            device: byMac.device, signature: byMac.signature,
        )
        #expect(!changed.isSigned(in: after))
        let stranger = try SyncPairingRotation(pairing: rotated, epoch: 1, journal: kiri.journal, device: makeDevice())
        #expect(!stranger.isSigned(in: after))
    }

    @Test
    func `Two rotations converge on the same one, whatever order they arrive in`() throws {
        var kiri = try Kiri()
        try kiri.removeTablet()
        let record = try kiri.record.resolve()
        let identity = kiri.old.personID
        func rotation(_ epoch: Int, by device: SyncIdentity) throws -> SyncPairingRotation {
            try SyncPairingRotation(
                pairing: ShareIdentity(personID: identity, privateKey: Curve25519.KeyAgreement.PrivateKey()), epoch: epoch,
                journal: kiri.journal, device: device,
            )
        }
        func taken(_ arrivals: [SyncPairingRotation]) -> SyncPairingRotation? {
            arrivals.reduce(nil) { held, next in next.replaces(held, in: record) ? next : held }
        }

        let sameEpoch = try [rotation(1, by: kiri.mac), rotation(1, by: kiri.phone)]
        let winner = try #require(taken(sameEpoch))
        #expect(taken(Array(sameEpoch.reversed())) == winner)
        #expect(sameEpoch.allSatisfy { $0 == winner || $0.key.lexicographicallyPrecedes(winner.key) })

        let later = try rotation(2, by: kiri.phone)
        for order in [sameEpoch + [later], [later] + sameEpoch, [sameEpoch[1], later, sameEpoch[0]]] {
            #expect(taken(order) == later)
        }
        // The same rotation again changes nothing.
        #expect(!later.replaces(later, in: record))
    }

    @Test
    func `Pairings on the owner's other devices move to the new key, and to it alone once acknowledged`() throws {
        var kiri = try Kiri()
        let none = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        let before = try #require(SyncLinkedMirror.ownPairings(directory: kiri.directory, identities: kiri.identities, acknowledgments: none))
        #expect(before.map(\.keys) == [nil])
        try kiri.removeTablet()
        let rotated = try kiri.rotate()

        let after = try #require(SyncLinkedMirror.ownPairings(directory: kiri.directory, identities: kiri.identities, acknowledgments: none))
        let pairing = try #require(after.first)
        // A build that reads no `keys` keeps pairing under the key Bob holds.
        #expect(pairing.privateKey == kiri.old.privateKey.rawRepresentation)
        #expect(pairing.keys == [kiri.old.privateKey.rawRepresentation, rotated.privateKey.rawRepresentation])
        let older = try JSONDecoder().decode(PairingBeforeKeys.self, from: JSONEncoder().encode(pairing))
        #expect(older.privateKey == kiri.old.privateKey.rawRepresentation)

        // The phone takes the Mac's list, and reads Bob under both keys.
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(try adopted.take(before, from: kiri.mac.device, own: kiri.record.resolve()))
        #expect(try adopted.take(after, from: kiri.mac.device, own: kiri.record.resolve()))
        let phoneIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let phoneProfiles = try makeScratchProfileDirectory(identities: phoneIdentities).0
        func onPhone(_ acknowledgments: SyncPairingAcknowledgments) throws -> SyncPairedPeer {
            try #require(SyncLinkedMirror.pairedPeers(
                directory: phoneProfiles, identities: phoneIdentities, adopted: adopted, acknowledgments: acknowledgments,
                rotations: SyncTakenRotations(storage: InMemorySecretStorage()),
            ).first)
        }
        let peer = try onPhone(none)
        #expect(peer.identity.publicKey.rawRepresentation == rotated.publicKey.rawRepresentation)
        #expect(peer.identities.map(\.publicKey.rawRepresentation)
            == [rotated.publicKey.rawRepresentation, kiri.old.publicKey.rawRepresentation])
        #expect(peer.identities.allSatisfy { $0.personID == kiri.old.personID })
        #expect(try peer.through(kiri.old).outboxMailbox()
            == SyncPersonLink.mailbox(to: kiri.bob.personID, identity: kiri.old, peerKey: kiri.bob.publicKey))

        // Bob acknowledged the new key: every owner device reaches him under it alone.
        let held = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        #expect(try held.record(kiri.bob.personID, key: rotated.publicKey.rawRepresentation))
        #expect(try onPhone(held).earlier.isEmpty)
        let acknowledged = try #require(
            SyncLinkedMirror.ownPairings(directory: kiri.directory, identities: kiri.identities, acknowledgments: held)?.first,
        )
        #expect(acknowledged.keys == nil)
        #expect(acknowledged.privateKey == rotated.privateKey.rawRepresentation)

        // With everyone holding the current key, the Mac forgets the ones it replaced.
        #expect(SyncLinkedMirror.rotatedOwnerKey(directory: kiri.directory, identities: kiri.identities, acknowledgments: held)?.epoch == 1)
        #expect(kiri.identities.retiredIdentities(for: kiri.directory.owner.id).isEmpty)
    }

    @Test
    func `A person on an older build keeps exchanging invites and accepts through the old key`() throws {
        var kiri = try Kiri()
        try kiri.removeTablet()
        let rotated = try kiri.rotate()
        let peer = try #require(kiri.peers(SyncPairingAcknowledgments(storage: InMemorySecretStorage())).first)
        #expect(peer.earlier.map(\.publicKey.rawRepresentation) == [kiri.old.publicKey.rawRepresentation])

        // The Mac sends an invite under each key; Bob reads the mailbox of the one he holds.
        let invite = SyncPersonLink.Invite(
            id: UUID(), journal: kiri.journal, record: kiri.record, links: SyncLinksRecord(journal: kiri.journal),
            share: "share", scope: .everything,
        )
        let bobInbox = try SyncPersonLink.mailbox(to: kiri.bob.personID, identity: kiri.bob, peerKey: kiri.old.publicKey)
        var opened: [SyncPersonLink.Message] = []
        for identity in peer.identities {
            let channel = peer.through(identity)
            let blob = try SyncPersonLink.seal(.invite(invite), from: channel.identity, to: kiri.bob.personID, key: kiri.bob.publicKey)
            guard try channel.outboxMailbox() == bobInbox else { continue }
            try opened.append(SyncPersonLink.open(
                blob, with: kiri.bob, from: kiri.old.personID, key: kiri.old.publicKey.rawRepresentation,
            ))
        }
        #expect(opened == [.invite(invite)])

        // Bob's accept, sealed to the old key, opens through the Mac's old channel.
        let bobPhone = makeDevice()
        let bobs = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: bobPhone, name: "Phone", platform: "iOS", now: 1,
        )
        let accept = try SyncPersonLink.Accept(invite: invite.id, journal: kiri.journal, share: "share", record: bobs, identity: bobPhone)
        let answer = try SyncPersonLink.seal(.accept(accept), from: kiri.bob, to: kiri.old.personID, key: kiri.old.publicKey)
        let oldChannel = peer.through(kiri.old)
        #expect(try oldChannel.inboxKey()?.publicKey.rawRepresentation
            == SyncPersonLink.mailboxKey(to: kiri.old.personID, identity: kiri.bob, peerKey: kiri.old.publicKey).publicKey.rawRepresentation)
        #expect(try SyncPersonLink.open(answer, with: oldChannel.identity, from: kiri.bob.personID, key: kiri.bob.publicKey.rawRepresentation)
            == .accept(accept))
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(answer, with: rotated, from: kiri.bob.personID, key: kiri.bob.publicKey.rawRepresentation)
        }

        // What the older build cannot read costs it that message alone.
        let holds = try JSONEncoder().encode(SyncPersonLink.Message.holds(.init(key: rotated.publicKey.rawRepresentation)))
        #expect(throws: (any Error).self) { try JSONDecoder().decode(MessageBeforeHolds.self, from: holds) }
        let older = [#"{"membership":"#, #"{"welcome":"#, #"{"linked":"#, #"{"links":"#, #"{"pairings":"#, #"{"leave":"#, #"{"depart":"#]
        let announcement = try SyncControlEnvelope.rotation(.init(
            rotation: SyncPairingRotation(pairing: rotated, epoch: 1, journal: kiri.journal, device: kiri.mac), record: kiri.record,
        )).encoded
        let acknowledgments = try SyncControlEnvelope.acknowledged([.init(person: kiri.bob.personID, key: Data(count: 32))]).encoded
        for envelope in [announcement, acknowledgments] {
            #expect(!older.contains { envelope.starts(with: Data($0.utf8)) })
            #expect(SyncControlEnvelope.isControl(envelope))
            #expect(SyncControlEnvelope.peek(envelope) != nil)
        }
    }

    @Test
    func `After the acknowledgment the old mailbox is not read, and nothing under the old key is taken`() throws {
        var kiri = try Kiri()
        try kiri.removeTablet()
        let rotated = try kiri.rotate()
        let held = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        try held.record(kiri.bob.personID, key: rotated.publicKey.rawRepresentation)
        let peer = try #require(kiri.peers(held).first)
        let oldInbox = try kiri.peers(SyncPairingAcknowledgments(storage: InMemorySecretStorage())).first?
            .through(kiri.old).inboxKey()?.publicKey.rawRepresentation
        #expect(try peer.identities.compactMap { try peer.through($0).inboxKey()?.publicKey.rawRepresentation }
            == [peer.inboxKey()?.publicKey.rawRepresentation])
        #expect(try peer.inboxKey()?.publicKey.rawRepresentation != oldInbox)

        // Bob's phone took the rotation: Kiri is his under the new key alone.
        let bobIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let bobProfiles = try makeScratchProfileDirectory(identities: bobIdentities).0
        try bobProfiles.savePerson(
            personID: kiri.old.personID, name: "Kiri", avatar: .monogram(for: "Kiri"),
            publicKey: kiri.old.publicKey.rawRepresentation, pairedAs: bobProfiles.owner.id,
        )
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        let replaced = try SyncLinkedMirror.rekey(
            kiri.old.personID, to: rotated.publicKey.rawRepresentation, directory: bobProfiles, adopted: adopted,
        )
        #expect(replaced == [kiri.old.publicKey.rawRepresentation])
        #expect(bobProfiles.person(id: kiri.old.personID)?.publicKey == rotated.publicKey.rawRepresentation)
        let taken = SyncTakenRotations(storage: InMemorySecretStorage())
        let rotation = try SyncPairingRotation(pairing: rotated, epoch: 1, journal: kiri.journal, device: kiri.mac)
        try taken.take(rotation, replacing: replaced)
        #expect(taken.current(for: kiri.old.personID, key: kiri.old.publicKey.rawRepresentation) == rotated.publicKey.rawRepresentation)
        #expect(try SyncLinkedMirror.rekey(kiri.old.personID, to: rotated.publicKey.rawRepresentation, directory: bobProfiles, adopted: adopted)
            .isEmpty)

        // An invite sealed under the old key, as the departed tablet can, is refused on Bob's phone.
        let stored = try #require(bobProfiles.person(id: kiri.old.personID)?.publicKey)
        let invite = SyncPersonLink.Invite(
            id: UUID(), journal: kiri.journal, record: kiri.record, links: SyncLinksRecord(journal: kiri.journal),
            share: "share", scope: .everything,
        )
        let forged = try SyncPersonLink.seal(.invite(invite), from: kiri.old, to: kiri.bob.personID, key: kiri.bob.publicKey)
        #expect(throws: SyncPersonLink.LinkError.wrongSender) {
            try SyncPersonLink.open(forged, with: kiri.bob, from: kiri.old.personID, key: stored)
        }
        let genuine = try SyncPersonLink.seal(.invite(invite), from: rotated, to: kiri.bob.personID, key: kiri.bob.publicKey)
        #expect(try SyncPersonLink.open(genuine, with: kiri.bob, from: kiri.old.personID, key: stored) == .invite(invite))
    }

    @Test
    func `The departed device's copy of the old key opens nothing sent after the acknowledgment`() throws {
        var kiri = try Kiri()
        try kiri.removeTablet()
        let rotated = try kiri.rotate()
        let tablet = kiri.old

        // Bob's acknowledgment and everything after go to the new key, in the new key's mailbox.
        let holds = try SyncPersonLink.seal(
            .holds(.init(key: rotated.publicKey.rawRepresentation)), from: kiri.bob, to: rotated.personID, key: rotated.publicKey,
        )
        #expect(try SyncPersonLink.open(holds, with: rotated, from: kiri.bob.personID, key: kiri.bob.publicKey.rawRepresentation)
            == .holds(.init(key: rotated.publicKey.rawRepresentation)))
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(holds, with: tablet, from: kiri.bob.personID, key: kiri.bob.publicKey.rawRepresentation)
        }
        #expect(try SyncPersonLink.mailbox(to: tablet.personID, identity: tablet, peerKey: kiri.bob.publicKey)
            != SyncPersonLink.mailbox(to: rotated.personID, identity: rotated, peerKey: kiri.bob.publicKey))

        // A session share Bob seals to Kiri's new key opens for her and not for the tablet.
        let share = try ShareEnvelope.seal(Data("night".utf8), from: kiri.bob, to: [(rotated.personID, rotated.publicKey)])
        #expect(try share.open(with: rotated) == Data("night".utf8))
        #expect(throws: (any Error).self) { try share.open(with: tablet) }
    }

    @Test
    func `A share sealed to a replaced key opens until its sender acknowledged the new one`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        var kiri = try Kiri()
        let bobIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let bobProfiles = try makeScratchProfileDirectory(identities: bobIdentities).0
        let bobOwn = try bobIdentities.identity(for: bobProfiles.owner.id)
        // Kiri's Mac has Bob under his real key; his phone has Kiri under the key it paired with.
        _ = try kiri.directory.savePerson(
            personID: bobOwn.personID, name: "Bobby", avatar: .monogram(for: "Bobby"),
            publicKey: bobOwn.publicKey.rawRepresentation, pairedAs: kiri.directory.owner.id,
        )
        let kiriOnBob = try bobProfiles.savePerson(
            personID: kiri.old.personID, name: "Kiri", avatar: .monogram(for: "Kiri"),
            publicKey: kiri.old.publicKey.rawRepresentation, pairedAs: bobProfiles.owner.id,
        )
        let session = Session(startDate: Date(timeIntervalSince1970: 1_800_000_000))
        bobProfiles.activeContainer.mainContext.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: session.startDate)
        bobProfiles.activeContainer.mainContext.insert(dose)
        dose.session = session
        session.refreshDoseBounds()
        try bobProfiles.activeContainer.mainContext.save()
        let url = try await ShareSender.prepare(session: session, to: [kiriOnBob], directory: bobProfiles, identities: bobIdentities)
        let data = try Data(contentsOf: url)

        try kiri.removeTablet()
        let rotated = try kiri.rotate()
        let none = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        let opened = try ShareReceiver.open(data, directory: kiri.directory, identities: kiri.identities, acknowledgments: none)
        #expect(opened.senderID == bobOwn.personID)
        #expect(opened.acknowledgedKey == nil)

        let held = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        try held.record(bobOwn.personID, key: rotated.publicKey.rawRepresentation)
        #expect(throws: SessionSharingError.damaged) {
            try ShareReceiver.open(data, directory: kiri.directory, identities: kiri.identities, acknowledgments: held)
        }

        // Kiri seals to Bob from the key he holds: the old one, then the new one once he says so.
        let bobOnKiri = try #require(kiri.directory.person(id: bobOwn.personID))
        let unacknowledged = try ShareSender.sealingIdentity(
            profileID: kiri.directory.owner.id, to: [bobOnKiri], identities: kiri.identities, acknowledgments: none,
        )
        #expect(unacknowledged.publicKey.rawRepresentation == kiri.old.publicKey.rawRepresentation)
        let acknowledged = try ShareSender.sealingIdentity(
            profileID: kiri.directory.owner.id, to: [bobOnKiri], identities: kiri.identities, acknowledgments: held,
        )
        #expect(acknowledged.publicKey.rawRepresentation == rotated.publicKey.rawRepresentation)
        #expect(kiri.identities.identity(heldBy: bobOwn.personID, profileID: kiri.directory.owner.id, acknowledgments: none)?
            .publicKey.rawRepresentation == kiri.old.publicKey.rawRepresentation)
    }

    @Test
    func `Acknowledgments merge as a union, and the store keeps each once`() throws {
        let store = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        let bob = UUID(), key = Data(repeating: 7, count: 32)
        #expect(try store.record(bob, key: key))
        #expect(try !store.record(bob, key: key))
        #expect(try !store.take([.init(person: bob, key: Data(count: 3))]))
        let sam = SyncPairingAcknowledgment(person: UUID(), key: Data(repeating: 9, count: 32))
        #expect(try store.take([.init(person: bob, key: key), sam]))
        #expect(store.all == [.init(person: bob, key: key), sam])
        #expect(store.holds(bob, key: key))
        #expect(!store.holds(sam.person, key: key))
        #expect(try SyncPairingAcknowledgments.digest(store.all) == SyncPairingAcknowledgments.digest(store.all))
    }
}
