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

/// A relay transport for `device` that reaches `relay`.
private func transport(_ device: SyncIdentity, relay: FakeRelay) -> SyncRelayTransport {
    var transport = SyncRelayTransport(base: relay.base, identity: device, membership: SyncMembership(owner: UUID()))
    transport.session = RelayStub.session()
    transport.held = SyncRelayHeldItems()
    transport.clockOffset = SyncRelayClockOffset()
    return transport
}

private func scratchMembers() throws -> SyncMembershipStore {
    let folder = FileManager.default.temporaryDirectory.appending(path: "rotation-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return SyncMembershipStore(directory: folder)
}

/// A clock the tests move, in milliseconds.
private final nonisolated class TestClock: Sendable {
    private let millis = Mutex<Int64>(1_800_000_000_000)

    var now: Int64 {
        millis.withLock { $0 }
    }

    func advance(hours: Int64) {
        millis.withLock { $0 += hours * 3600 * 1000 }
    }
}

private let day: Int64 = 24

/// A Keychain item whose reads fail while it keeps taking writes, as a locked device's would not.
private final nonisolated class UnreadableSecretStorage: SecretStorage {
    private let writes = Mutex(0)

    var writeCount: Int {
        writes.withLock { $0 }
    }

    func read() throws(SecretStorageError) -> Data? {
        throw .failure(-25308)
    }

    func write(_: Data) throws(SecretStorageError) {
        writes.withLock { $0 += 1 }
    }

    func delete() throws(SecretStorageError) {
        writes.withLock { $0 += 1 }
    }
}

/// A session share from the owner of `profiles` to the person `kiri`, as the share sheet gets it.
@MainActor
private func shareToKiri(from profiles: ProfileDirectory, identities: ShareIdentityStore, kiri: UUID) async throws -> Data {
    let session = Session(startDate: Date(timeIntervalSince1970: 1_800_000_000))
    let context = profiles.activeContainer.mainContext
    context.insert(session)
    let dose = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: session.startDate)
    context.insert(dose)
    dose.session = session
    session.refreshDoseBounds()
    try context.save()
    let person = try #require(profiles.person(id: kiri))
    let url = try await ShareSender.prepare(session: session, to: [person], directory: profiles, identities: identities)
    return try Data(contentsOf: url)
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

/// Kiri's journal on her Mac, phone and tablet; the Mac sent its pairings to the tablet, which
/// leaves. Bob is paired with Kiri's Mac; his phone is the one device of his journal.
@MainActor
private struct World {
    let mac = makeDevice(), phone = makeDevice(), tablet = makeDevice(), bobPhone = makeDevice()
    let clock = TestClock()
    let relay = FakeRelay()
    /// Kiri's record with the tablet active.
    let before: SyncMembershipRecord
    /// The same once the Mac removed the tablet.
    let after: SyncMembershipRecord
    let bobRecord: SyncMembershipRecord

    let macMembers: SyncMembershipStore
    let macIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    let macProfiles: ProfileDirectory
    let macAcknowledgments = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
    /// The Mac's pairing identity before any rotation: what the tablet took with it.
    let old: ShareIdentity

    let bobMembers: SyncMembershipStore
    let bobIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    let bobProfiles: ProfileDirectory
    let bobRotations = SyncTakenRotations(storage: InMemorySecretStorage())
    let bob: ShareIdentity

    init() throws {
        var record = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: mac, name: "Mac", platform: "macOS", now: 1,
        )
        try record.admitDevice(phone, by: mac, now: 2)
        try record.admitDevice(tablet, by: mac, now: 3)
        before = record
        try record.remove(tablet.device, by: mac, now: 4)
        after = record
        bobRecord = try .found(journal: UUID(), person: UUID(), identity: bobPhone, name: "Phone", platform: "iOS", now: 1)

        macMembers = try scratchMembers()
        try macMembers.save(before)
        macProfiles = try makeScratchProfileDirectory(identities: macIdentities).0
        old = try macIdentities.identity(for: macProfiles.owner.id)

        bobMembers = try scratchMembers()
        try bobMembers.save(bobRecord)
        bobProfiles = try makeScratchProfileDirectory(identities: bobIdentities).0
        bob = try bobIdentities.identity(for: bobProfiles.owner.id)

        try macProfiles.savePerson(
            personID: bob.personID, name: "Bob", avatar: .monogram(for: "Bob"), publicKey: bob.publicKey.rawRepresentation,
            pairedAs: macProfiles.owner.id,
        )
        try bobProfiles.savePerson(
            personID: old.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: old.publicKey.rawRepresentation,
            pairedAs: bobProfiles.owner.id,
        )
        // Kiri shares her journal with Bob, and Bob his with Kiri.
        #expect(try bobMembers.installLinked(
            SyncLinkedJournal(
                journal: before.journal, sharer: old.personID, me: bob.personID, sharerName: "Kiri",
                sharerKey: old.publicKey.rawRepresentation,
            ),
            record: before, links: SyncLinksRecord(journal: before.journal),
        ))
        #expect(try macMembers.installLinked(
            SyncLinkedJournal(
                journal: bobRecord.journal, sharer: bob.personID, me: old.personID, sharerName: "Bob",
                sharerKey: bob.publicKey.rawRepresentation,
            ),
            record: bobRecord, links: SyncLinksRecord(journal: bobRecord.journal),
        ))
    }

    var macRotator: SyncPairingRotator {
        macRotator(acknowledgments: macAcknowledgments)
    }

    func macRotator(acknowledgments: SyncPairingAcknowledgments) -> SyncPairingRotator {
        let clock = clock
        return SyncPairingRotator(
            members: macMembers, identity: mac, directory: macProfiles, identities: macIdentities,
            adopted: SyncAdoptedPairings(storage: InMemorySecretStorage()), acknowledgments: acknowledgments,
            rotations: SyncTakenRotations(storage: InMemorySecretStorage()), now: { clock.now },
        )
    }

    var bobRotator: SyncPairingRotator {
        let clock = clock
        return SyncPairingRotator(
            members: bobMembers, identity: bobPhone, directory: bobProfiles, identities: bobIdentities,
            adopted: SyncAdoptedPairings(storage: InMemorySecretStorage()),
            acknowledgments: SyncPairingAcknowledgments(storage: InMemorySecretStorage()), rotations: bobRotations,
            now: { clock.now },
        )
    }

    /// The Mac's pass once it learns the tablet left: it sent the tablet its pairings, so it rotates.
    func rotateMac() async throws -> ShareIdentity {
        try macMembers.pairingsSending(to: [tablet.device])
        try macMembers.save(after)
        #expect(try await macRotator.rotateIfOwed(own: after.resolve()))
        return try #require(macIdentities.existingIdentity(for: macProfiles.owner.id))
    }

    /// The Mac's word of `identity`'s key, with the record as it is after the removal.
    func announcement(_ identity: ShareIdentity, epoch: Int = 1, by device: SyncIdentity? = nil) throws -> SyncPairingRotation.Announcement {
        try .init(
            rotation: SyncPairingRotation(pairing: identity, epoch: epoch, journal: before.journal, device: device ?? mac),
            record: device.map { $0.device == tablet.device } == true ? before : after,
        )
    }

    /// Bob's word sent to the mailbox of `key`, the Mac's.
    func bobsMailbox(to key: ShareIdentity) throws -> String {
        try SyncPersonLink.mailbox(to: old.personID, identity: bob, peerKey: key.publicKey)
    }

    var bobsKeyForKiri: Data? {
        bobProfiles.person(id: old.personID)?.publicKey
    }

    var bobsDeviceMailbox: String {
        RelayRequestSigner.mailbox(of: bobPhone.signingKey.publicKey.rawRepresentation)
    }

    /// The Mac's pairing peer for Bob as its linking pass reads it.
    func bobAsPeer() throws -> SyncPairedPeer {
        try #require(SyncLinkedMirror.pairedPeers(
            directory: macProfiles, identities: macIdentities, adopted: SyncAdoptedPairings(storage: InMemorySecretStorage()),
            acknowledgments: macAcknowledgments, rotations: SyncTakenRotations(storage: InMemorySecretStorage()), now: clock.now,
        ).first { $0.person == bob.personID })
    }

    /// The Mac's rotated-out keys, raw.
    var macRetired: Set<Data> {
        Set(macIdentities.retiredIdentities(for: macProfiles.owner.id).map(\.publicKey.rawRepresentation))
    }
}

@Suite("Sync linked people: pairing key rotation", .serialized)
@MainActor
struct SyncPairingRotationTests {
    // MARK: Keys and statements

    @Test
    func `The identity store rotates under the same person id and keeps the keys it replaced until told`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let profile = UUID()
        #expect(try identities.rotate(profileID: profile, now: 5) == nil)
        let first = try identities.identity(for: profile)
        let second = try #require(try identities.rotate(profileID: profile, now: 10))
        #expect(second.personID == first.personID)
        #expect(second.publicKey.rawRepresentation != first.publicKey.rawRepresentation)
        for _ in 0 ..< 10 {
            try identities.rotate(profileID: profile, now: 20)
        }
        #expect(identities.epoch(for: profile) == 11)
        // Each key keeps when it was rotated out, so a later rotation moves no earlier deadline.
        #expect(identities.retired(for: profile).map(\.at) == [10] + Array(repeating: 20, count: 10))
        #expect(identities.retiredIdentities(for: profile).count == 11)
        #expect(identities.retiredIdentities(for: profile).first?.publicKey.rawRepresentation == first.publicKey.rawRepresentation)

        try identities.forgetRetired(profileID: profile, keeping: [second.publicKey.rawRepresentation])
        #expect(identities.retiredIdentities(for: profile).map(\.publicKey.rawRepresentation) == [second.publicKey.rawRepresentation])
        #expect(identities.retiredIdentities(for: profile).allSatisfy { $0.personID == first.personID })
    }

    @Test
    func `An identity saved before rotation existed reads as never rotated, and rotates`() throws {
        let storage = InMemoryShareIdentityStorage()
        let identities = ShareIdentityStore(storage: storage)
        let profile = UUID(), person = UUID()
        let key = Curve25519.KeyAgreement.PrivateKey()
        let saved = #"{"personID":"\#(person.uuidString)","privateKey":"\#(key.rawRepresentation.base64EncodedString())"}"#
        try storage.write(Data(saved.utf8), profileID: profile)

        let identity = try #require(identities.existingIdentity(for: profile))
        #expect(identity.personID == person)
        #expect(identity.publicKey.rawRepresentation == key.publicKey.rawRepresentation)
        #expect(identities.epoch(for: profile) == 0)
        #expect(identities.retired(for: profile).isEmpty)
        let rotated = try #require(try identities.rotate(profileID: profile, now: 7))
        #expect(rotated.personID == person)
        #expect(identities.retired(for: profile).map(\.identity.publicKey.rawRepresentation) == [key.publicKey.rawRepresentation])
        #expect(identities.epoch(for: profile) == 1)
    }

    @Test
    func `A rotation from a removed device is refused, and one signed by an active device is taken`() throws {
        let world = try World()
        let before = try world.before.resolve(), after = try world.after.resolve()
        let rotated = ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let byMac = try SyncPairingRotation(pairing: rotated, epoch: 1, journal: world.before.journal, device: world.mac)
        #expect(byMac.isSigned(in: after))
        #expect(byMac.replaces(nil, in: after))

        let thief = ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let byTablet = try SyncPairingRotation(pairing: thief, epoch: 99, journal: world.before.journal, device: world.tablet)
        #expect(!byTablet.replaces(nil, in: after))
        #expect(!byTablet.replaces(byMac, in: after))
        // Taken before the removal was known, it gives way to the Mac's once the record says so.
        #expect(byTablet.replaces(nil, in: before))
        #expect(byMac.replaces(byTablet, in: after))

        let changedKey = SyncPairingRotation(
            identity: byMac.identity, journal: byMac.journal, epoch: byMac.epoch, key: thief.publicKey.rawRepresentation,
            device: byMac.device, signature: byMac.signature,
        )
        #expect(!changedKey.isSigned(in: after))
        let stranger = try SyncPairingRotation(pairing: rotated, epoch: 1, journal: world.before.journal, device: makeDevice())
        #expect(!stranger.isSigned(in: after))
    }

    @Test
    func `Rotations by two devices converge in any order, and a fresh signing of the one held changes nothing`() throws {
        let world = try World()
        let record = try world.after.resolve()
        func key() -> ShareIdentity {
            ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        }
        func taken(_ arrivals: [SyncPairingRotation]) -> SyncPairingRotation? {
            arrivals.reduce(nil) { held, next in next.replaces(held, in: record) ? next : held }
        }
        let journal = world.before.journal
        let byMac = try SyncPairingRotation(pairing: key(), epoch: 1, journal: journal, device: world.mac)
        let byPhone = try SyncPairingRotation(pairing: key(), epoch: 1, journal: journal, device: world.phone)
        let laterKey = key()
        let later = try SyncPairingRotation(pairing: laterKey, epoch: 2, journal: journal, device: world.phone)
        for order in [[byMac, byPhone, later], [later, byPhone, byMac], [byPhone, later, byMac]] {
            #expect(taken(order) == later)
        }
        let sameEpoch = try #require(taken([byMac, byPhone]))
        #expect(taken([byPhone, byMac]) == sameEpoch)
        let other = sameEpoch == byMac ? byPhone : byMac
        #expect(other.key.lexicographicallyPrecedes(sameEpoch.key))

        // CryptoKit's Ed25519 signs afresh each time: a resend is the same statement under
        // another signature, and neither copy replaces the other.
        let resigned = try SyncPairingRotation(pairing: laterKey, epoch: 2, journal: journal, device: world.phone)
        #expect(resigned.signature != later.signature)
        #expect(resigned.isSigned(in: record))
        #expect(resigned.sameStatement(as: later))
        #expect(!resigned.replaces(later, in: record))
        #expect(!later.replaces(resigned, in: record))
    }

    // MARK: The person's device

    @Test
    func `A person's device takes a rotation, answers it, and answers a resend signed afresh again`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let relay = transport(world.bobPhone, relay: world.relay)

        let first = try world.announcement(rotated)
        #expect(try await world.bobRotator.take(first, from: world.mac.device, journal: world.bobRecord.journal, relay: relay))
        #expect(world.bobsKeyForKiri == rotated.publicKey.rawRepresentation)
        #expect(try world.bobRotations.rotation(for: world.old.personID) == first.rotation)
        let holds = try world.bobsMailbox(to: rotated)
        #expect(world.relay.items(in: holds).count == 1)

        // The Mac signs its word again for a resend; the signature differs, the statement does not.
        let resend = try world.announcement(rotated)
        #expect(resend.rotation.signature != first.rotation.signature)
        _ = try await world.bobRotator.take(resend, from: world.mac.device, journal: world.bobRecord.journal, relay: relay)
        #expect(world.relay.items(in: holds).count == 2)
        #expect(try world.bobRotations.rotation(for: world.old.personID) == first.rotation)

        // What the departed tablet seals under the old key no longer opens as Kiri's on Bob's phone.
        let invite = SyncPersonLink.Invite(
            id: UUID(), journal: world.before.journal, record: world.after, links: SyncLinksRecord(journal: world.before.journal),
            share: "share", scope: .everything,
        )
        let forged = try SyncPersonLink.seal(.invite(invite), from: world.old, to: world.bob.personID, key: world.bob.publicKey)
        #expect(throws: SyncPersonLink.LinkError.wrongSender) {
            try SyncPersonLink.open(forged, with: world.bob, from: world.old.personID, key: #require(world.bobsKeyForKiri))
        }
    }

    @Test
    func `A rotation the departed device forged stops standing once the record shows it removed, keeping its key until replaced`() async throws {
        let world = try World()
        let relay = transport(world.bobPhone, relay: world.relay)
        let thief = ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())

        // The tablet, active in what Bob's phone knows, announces a key of its own.
        let forged = try world.announcement(thief, epoch: 7, by: world.tablet)
        #expect(try await world.bobRotator.take(forged, from: world.tablet.device, journal: world.bobRecord.journal, relay: relay))
        #expect(world.bobsKeyForKiri == thief.publicKey.rawRepresentation)

        // Kiri's record with the removal reaches Bob's phone, as the linking pass takes it. The key
        // before the forged one is never put back: the tablet holds it too.
        #expect(try world.bobMembers.merge(world.after, identity: world.bobPhone))
        #expect(try world.bobRotator.revertForged())
        #expect(world.bobsKeyForKiri == thief.publicKey.rawRepresentation)
        #expect(try world.bobRotations.rotation(for: world.old.personID) == nil)
        #expect(try !world.bobRotator.revertForged())

        // The Mac's real rotation is taken afterwards as any first one.
        let rotated = try await world.rotateMac()
        #expect(try await world.bobRotator.take(
            world.announcement(rotated), from: world.mac.device, journal: world.bobRecord.journal, relay: relay,
        ))
        #expect(world.bobsKeyForKiri == rotated.publicKey.rawRepresentation)
    }

    @Test
    func `A rotation whose signer is removed later keeps its key, and no earlier key comes back`() async throws {
        let world = try World()
        let relay = transport(world.bobPhone, relay: world.relay)
        let rotated = try await world.rotateMac()
        #expect(try await world.bobRotator.take(
            world.announcement(rotated), from: world.mac.device, journal: world.bobRecord.journal, relay: relay,
        ))

        // Later Kiri's phone removes the Mac, which signed the rotation Bob's phone took.
        var record = world.after
        try record.remove(world.mac.device, by: world.phone, now: 5)
        #expect(try world.bobMembers.merge(record, identity: world.bobPhone))
        #expect(try world.bobRotator.revertForged())
        #expect(try world.bobRotations.rotation(for: world.old.personID) == nil)
        #expect(world.bobsKeyForKiri == rotated.publicKey.rawRepresentation)
    }

    @Test
    func `Only the rotations of a removed signer stop standing, for each identity on its own`() throws {
        let world = try World()
        let other = UUID()
        let byMac = try SyncPairingRotation(
            pairing: ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey()), epoch: 1,
            journal: world.before.journal, device: world.mac,
        )
        let byTablet = try SyncPairingRotation(
            pairing: ShareIdentity(personID: other, privateKey: Curve25519.KeyAgreement.PrivateKey()), epoch: 1,
            journal: world.before.journal, device: world.tablet,
        )
        try world.bobRotations.take(byMac, replacing: [world.old.publicKey.rawRepresentation], anchor: world.before.anchor)
        try world.bobRotations.take(byTablet, replacing: [], anchor: world.before.anchor)
        #expect(try !world.bobRotator.revertForged())

        #expect(try world.bobMembers.merge(world.after, identity: world.bobPhone))
        #expect(try world.bobRotator.revertForged())
        #expect(try world.bobRotations.rotation(for: world.old.personID) == byMac)
        #expect(try world.bobRotations.rotation(for: other) == nil)
        #expect(try world.bobRotations.current(for: world.old.personID, key: world.old.publicKey.rawRepresentation) == byMac.key)
    }

    @Test
    func `A rotation that arrives while the decoy journal shows is taken once the real one does`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let relay = transport(world.bobPhone, relay: world.relay)
        _ = try world.bobProfiles.addDecoyProfile()
        world.bobProfiles.setLens(.decoy)

        _ = try await world.bobRotator.take(world.announcement(rotated), from: world.mac.device, journal: world.bobRecord.journal, relay: relay)
        #expect(try world.bobRotations.rotation(for: world.old.personID) == nil)
        #expect(try world.relay.items(in: world.bobsMailbox(to: rotated)).isEmpty)

        world.bobProfiles.setLens(.real)
        #expect(try await world.bobRotator.take(
            world.announcement(rotated), from: world.mac.device, journal: world.bobRecord.journal, relay: relay,
        ))
        #expect(world.bobsKeyForKiri == rotated.publicKey.rawRepresentation)
    }

    // MARK: The owner's devices

    @Test
    func `The owner's device rotates once, announces with backoff, goes weekly after a month and starts over when heard from`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        #expect(try await !world.macRotator.rotateIfOwed(own: world.after.resolve()))
        #expect(world.macIdentities.epoch(for: world.macProfiles.owner.id) == 1)
        let relay = transport(world.mac, relay: world.relay)
        let own = try world.after.resolve()
        func sends() -> Int {
            world.relay.items(in: world.bobsDeviceMailbox).count
        }

        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 1)
        let signed = world.macMembers.signedRotation
        #expect(signed?.key == rotated.publicKey.rawRepresentation)
        world.clock.advance(hours: 1)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 1)
        world.clock.advance(hours: 5)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 2)
        #expect(world.macMembers.signedRotation == signed)

        // Past the first week, daily.
        world.clock.advance(hours: 7 * 24)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 3)
        world.clock.advance(hours: 12)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 3)
        world.clock.advance(hours: 12)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 4)

        // A month after the first, weekly while Bob waits and is linked.
        world.clock.advance(hours: 23 * day)
        try await world.macRotator.announce(own: own, relay: relay)
        let weekly = sends()
        world.clock.advance(hours: 6 * day)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == weekly)
        world.clock.advance(hours: day)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == weekly + 1)

        // Once Bob holds the key, nobody is waiting.
        try world.macAcknowledgments.record(world.bob.personID, key: rotated.publicKey.rawRepresentation)
        world.clock.advance(hours: 7 * day)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == weekly + 1)
    }

    @Test
    func `After a month of silence, an envelope from Bob's device starts the announcements over`() async throws {
        let world = try World()
        _ = try await world.rotateMac()
        let relay = transport(world.mac, relay: world.relay)
        let own = try world.after.resolve()
        func sends() -> Int {
            world.relay.items(in: world.bobsDeviceMailbox).count
        }
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 1)

        // Bob's phone is off for 31 days; nothing in either record changes.
        world.clock.advance(hours: 31 * day)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 2)
        world.clock.advance(hours: 6)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 2)

        // A device of nobody waiting changes nothing; a batch from Bob's phone starts the 6-hour
        // schedule over.
        try await world.macRotator.heard(from: [world.phone.device], own: own)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 2)
        try await world.macRotator.heard(from: [world.bobPhone.device], own: own)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 3)
        world.clock.advance(hours: 6)
        try await world.macRotator.announce(own: own, relay: relay)
        #expect(sends() == 4)
    }

    @Test
    func `A device whose pairings send failed is still answered by a rotation`() async throws {
        let world = try World()
        try world.macMembers.pairingsSending(to: [world.tablet.device])
        #expect(world.macMembers.pairingsReceivers == [world.tablet.device])
        try world.macMembers.save(world.after)
        #expect(try await world.macRotator.rotateIfOwed(own: world.after.resolve()))
    }

    @Test
    func `A person who acknowledged an intermediate key keeps it, and every rotated-out key goes after the deadline`() async throws {
        let world = try World()
        let carol = ShareIdentity.make()
        try world.macProfiles.savePerson(
            personID: carol.personID, name: "Carol", avatar: .monogram(for: "Carol"), publicKey: carol.publicKey.rawRepresentation,
            pairedAs: world.macProfiles.owner.id,
        )
        let profile = world.macProfiles.owner.id
        let k0 = world.old
        let k1 = try #require(try SyncLinkedMirror.rotateOwnerKey(
            directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        )).identity
        try world.macAcknowledgments.record(world.bob.personID, key: k1.publicKey.rawRepresentation)
        world.clock.advance(hours: 1)
        let k2 = try #require(try SyncLinkedMirror.rotateOwnerKey(
            directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        )).identity

        let pairings = try #require(SyncLinkedMirror.ownPairings(
            directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        ))
        let bobs = try #require(pairings.first { $0.person == world.bob.personID })
        let carols = try #require(pairings.first { $0.person == carol.personID })
        #expect(bobs.privateKey == k1.privateKey.rawRepresentation)
        #expect(bobs.keys == [k1.privateKey.rawRepresentation, k2.privateKey.rawRepresentation])
        #expect(carols.privateKey == k0.privateKey.rawRepresentation)
        #expect(carols.keys == [k0.privateKey.rawRepresentation, k2.privateKey.rawRepresentation])
        // A build that reads no `keys` pairs under the key each person holds.
        let older = try JSONDecoder().decode(PairingBeforeKeys.self, from: JSONEncoder().encode(bobs))
        #expect(older.privateKey == k1.privateKey.rawRepresentation)

        let bobPerson = try #require(world.macProfiles.person(id: world.bob.personID))
        let carolPerson = try #require(world.macProfiles.person(id: carol.personID))
        func sealing(_ people: [PiruPerson]) throws -> Data {
            try ShareSender.sealingIdentity(
                profileID: profile, to: people, identities: world.macIdentities, acknowledgments: world.macAcknowledgments,
                now: world.clock.now,
            ).publicKey.rawRepresentation
        }
        #expect(try sealing([bobPerson]) == k1.publicKey.rawRepresentation)
        #expect(try sealing([carolPerson]) == k0.publicKey.rawRepresentation)
        #expect(try sealing([bobPerson, carolPerson]) == k2.publicKey.rawRepresentation)
        #expect(world.macIdentities.identity(
            heldBy: world.bob.personID, profileID: profile, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        )?.publicKey.rawRepresentation == k1.publicKey.rawRepresentation)

        // Both earlier keys are still held: tidying keeps them.
        let relay = transport(world.mac, relay: world.relay)
        try await world.macRotator.tidyRetiredKeys(relay: relay)
        #expect(Set(world.macIdentities.retiredIdentities(for: profile).map(\.publicKey.rawRepresentation))
            == [k0.publicKey.rawRepresentation, k1.publicKey.rawRepresentation])

        // A month on, only the current key is used, and the rotated-out ones are forgotten.
        world.clock.advance(hours: 31 * day)
        let late = try #require(SyncLinkedMirror.ownPairings(
            directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        ))
        #expect(late.allSatisfy { $0.keys == nil && $0.privateKey == k2.privateKey.rawRepresentation })
        try await world.macRotator.tidyRetiredKeys(relay: relay)
        #expect(world.macIdentities.retiredIdentities(for: profile).isEmpty)
    }

    @Test
    func `A second rotation moves no earlier key's deadline`() throws {
        let world = try World()
        let carol = ShareIdentity.make()
        try world.macProfiles.savePerson(
            personID: carol.personID, name: "Carol", avatar: .monogram(for: "Carol"), publicKey: carol.publicKey.rawRepresentation,
            pairedAs: world.macProfiles.owner.id,
        )
        func rotate() throws -> ShareIdentity {
            try #require(try SyncLinkedMirror.rotateOwnerKey(
                directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments,
                now: world.clock.now,
            )).identity
        }
        let k1 = try rotate()
        try world.macAcknowledgments.record(world.bob.personID, key: k1.publicKey.rawRepresentation)
        world.clock.advance(hours: 20 * day)
        let k2 = try rotate()
        func held(by person: UUID) -> Data? {
            world.macIdentities.identity(
                heldBy: person, profileID: world.macProfiles.owner.id, acknowledgments: world.macAcknowledgments, now: world.clock.now,
            )?.publicKey.rawRepresentation
        }
        #expect(held(by: carol.personID) == world.old.publicKey.rawRepresentation)

        // Eleven days on, the key Carol holds is 31 days rotated out; the one Bob holds, 11.
        world.clock.advance(hours: 11 * day)
        #expect(held(by: carol.personID) == k2.publicKey.rawRepresentation)
        #expect(held(by: world.bob.personID) == k1.publicKey.rawRepresentation)
    }

    @Test
    func `A clock set forward alone forgets no rotated-out key`() async throws {
        let world = try World()
        _ = try await world.rotateMac()
        var relay = transport(world.mac, relay: world.relay)

        // This device's clock reads past the deadline; the relay's, as last learned, does not.
        world.clock.advance(hours: 30 * day + 2)
        relay.clockOffset = SyncRelayClockOffset(seconds: -3 * 3600)
        try await world.macRotator.tidyRetiredKeys(relay: relay)
        #expect(world.macRetired == [world.old.publicKey.rawRepresentation])

        relay.clockOffset = SyncRelayClockOffset()
        try await world.macRotator.tidyRetiredKeys(relay: relay)
        #expect(world.macRetired.isEmpty)
    }

    @Test
    func `Tidying while the acknowledgments cannot be read deletes nothing`() async throws {
        let world = try World()
        _ = try await world.rotateMac()
        let relay = transport(world.mac, relay: world.relay)
        let waiting = try world.bobAsPeer()
        let oldInbox = try #require(try SyncPairingRotator.inbox(waiting.through(world.old), relay: relay))
        world.relay.deliver(Data(repeating: 1, count: 64), to: oldInbox.mailbox, from: "bob")

        world.clock.advance(hours: 31 * day)
        let locked = world.macRotator(acknowledgments: SyncPairingAcknowledgments(storage: UnreadableSecretStorage()))
        await #expect(throws: SecretStorageError.self) { try await locked.tidyRetiredKeys(relay: relay) }
        #expect(world.macRetired == [world.old.publicKey.rawRepresentation])
        #expect(world.relay.items(in: oldInbox.mailbox).count == 1)
        #expect(world.macMembers.deletedInboxes.isEmpty)
    }

    @Test
    func `A message under the current key acknowledges it after the deadline too`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let relay = transport(world.mac, relay: world.relay)

        // Bob's phone took the rotation 40 days late: the keyring uses the current key with him
        // already, and his first message under it is still recorded.
        world.clock.advance(hours: 40 * day)
        let peer = try world.bobAsPeer()
        #expect(peer.earlier.isEmpty)
        #expect(try world.macRotator.owingAcknowledgment([peer]) == [world.bob.personID])
        #expect(try await world.macRotator.recordAcknowledgment(of: peer, relay: relay))
        #expect(try world.macAcknowledgments.proved() == [.init(person: world.bob.personID, key: rotated.publicKey.rawRepresentation)])
        #expect(try world.macRotator.owingAcknowledgment([world.bobAsPeer()]).isEmpty)

        // An unproved entry for the current key is no acknowledgment of it.
        let carol = ShareIdentity.make()
        try world.macProfiles.savePerson(
            personID: carol.personID, name: "Carol", avatar: .monogram(for: "Carol"), publicKey: carol.publicKey.rawRepresentation,
            pairedAs: world.macProfiles.owner.id,
        )
        try world.macAcknowledgments.record(carol.personID, key: rotated.publicKey.rawRepresentation, proved: false)
        let peers = SyncLinkedMirror.pairedPeers(
            directory: world.macProfiles, identities: world.macIdentities, adopted: SyncAdoptedPairings(storage: InMemorySecretStorage()),
            acknowledgments: world.macAcknowledgments, rotations: SyncTakenRotations(storage: InMemorySecretStorage()),
            now: world.clock.now,
        )
        #expect(try world.macRotator.owingAcknowledgment(peers) == [carol.personID])
    }

    @Test
    func `An acknowledgment read from the new mailbox deletes the old one, and Bob is then reached under the new key alone`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let adopted = SyncAdoptedPairings(storage: InMemorySecretStorage())
        func peer() throws -> SyncPairedPeer {
            try #require(SyncLinkedMirror.pairedPeers(
                directory: world.macProfiles, identities: world.macIdentities, adopted: adopted,
                acknowledgments: world.macAcknowledgments, rotations: SyncTakenRotations(storage: InMemorySecretStorage()),
                now: world.clock.now,
            ).first)
        }
        let waiting = try peer()
        #expect(waiting.earlier.map(\.publicKey.rawRepresentation) == [world.old.publicKey.rawRepresentation])

        // Something waits in the old mailbox when Bob's answer arrives.
        let relay = transport(world.mac, relay: world.relay)
        let oldInbox = try #require(try SyncPairingRotator.inbox(waiting.through(world.old), relay: relay))
        world.relay.deliver(Data(repeating: 1, count: 64), to: oldInbox.mailbox, from: "bob")
        #expect(world.relay.items(in: oldInbox.mailbox).count == 1)

        #expect(try await world.macRotator.recordAcknowledgment(of: waiting, relay: relay))
        #expect(world.relay.items(in: oldInbox.mailbox).isEmpty)
        #expect(world.macMembers.deletedInboxes.contains(
            SyncMembershipStore.deletedInbox(world.bob.personID, key: world.old.publicKey.rawRepresentation),
        ))
        let after = try peer()
        #expect(after.earlier.isEmpty)
        #expect(after.identities.map(\.publicKey.rawRepresentation) == [rotated.publicKey.rawRepresentation])
        let pairing = try #require(SyncLinkedMirror.ownPairings(
            directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments, now: world.clock.now,
        )?.first)
        #expect(pairing.keys == nil)
        #expect(pairing.privateKey == rotated.privateKey.rawRepresentation)

        // Nobody holds the old key now: tidying forgets it.
        try await world.macRotator.tidyRetiredKeys(relay: relay)
        #expect(world.macIdentities.retiredIdentities(for: world.macProfiles.owner.id).isEmpty)
    }

    @Test
    func `On a rotated-out key only what refreshes a link that stands is taken`() throws {
        let world = try World()
        let linked = SyncLinkedJournal(
            journal: world.bobRecord.journal, sharer: world.bob.personID, me: world.old.personID, sharerName: "Bob",
            sharerKey: world.bob.publicKey.rawRepresentation,
        )
        let invite = SyncPersonLink.Message.invite(SyncPersonLink.Invite(
            id: UUID(), journal: world.bobRecord.journal, record: world.bobRecord, links: SyncLinksRecord(journal: world.bobRecord.journal),
            share: "share", scope: .everything,
        ))
        #expect(invite.isTakenOnRetiredKey(from: world.bob.personID, linked: linked, follows: nil, followed: nil))
        #expect(!invite.isTakenOnRetiredKey(from: world.bob.personID, linked: nil, follows: nil, followed: nil))
        #expect(!invite.isTakenOnRetiredKey(from: UUID(), linked: linked, follows: nil, followed: nil))

        let accept = try SyncPersonLink.Message.accept(SyncPersonLink.Accept(
            invite: UUID(), journal: world.before.journal, share: "share", record: world.bobRecord, identity: world.bobPhone,
        ))
        let followed = try world.bobRecord.resolve()
        #expect(accept.isTakenOnRetiredKey(from: world.bob.personID, linked: nil, follows: world.bobRecord.anchor, followed: followed))
        #expect(!accept.isTakenOnRetiredKey(from: world.bob.personID, linked: nil, follows: nil, followed: nil))
        let thiefs = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: world.tablet, name: "", platform: "iOS", now: 1,
        )
        let forged = try SyncPersonLink.Message.accept(SyncPersonLink.Accept(
            invite: UUID(), journal: world.before.journal, share: "share", record: thiefs, identity: world.tablet,
        ))
        #expect(!forged.isTakenOnRetiredKey(from: world.bob.personID, linked: nil, follows: world.bobRecord.anchor, followed: followed))

        let holds = SyncPersonLink.Message.holds(.init(key: Data(count: 32)))
        #expect(!holds.isTakenOnRetiredKey(from: world.bob.personID, linked: linked, follows: nil, followed: nil))

        let card = SyncPersonCard(name: "Bob", avatarKind: .monogram, avatarText: "B", photo: nil)
        #expect(!SyncPersonLink.Message.card(card).isTakenOnRetiredKey(from: world.bob.personID, linked: linked, follows: nil, followed: nil))
        #expect(!SyncPersonLink.Message.hello(card).isTakenOnRetiredKey(from: world.bob.personID, linked: linked, follows: nil, followed: nil))
    }

    @Test
    func `A hello from a paired person to the rotated hello mailbox proves they hold the new key`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let store = SyncHelloStore(directory: FileManager.default.temporaryDirectory.appending(path: "rotation-hello-\(UUID().uuidString)"))
        let card = SyncPersonCard(name: "Bob", avatarKind: .monogram, avatarText: "B", photo: nil)

        // A hello under the retired key records no acknowledgment of it.
        let oldBlob = try SyncPersonLink.seal(.hello(card), from: world.bob, to: world.old.personID, key: world.old.publicKey)
        let oldHello = try SyncPersonLink.openHello(oldBlob, with: world.old)
        #expect(SyncHelloIntake.take(
            oldHello, openedWith: world.old, directory: world.macProfiles, identities: world.macIdentities, store: store,
            acknowledgments: world.macAcknowledgments,
        ) == .known)
        #expect(try world.macAcknowledgments.proved().isEmpty)

        // A hello under another key claiming Bob's id is dropped and records nothing.
        let impostor = ShareIdentity(personID: world.bob.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let fakeBlob = try SyncPersonLink.seal(.hello(card), from: impostor, to: rotated.personID, key: rotated.publicKey)
        let fakeHello = try SyncPersonLink.openHello(fakeBlob, with: rotated)
        #expect(SyncHelloIntake.take(
            fakeHello, openedWith: rotated, directory: world.macProfiles, identities: world.macIdentities, store: store,
            acknowledgments: world.macAcknowledgments,
        ) == .dropped)
        #expect(try world.macAcknowledgments.proved().isEmpty)

        // Bob's real hello to the rotated key proves he holds it.
        let blob = try SyncPersonLink.seal(.hello(card), from: world.bob, to: rotated.personID, key: rotated.publicKey)
        let opened = try SyncPersonLink.openHello(blob, with: rotated)
        #expect(SyncHelloIntake.take(
            opened, openedWith: rotated, directory: world.macProfiles, identities: world.macIdentities, store: store,
            acknowledgments: world.macAcknowledgments,
        ) == .known)
        #expect(try world.macAcknowledgments.proved() == [.init(person: world.bob.personID, key: rotated.publicKey.rawRepresentation)])
        #expect(try world.bobAsPeer().earlier.isEmpty)

        // Someone newly paired after rotation is kept as holding the current key, unproved.
        let carol = ShareIdentity.make()
        let code = PairingCode(
            personID: carol.personID, publicKey: carol.publicKey.rawRepresentation, name: "Carol", avatar: .monogram(for: "Carol"),
        )
        _ = try ShareReceiver.pair(
            with: code, directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments,
        )
        let current = rotated.publicKey.rawRepresentation
        #expect(try world.macAcknowledgments.held().contains(.init(person: carol.personID, key: current)))
        #expect(try !world.macAcknowledgments.proved().contains(.init(person: carol.personID, key: current)))
    }

    @Test
    func `A card sealed to the current key opens and acknowledges it, while a retired-key card is refused`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let card = SyncPersonCard(name: "Bob", avatarKind: .emoji, avatarText: "🦊", photo: nil)
        let blob = try SyncPersonLink.seal(.card(card), from: world.bob, to: rotated.personID, key: rotated.publicKey)
        let opened = try SyncPersonLink.open(blob, with: rotated, from: world.bob.personID, key: world.bob.publicKey.rawRepresentation)
        #expect(opened == .card(card))
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(blob, with: world.old, from: world.bob.personID, key: world.bob.publicKey.rawRepresentation)
        }
        let peer = try world.bobAsPeer()
        #expect(try world.macRotator.owingAcknowledgment([peer]) == [world.bob.personID])
        #expect(try await world.macRotator.recordAcknowledgment(of: peer, relay: transport(world.mac, relay: world.relay)))
        #expect(try world.macAcknowledgments.proved() == [.init(person: world.bob.personID, key: rotated.publicKey.rawRepresentation)])
    }

    @Test
    func `What a build that knows no rotation cannot read costs it that message alone`() throws {
        let world = try World()
        let rotated = ShareIdentity(personID: world.old.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let holds = try JSONEncoder().encode(SyncPersonLink.Message.holds(.init(key: rotated.publicKey.rawRepresentation)))
        #expect(throws: (any Error).self) { try JSONDecoder().decode(MessageBeforeHolds.self, from: holds) }
        let older = [#"{"membership":"#, #"{"welcome":"#, #"{"linked":"#, #"{"links":"#, #"{"pairings":"#, #"{"leave":"#, #"{"depart":"#]
        let announcement = try SyncControlEnvelope.rotation(world.announcement(rotated)).encoded
        let acknowledgments = try SyncControlEnvelope.acknowledged([.init(person: world.bob.personID, key: Data(count: 32))]).encoded
        for envelope in [announcement, acknowledgments] {
            #expect(!older.contains { envelope.starts(with: Data($0.utf8)) })
            #expect(SyncControlEnvelope.peek(envelope) != nil)
        }
    }

    @Test
    func `The departed device's copy of the old key opens nothing sealed to the new one`() async throws {
        let world = try World()
        let rotated = try await world.rotateMac()
        let holds = try SyncPersonLink.seal(
            .holds(.init(key: rotated.publicKey.rawRepresentation)), from: world.bob, to: rotated.personID, key: rotated.publicKey,
        )
        #expect(throws: (any Error).self) {
            try SyncPersonLink.open(holds, with: world.old, from: world.bob.personID, key: world.bob.publicKey.rawRepresentation)
        }
        let share = try ShareEnvelope.seal(Data("night".utf8), from: world.bob, to: [(rotated.personID, rotated.publicKey)])
        #expect(try share.open(with: rotated) == Data("night".utf8))
        #expect(throws: (any Error).self) { try share.open(with: world.old) }
    }

    // MARK: Session shares

    @Test
    func `A share sealed to the key its sender holds opens until they acknowledge the new one or the deadline passes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let world = try World()
        let data = try await shareToKiri(from: world.bobProfiles, identities: world.bobIdentities, kiri: world.old.personID)

        let rotated = try await world.rotateMac()
        func open(_ acknowledgments: SyncPairingAcknowledgments) throws -> ShareReceiver.Opened {
            try ShareReceiver.open(
                data, directory: world.macProfiles, identities: world.macIdentities, acknowledgments: acknowledgments, now: world.clock.now,
            )
        }
        let opened = try open(world.macAcknowledgments)
        #expect(opened.senderID == world.bob.personID)
        #expect(opened.acknowledgedKey == nil)

        let held = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        try held.record(world.bob.personID, key: rotated.publicKey.rawRepresentation)
        #expect(throws: SessionSharingError.damaged) { try open(held) }

        world.clock.advance(hours: 31 * day)
        #expect(throws: SessionSharingError.damaged) { try open(world.macAcknowledgments) }
    }

    @Test
    func `A share sealed to the new key acknowledges it only when its sender is paired under the key that sealed it`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let world = try World()
        let rotated = try await world.rotateMac()
        let current = rotated.publicKey.rawRepresentation
        func open(_ data: Data) throws -> ShareReceiver.Opened {
            try ShareReceiver.open(
                data, directory: world.macProfiles, identities: world.macIdentities, acknowledgments: world.macAcknowledgments,
                now: world.clock.now,
            )
        }

        // Bob's phone took the rotation, so his share is sealed to the new key, from his paired key.
        try SyncLinkedMirror.rekey(
            world.old.personID, to: current, directory: world.bobProfiles, adopted: SyncAdoptedPairings(storage: InMemorySecretStorage()),
        )
        let fromBob = try await open(shareToKiri(from: world.bobProfiles, identities: world.bobIdentities, kiri: world.old.personID))
        #expect(fromBob.acknowledgedKey == current)
        #expect(fromBob.acknowledgmentProved)

        // Dan, whom the Mac never paired, holds the current key from Kiri's invite: nothing he says is proof.
        let danIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let danProfiles = try makeScratchProfileDirectory(identities: danIdentities).0
        try danProfiles.savePerson(
            personID: world.old.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: current, pairedAs: danProfiles.owner.id,
        )
        let fromDan = try await open(shareToKiri(from: danProfiles, identities: danIdentities, kiri: world.old.personID))
        #expect(fromDan.sender == .new)
        #expect(fromDan.acknowledgedKey == current)
        #expect(!fromDan.acknowledgmentProved)

        // Eve, also never paired, sends to Kiri's rotated-out key: anyone who kept it could have
        // sealed that in her name.
        let eveIdentities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let eveProfiles = try makeScratchProfileDirectory(identities: eveIdentities).0
        try eveProfiles.savePerson(
            personID: world.old.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: world.old.publicKey.rawRepresentation,
            pairedAs: eveProfiles.owner.id,
        )
        let fromEve = try await shareToKiri(from: eveProfiles, identities: eveIdentities, kiri: world.old.personID)
        #expect(throws: SessionSharingError.damaged) { try open(fromEve) }
    }

    // MARK: Stores

    @Test
    func `Only proved acknowledgments reach the owner's other devices, and an unproved one can become proved`() throws {
        let store = SyncPairingAcknowledgments(storage: InMemorySecretStorage())
        let bob = UUID(), carol = UUID(), key = Data(repeating: 7, count: 32)
        #expect(try store.record(carol, key: key, proved: false))
        #expect(try store.record(bob, key: key))
        #expect(try !store.record(bob, key: key))
        #expect(try !store.take([.init(person: bob, key: Data(count: 3))]))
        #expect(try store.held() == [.init(person: bob, key: key), .init(person: carol, key: key)])
        #expect(try store.proved() == [.init(person: bob, key: key)])
        #expect(try store.take([.init(person: carol, key: key)]))
        #expect(try Set(store.proved()) == [.init(person: bob, key: key), .init(person: carol, key: key)])
        #expect(try !store.record(carol, key: key, proved: false))
    }

    @Test
    func `A Keychain item that cannot be read or decoded is never written over`() throws {
        let unreadable = UnreadableSecretStorage()
        let acknowledgments = SyncPairingAcknowledgments(storage: unreadable)
        #expect(throws: SecretStorageError.self) { try acknowledgments.record(UUID(), key: Data(repeating: 1, count: 32)) }
        #expect(throws: SecretStorageError.self) { try acknowledgments.take([.init(person: UUID(), key: Data(repeating: 1, count: 32))]) }
        let rotations = SyncTakenRotations(storage: unreadable)
        let world = try World()
        let rotation = try SyncPairingRotation(pairing: world.old, epoch: 1, journal: world.before.journal, device: world.mac)
        #expect(throws: SecretStorageError.self) { try rotations.take(rotation, replacing: [], anchor: "a") }
        #expect(throws: SecretStorageError.self) { try rotations.rotation(for: world.old.personID) }
        #expect(throws: SecretStorageError.self) { try acknowledgments.proved() }
        #expect(throws: SecretStorageError.self) {
            try SyncPairingKeyring(profileID: world.macProfiles.owner.id, identities: world.macIdentities, acknowledgments: acknowledgments, now: 0)
        }
        #expect(unreadable.writeCount == 0)

        let garbled = InMemorySecretStorage()
        try garbled.write(Data("not json".utf8))
        #expect(throws: SyncPairingAcknowledgments.Unreadable.self) {
            try SyncPairingAcknowledgments(storage: garbled).record(UUID(), key: Data(repeating: 1, count: 32))
        }
        #expect(throws: SyncPairingAcknowledgments.Unreadable.self) {
            try SyncTakenRotations(storage: garbled).take(rotation, replacing: [], anchor: "a")
        }
        #expect(garbled.stored == Data("not json".utf8))
    }

    @Test
    func `A rotation of one owner too many is refused aloud`() throws {
        let rotations = SyncTakenRotations(storage: InMemorySecretStorage())
        let device = makeDevice(), journal = UUID()
        func rotation() throws -> SyncPairingRotation {
            try SyncPairingRotation(pairing: .make(), epoch: 1, journal: journal, device: device)
        }
        for _ in 0 ..< SyncTakenRotations.maxCount {
            try rotations.take(rotation(), replacing: [], anchor: "a")
        }
        #expect(throws: SyncTakenRotations.Full.self) { try rotations.take(rotation(), replacing: [], anchor: "a") }
        #expect(try rotations.steps().count == SyncTakenRotations.maxCount)
    }
}
