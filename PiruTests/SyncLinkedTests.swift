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

    /// Admits `identity` as one of `person`'s devices on an owner device's signature, following
    /// the record anchored at `follows`.
    mutating func admitLinked(
        _ identity: SyncIdentity, person: UUID, follows: String = "own", by signer: SyncIdentity, now: Int64,
    ) throws {
        try admitLinked(
            Member(
                device: identity.device, person: person, signingKey: identity.signingKey.publicKey.rawRepresentation,
                agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
                addedBy: signer.device, addedAt: now, removed: false,
            ),
            person: person, follows: follows, by: signer, now: now,
        )
    }

    /// Signs a statement as `signer` the way a device that ignores the app's checks would, over
    /// the record's current frontier, and offers it to the record. Answers whether it was stored.
    @discardableResult
    mutating func forge(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, person: UUID?, keys: SyncIdentity? = nil,
        scope: SyncShareScope? = nil, admissionKey: Data? = nil, signer: SyncIdentity,
    ) throws -> Bool {
        let statement = try SyncMembershipStatement(
            kind: kind, journal: journal, device: device, signer: signer.device, person: person,
            signingKey: keys?.signingKey.publicKey.rawRepresentation, agreementKey: keys?.agreementKey.publicKey.rawRepresentation,
            name: "", platform: "iOS", admissionKey: admissionKey,
            admissionAgreementKey: admissionKey.map { _ in Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation },
            scope: scope?.rawValue, at: 50, seen: resolve().frontier,
        )
        return try insert(SignedSyncMembershipStatement.sign(statement, with: signer.signingKey))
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
        try record.admitLinked(samPhone, person: sam, by: mac, now: 4)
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

/// Sam's own journal, founded on his phone, beside Kiri's journal shared with him and followed
/// from his record on Kiri's Mac.
private struct FollowedJournal {
    let mac = makeIdentity(), phone = makeIdentity()
    let samPhone = makeIdentity(), samTablet = makeIdentity()
    let kiri = UUID(), sam = UUID(), samOwner = UUID()
    var kiris: SyncMembershipRecord
    var sams: SyncMembershipRecord

    init() throws {
        var kiris = try SyncMembershipRecord.found(journal: UUID(), person: kiri, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try kiris.admit(phone, person: kiri, by: mac, now: 2)
        try kiris.share(with: sam, scope: .everything, by: mac, now: 3)
        var sams = try SyncMembershipRecord.found(
            journal: UUID(), person: samOwner, identity: samPhone, name: "Phone", platform: "iOS", now: 1,
        )
        try sams.admit(samTablet, person: samOwner, by: samPhone, now: 2)
        SyncLinkedFollow.follow(sam, in: &kiris, own: [sams], pins: [sams.anchor], by: mac, now: 4)
        self.kiris = kiris
        self.sams = sams
    }

    /// Kiri's Mac follows Sam's record as it stands.
    @discardableResult
    mutating func follow(now: Int64 = 10) -> Bool {
        SyncLinkedFollow.follow(sam, in: &kiris, own: [sams], by: mac, now: now)
    }

    func active() throws -> Set<SyncDeviceID> {
        try Set(kiris.resolve().active.filter { $0.person == sam }.map(\.device))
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

    /// Everything a linked device signs, each as one that ignores the app's own checks would,
    /// its own person's devices included: none of it is stored.
    @Test(arguments: [
        "admit an owner device", "admit another person's device", "admit its own person's device",
        "remove its own person's device", "remove an owner device", "rekey", "share with someone else",
        "widen its own scope", "stop sharing with itself", "found",
    ])
    func `A linked device's statement is never stored`(_ forgery: String) throws {
        var home = try SharedJournal(scope: .sessions)
        let samTablet = makeIdentity()
        try home.record.admitLinked(samTablet, person: home.sam, by: home.mac, now: 5)
        let before = try home.outcome()
        let statements = home.record.statements
        let stranger = makeIdentity()
        let signer = home.samPhone
        let stored = switch forgery {
        case "admit an owner device":
            try home.record.forge(.admit, about: stranger.device, person: home.kiri, keys: stranger, signer: signer)
        case "admit another person's device":
            try home.record.forge(.admit, about: stranger.device, person: UUID(), keys: stranger, signer: signer)
        case "admit its own person's device":
            try home.record.forge(.admit, about: stranger.device, person: home.sam, keys: stranger, signer: signer)
        case "remove its own person's device":
            try home.record.forge(.remove, about: samTablet.device, person: nil, signer: signer)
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
        #expect(!stored)
        var merged = home.record
        merged.merge(home.record)
        #expect(merged.statements == statements)
        #expect(try home.outcome() == before)
    }

    @Test
    func `An owner device admits a linked device again after removing it, and a concurrent removal wins`() throws {
        var home = try SharedJournal()
        try home.record.remove(home.samPhone.device, by: home.mac, now: 10)
        #expect(try !home.record.resolve().isActive(home.samPhone.device))
        try home.record.admitLinked(home.samPhone, person: home.sam, by: home.phone, now: 11)
        #expect(try home.record.resolve().isActive(home.samPhone.device))

        var onMac = home.record, onPhone = home.record
        try onMac.remove(home.samPhone.device, by: home.mac, now: 12)
        try onPhone.admitLinked(home.samPhone, person: home.sam, by: home.phone, now: 12)
        #expect(onPhone.statements == home.record.statements)
        try onPhone.remove(home.samPhone.device, by: home.phone, now: 12)
        try onPhone.admitLinked(home.samPhone, person: home.sam, by: home.phone, now: 13)
        onMac.merge(onPhone)
        onPhone.merge(onMac)
        #expect(try onMac.resolve() == onPhone.resolve())
        #expect(try !onMac.resolve().isActive(home.samPhone.device))
    }

    /// Two owner devices admit one id concurrently, under Sam and under Alex: the admission
    /// first by id takes it, on every replica, and the other person's owner device cannot admit
    /// it for them.
    @Test
    func `An id two people's admissions name goes to the admission first by id`() throws {
        var home = try SharedJournal()
        let alex = UUID(), contested = makeIdentity()
        try home.record.share(with: alex, scope: .everything, by: home.mac, now: 5)
        var onMac = home.record, onPhone = home.record
        try onMac.admitLinked(contested, person: home.sam, by: home.mac, now: 6)
        try onPhone.admitLinked(contested, person: alex, by: home.phone, now: 6)
        let forSam = try #require(onMac.resolve().members[contested.device]?.admission)
        let forAlex = try #require(onPhone.resolve().members[contested.device]?.admission)
        let (winner, loser) = forSam < forAlex ? (home.sam, alex) : (alex, home.sam)
        var merged = onMac, other = onPhone
        merged.merge(onPhone)
        other.merge(onMac)
        let resolved = try merged.resolve()
        #expect(try other.resolve().members == resolved.members)
        #expect(resolved.isActive(contested.device))
        #expect(resolved.members[contested.device]?.person == winner)
        #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            try merged.admitLinked(contested, person: loser, by: home.mac, now: 7)
        }
    }

    /// Kiri shares with Alex, whose tablet is admitted and whose phone was admitted and removed.
    /// Sam's own record names both ids as his: following it admits neither under Sam, and both
    /// stay Alex's.
    @Test(arguments: [false, true])
    func `The follower never admits an id the owner's record names under another person`(copied: Bool) throws {
        var home = try FollowedJournal()
        let alex = UUID(), alexPhone = makeIdentity(), alexTablet = makeIdentity()
        try home.kiris.share(with: alex, scope: .everything, by: home.mac, now: 5)
        try home.kiris.admitLinked(alexPhone, person: alex, follows: "alex", by: home.mac, now: 6)
        try home.kiris.admitLinked(alexTablet, person: alex, follows: "alex", by: home.mac, now: 7)
        try home.kiris.remove(alexPhone.device, by: home.mac, now: 8)
        for device in [alexPhone, alexTablet] {
            let claim = copied ? device : SyncIdentity(device: device.device, signingKey: makeIdentity().signingKey, agreementKey: device.agreementKey)
            try home.sams.admit(claim, person: home.samOwner, by: home.samPhone, now: 9)
        }
        let before = try home.kiris.resolve()
        let changed = home.follow()
        #expect(!changed)
        let resolved = try home.kiris.resolve()
        #expect(resolved.members[alexPhone.device] == before.members[alexPhone.device])
        #expect(resolved.members[alexTablet.device] == before.members[alexTablet.device])
        #expect(resolved.members[alexPhone.device]?.person == alex)
        #expect(resolved.isActive(alexTablet.device))
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
    }

    /// An owner device admits, as Sam's, a device with the id of Kiri's phone (with its keys or
    /// others) before it heard of the phone: the phone stays Kiri's and active.
    @Test(arguments: [false, true])
    func `An owner device's id never goes to a linked person`(copied: Bool) throws {
        var home = try SharedJournal()
        let tablet = makeIdentity()
        var before = home.record
        try home.record.admit(tablet, person: home.kiri, by: home.mac, now: 5)
        let squat = copied ? tablet : SyncIdentity(device: tablet.device, signingKey: makeIdentity().signingKey, agreementKey: tablet.agreementKey)
        try before.admitLinked(squat, person: home.sam, by: home.phone, now: 5)
        home.record.merge(before)
        let resolved = try home.record.resolve()
        #expect(resolved.isActive(tablet.device))
        #expect(resolved.members[tablet.device]?.person == home.kiri)
        #expect(resolved.members[tablet.device]?.signingKey == tablet.signingKey.publicKey.rawRepresentation)
        #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            try home.record.admitLinked(tablet, person: home.sam, by: home.mac, now: 6)
        }
    }

    @Test
    func `Stopping retires the person's devices`() throws {
        var home = try SharedJournal()
        try home.record.stopSharing(with: home.sam, by: home.phone, now: 30)
        let stopped = try home.record.resolve()
        #expect(stopped.shares[home.sam]?.scope == nil)
        #expect(stopped.membership.devices[home.samPhone.device]?.retired == true)
        #expect(stopped.membership.writers.contains(home.sam))
        #expect(stopped.membership.recipients(besides: home.mac.device) == [home.phone.device])
        #expect(home.record.stopNotice(for: home.sam) != nil)
        #expect(throws: SyncMembershipRecord.SignError.notShared) {
            try home.record.admitLinked(makeIdentity(), person: home.sam, by: home.mac, now: 31)
        }

        try home.record.share(with: home.sam, scope: .sessions, by: home.mac, now: 40)
        let again = try home.record.resolve()
        #expect(again.membership.readers[home.sam] == .sessions)
        #expect(again.membership.devices[home.samPhone.device]?.retired == false)
    }

    @Test
    func `Only an owner device signs a share, a stop or a linked admission`() throws {
        var home = try SharedJournal()
        #expect(throws: (any Error).self) { try home.record.share(with: UUID(), scope: .everything, by: home.samPhone, now: 50) }
        #expect(throws: (any Error).self) { try home.record.stopSharing(with: home.sam, by: home.samPhone, now: 50) }
        #expect(throws: (any Error).self) {
            try home.record.admitLinked(makeIdentity(), person: home.sam, by: home.samPhone, now: 50)
        }
        #expect(throws: SyncMembershipRecord.SignError.notShared) {
            try home.record.admit(makeIdentity(), person: home.sam, by: home.mac, now: 50)
        }
    }
}

@Suite("Sync linked people: following a person's own record")
struct SyncLinkedFollowTests {
    @Test
    func `The accept admits the devices the person's own record holds, following its anchor`() throws {
        let home = try FollowedJournal()
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
        #expect(home.kiris.follows(of: home.sam) == [home.sams.anchor])
        #expect(home.kiris.followedAnchors == [home.sams.anchor])
        #expect(try home.kiris.resolve().members[home.samTablet.device]?.follows == home.sams.anchor)
    }

    /// Sam joins a laptop, removes the tablet and admits Kiri's phone id in his own record:
    /// Kiri's Mac admits the laptop, removes the tablet and leaves the phone Kiri's. Following
    /// again signs nothing.
    @Test
    func `The owner's record follows what the person's own record does`() throws {
        var home = try FollowedJournal()
        let laptop = makeIdentity()
        try home.sams.admit(laptop, person: home.samOwner, by: home.samTablet, now: 3)
        try home.sams.remove(home.samTablet.device, by: home.samPhone, now: 4)
        try home.sams.admit(home.phone, person: home.samOwner, by: home.samPhone, now: 5)
        let changed = home.follow()
        #expect(changed)
        #expect(try home.active() == [home.samPhone.device, laptop.device])
        #expect(try home.kiris.resolve().members[home.phone.device]?.person == home.kiri)
        let again = home.follow()
        #expect(!again)
    }

    /// Kiri's phone follows a newer copy of Sam's record, which admits a laptop and removes the
    /// tablet. Kiri's Mac, whose copy is older, neither removes the laptop nor admits the tablet
    /// again, however often it follows, and spends no admission; once its copy catches up it is
    /// in step.
    @Test
    func `A copy older than another owner device's undoes nothing that one followed`() throws {
        var home = try FollowedJournal()
        let laptop = makeIdentity()
        var newer = home.sams
        try newer.admit(laptop, person: home.samOwner, by: home.samPhone, now: 3)
        try newer.remove(home.samTablet.device, by: home.samPhone, now: 4)
        let followed = SyncLinkedFollow.follow(home.sam, in: &home.kiris, own: [newer], by: home.phone, now: 5)
        #expect(followed)
        #expect(try home.active() == [home.samPhone.device, laptop.device])
        let admissions = home.kiris.linkedAdmissionsSinceShare(of: home.sam)
        for now in Int64(10) ..< 13 {
            let changed = home.follow(now: now)
            #expect(!changed)
        }
        #expect(try home.active() == [home.samPhone.device, laptop.device])
        #expect(home.kiris.linkedAdmissionsSinceShare(of: home.sam) == admissions)
        home.sams = newer
        let caughtUp = home.follow(now: 13)
        #expect(!caughtUp)
    }

    /// Kiri removes Sam's tablet by hand: following keeps it out, though Sam's record holds it,
    /// until Kiri shares with Sam again.
    @Test
    func `A device the owner removed by hand stays out until the next share`() throws {
        var home = try FollowedJournal()
        try home.kiris.remove(home.samTablet.device, by: home.phone, now: 5)
        let changed = home.follow()
        #expect(!changed)
        #expect(try home.active() == [home.samPhone.device])
        try home.kiris.share(with: home.sam, scope: .everything, by: home.mac, now: 11)
        let again = home.follow(now: 12)
        #expect(again)
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
    }

    /// A thief on Sam's tablet removes his phone in Sam's record, and Kiri's Mac follows. Sam's
    /// laptop, which had not seen it, removes the tablet: the thief's removal falls there, so the
    /// phone is back in Kiri's record and the tablet out.
    @Test
    func `A device a fallen removal took out comes back`() throws {
        var home = try FollowedJournal()
        let laptop = makeIdentity()
        try home.sams.admit(laptop, person: home.samOwner, by: home.samPhone, now: 3)
        home.follow()
        var laptopView = home.sams
        try home.sams.remove(home.samPhone.device, by: home.samTablet, now: 4)
        home.follow()
        #expect(try home.active() == [home.samTablet.device, laptop.device])
        try laptopView.remove(home.samTablet.device, by: laptop, now: 5)
        home.sams.merge(laptopView)
        home.follow()
        #expect(try home.active() == [home.samPhone.device, laptop.device])
    }

    /// Sam's journal admits twenty devices: sixteen go in. Churning them, removing and admitting
    /// fresh ones, stops at the admission cap until Kiri shares again.
    @Test
    func `The caps hold sixteen active devices and a fixed number of admissions per share`() throws {
        var home = try FollowedJournal()
        var extra: [SyncIdentity] = []
        for index in 0 ..< 20 {
            let device = makeIdentity()
            try home.sams.admit(device, person: home.samOwner, by: home.samPhone, now: 10 + Int64(index))
            extra.append(device)
        }
        home.follow()
        #expect(try home.active().count == SyncMembershipRecord.maxLinkedDevices)
        var clock: Int64 = 100
        for _ in 0 ..< 4 where home.kiris.linkedAdmissionsSinceShare(of: home.sam) < SyncMembershipRecord.maxLinkedAdmissions {
            let active = try home.active().subtracting([home.samPhone.device])
            for device in active.sorted() {
                try home.sams.remove(device, by: home.samPhone, now: clock)
                clock += 1
            }
            for _ in 0 ..< SyncMembershipRecord.maxLinkedDevices {
                try home.sams.admit(makeIdentity(), person: home.samOwner, by: home.samPhone, now: clock)
                clock += 1
            }
            home.follow(now: clock)
        }
        #expect(home.kiris.linkedAdmissionsSinceShare(of: home.sam) == SyncMembershipRecord.maxLinkedAdmissions)
        try home.sams.admit(makeIdentity(), person: home.samOwner, by: home.samPhone, now: clock)
        let before = try home.active()
        home.follow(now: clock + 1)
        #expect(try home.active().isSubset(of: before))
        try home.kiris.share(with: home.sam, scope: .everything, by: home.mac, now: clock + 2)
        #expect(home.kiris.linkedAdmissionsSinceShare(of: home.sam) == 0)
        let changed = home.follow(now: clock + 3)
        #expect(changed)
    }

    /// Sam starts a fresh journal and answers a new share from it: his new devices go in, and
    /// those of the old journal go out once one of the new ones is active.
    @Test
    func `A share answered from a fresh journal moves the person`() throws {
        var home = try FollowedJournal()
        let freshPhone = makeIdentity()
        let fresh = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: freshPhone, name: "Phone", platform: "iOS", now: 20,
        )
        try home.kiris.share(with: home.sam, scope: .everything, by: home.mac, now: 21)
        SyncLinkedFollow.follow(home.sam, in: &home.kiris, own: [home.sams, fresh], pins: [fresh.anchor], by: home.mac, now: 22)
        #expect(try home.active() == [freshPhone.device])
        #expect(home.kiris.follows(of: home.sam) == [fresh.anchor])
        #expect(!SyncLinkedFollow.follow(home.sam, in: &home.kiris, own: [home.sams, fresh], by: home.mac, now: 23))
    }

    /// Nothing is followed once sharing stopped, and a device that is not the owner's follows
    /// nothing.
    @Test
    func `Only an owner device follows, and only while shared`() throws {
        var home = try FollowedJournal()
        try home.sams.admit(makeIdentity(), person: home.samOwner, by: home.samPhone, now: 3)
        #expect(!SyncLinkedFollow.follow(home.sam, in: &home.kiris, own: [home.sams], by: home.samPhone, now: 5))
        try home.kiris.stopSharing(with: home.sam, by: home.mac, now: 6)
        let changed = home.follow()
        #expect(!changed)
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

        // The accept carries Kiri's own journal record; Sam's phone admits the devices it holds
        // under Kiri's pairing id.
        let kiris = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: kiriPhone.identity, name: "Kiri's iPhone", platform: "iOS", now: 1,
        )
        try await kiriPhone.transport.send(
            blob: SyncPersonLink.seal(
                .accept(.init(invite: arrived.id, journal: journal, record: kiris)), from: kiriPair, to: samPair.personID,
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
        #expect(SyncLinkedFollow.follow(
            kiriPair.personID, in: &record, own: [accept.record], pins: [accept.record.anchor], by: samPhone.identity, now: 4,
        ))
        #expect(try record.resolve().isActive(kiriPhone.identity.device))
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
