import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

private func makeIdentity() -> SyncIdentity {
    SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
}

private extension SyncMembershipRecord {
    mutating func admit(_ identity: SyncIdentity, name: String = "", by signer: SyncIdentity, now: Int64) throws {
        try admit(
            identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: name, platform: "iOS", by: signer, now: now,
        )
    }

    /// Signs a membership statement as `signer` the way a device that ignores the app's checks
    /// would, over the record's frontier. Answers whether the record stored it.
    mutating func forge(_ kind: SyncMembershipStatement.Kind, person: UUID, device: SyncIdentity, by signer: SyncIdentity) throws -> Bool {
        let statement = try SyncMembershipStatement(
            kind: kind, journal: journal, device: device.device, signer: signer.device, person: person,
            signingKey: kind == .admit ? device.signingKey.publicKey.rawRepresentation : nil,
            agreementKey: kind == .admit ? device.agreementKey.publicKey.rawRepresentation : nil,
            scope: kind == .share ? SyncShareScope.everything.rawValue : nil, epoch: kind == .admit ? nil : 9, at: 50,
            seen: resolve().frontier,
        )
        return try insert(SignedSyncMembershipStatement.sign(statement, with: signer.signingKey))
    }
}

private extension SyncLinksRecord {
    /// `statement`, signed by `signer` under `context`, merged in as gossip would bring it.
    mutating func forge(
        _ statement: SyncMembershipStatement, by signer: SyncIdentity, own: SyncMembershipRecord.Resolved,
        context: Data = SignedSyncMembershipStatement.linksContext,
    ) throws {
        let signed = try SignedSyncMembershipStatement.sign(statement, with: signer.signingKey, context: context)
        merge(SyncLinksRecord(journal: journal, statements: [signed.id: signed]), own: own)
    }

    /// The latest statement `signer` made about `person`.
    func head(of signer: SyncDeviceID, about person: UUID) -> String? {
        let own = statements.compactMap { id, signed in signed.statement.map { (id, $0) } }
            .filter { $0.1.signer == signer && $0.1.person == person }
        let named = Set(own.compactMap(\.1.prior))
        return own.map(\.0).filter { !named.contains($0) }.min()
    }
}

/// Kiri's journal on her Mac and phone, shared with Sam from the Mac, which follows Sam's own
/// journal on his phone and tablet.
private struct Home {
    let mac = makeIdentity(), phone = makeIdentity()
    let samPhone = makeIdentity(), samTablet = makeIdentity()
    let kiri = UUID(), sam = UUID(), samOwner = UUID()
    var record: SyncMembershipRecord
    var sams: SyncMembershipRecord
    var links: SyncLinksRecord

    init(scope: SyncShareScope = .everything, tabletPresent: Bool = true) throws {
        record = try .found(journal: UUID(), person: kiri, identity: mac, name: "Mac", platform: "macOS", now: 1)
        try record.admit(phone, by: mac, now: 2)
        sams = try .found(journal: UUID(), person: samOwner, identity: samPhone, name: "Phone", platform: "iOS", now: 1)
        try sams.admit(samTablet, name: "Tablet", by: samPhone, now: 2)
        if tabletPresent {
            try sams.present(by: samTablet, now: 3)
        }
        links = SyncLinksRecord(journal: record.journal)
        try links.share(with: sam, scope: scope, follows: sams.anchor, by: mac, own: record.resolve(), now: 3)
        try follow()
    }

    var own: SyncMembershipRecord.Resolved {
        get throws {
            try record.resolve()
        }
    }

    var resolved: SyncLinksRecord.Resolved {
        get throws {
            try links.resolve(own)
        }
    }

    /// `device` follows Sam's record as it stands. Answers whether it signed anything.
    @discardableResult
    mutating func follow(by device: SyncIdentity? = nil, now: Int64 = 10) throws -> Bool {
        try SyncLinkedFollow.follow(sam, links: &links, own: own, followed: sams, by: device ?? mac, now: now)
    }

    /// Sam's active devices in Kiri's links record.
    func active(_ person: UUID? = nil) throws -> Set<SyncDeviceID> {
        try Set(resolved.people[person ?? sam]?.activeDevices.map(\.device) ?? [])
    }

    /// What a forged statement must leave as it was.
    struct Outcome: Equatable {
        let membership: SyncMembership
        let people: [UUID: SyncLinksRecord.Person]
    }

    func outcome() throws -> Outcome {
        let resolved = try resolved
        return try Outcome(membership: resolved.membership(over: own), people: resolved.people)
    }
}

@Suite("Sync linked people: the links record")
struct SyncLinksRecordTests {
    @Test
    func `The status counts who reads the owner's journal and whose journals are read`() {
        let reader = UUID()
        let stopped = UUID()
        let sharer = UUID()
        func link(_ journal: UUID) -> SyncLinkedJournal {
            SyncLinkedJournal(journal: journal, sharer: sharer, me: UUID(), sharerName: "Sam", sharerKey: Data(repeating: 1, count: 32))
        }
        let status = SyncLinkedStatus(
            shares: [
                reader: SyncLinksRecord.Share(scope: .sessions, since: 1),
                stopped: SyncLinksRecord.Share(scope: nil, since: 2),
            ],
            // Two journals of one sharer count as one person.
            linked: [link(UUID()), link(UUID())],
        )
        #expect(status.sharedWith == [reader])
        #expect(status.sharers == [sharer])
        #expect(SyncLinkedStatus().sharedWith.isEmpty)
    }

    @Test
    func `A share that waits on the merge question is told apart from sync being off`() {
        #expect(SyncPeopleModel.Failure(SyncCoordinator.LinkingError.awaitsMerge) == .awaitsMerge)
        #expect(SyncPeopleModel.Failure(SyncCoordinator.LinkingError.notRunning) == .syncOff)
        #expect(SyncPeopleModel.Failure.awaitsMerge.isLocal)
    }

    @Test
    func `Sharing makes the person a reader and writer, and their devices recipients`() throws {
        let home = try Home(scope: .sessions)
        let membership = try home.resolved.membership(over: home.own)
        #expect(membership.readers == [home.sam: .sessions])
        #expect(membership.writers == [home.sam])
        #expect(membership.scope(of: home.samPhone.device) == .sessions)
        #expect(membership.scope(of: home.samTablet.device) == .sessions)
        #expect(membership.scope(of: home.phone.device) == .everything)
        #expect(membership.recipients(besides: home.mac.device) == [home.phone.device, home.samPhone.device, home.samTablet.device].sorted())
        #expect(try home.own.members.count == 2)
        #expect(try home.resolved.people[home.sam]?.steward == home.mac.device)
    }

    /// The membership record holds the owner's own devices alone: a share, a stop and an
    /// admission under another person, each signed by an owner device, are never stored.
    @Test(arguments: [SyncMembershipStatement.Kind.share, .stop, .admit])
    func `The membership record never stores sharing or another person's device`(_ kind: SyncMembershipStatement.Kind) throws {
        var home = try Home()
        let before = home.record
        #expect(try !home.record.forge(kind, person: home.sam, device: kind == .admit ? home.samPhone : home.mac, by: home.mac))
        #expect(home.record == before)
    }

    /// Statements no owner device signed under the links context, each as a device that ignores
    /// the app's checks would sign it, change nothing: Sam's devices, an owner device signing
    /// under the membership context, and a stranger.
    @Test(arguments: [
        "share by Sam's phone",
        "stop by Sam's phone",
        "admit by Sam's phone",
        "remove by Sam's phone",
        "share under the membership context",
        "admit by a stranger",
        "admit by the owner's other device",
    ])
    func `Only the steward's and owner devices' links statements count`(_ forgery: String) throws {
        var home = try Home()
        let before = try home.outcome()
        let own = try home.own
        let share = try #require(home.resolved.people[home.sam]?.share)
        let puppet = makeIdentity()
        func admit(by signer: SyncIdentity) -> SyncMembershipStatement {
            SyncMembershipStatement(
                kind: .admit, journal: home.links.journal, device: puppet.device, signer: signer.device, person: home.sam,
                signingKey: puppet.signingKey.publicKey.rawRepresentation, agreementKey: puppet.agreementKey.publicKey.rawRepresentation,
                name: "", platform: "iOS", under: share, prior: home.links.head(of: home.mac.device, about: home.sam), at: 20, seen: [],
            )
        }
        let stop = SyncMembershipStatement(
            kind: .stop, journal: home.links.journal, device: home.samPhone.device, signer: home.samPhone.device, person: home.sam,
            epoch: 9, at: 20, seen: [],
        )
        let share9 = SyncMembershipStatement(
            kind: .share, journal: home.links.journal, device: home.mac.device, signer: home.mac.device, person: home.sam,
            scope: "sessions", epoch: 9, at: 20, seen: [],
        )
        switch forgery {
        case "share by Sam's phone":
            try home.links.forge(SyncMembershipStatement(
                kind: .share, journal: home.links.journal, device: home.samPhone.device, signer: home.samPhone.device,
                person: UUID(), scope: "everything", epoch: 1, at: 20, seen: [],
            ), by: home.samPhone, own: own)
        case "stop by Sam's phone": try home.links.forge(stop, by: home.samPhone, own: own)
        case "admit by Sam's phone": try home.links.forge(admit(by: home.samPhone), by: home.samPhone, own: own)
        case "remove by Sam's phone":
            try home.links.forge(SyncMembershipStatement(
                kind: .remove, journal: home.links.journal, device: home.samTablet.device, signer: home.samPhone.device,
                person: home.sam, under: share, prior: share, at: 20, seen: [],
            ), by: home.samPhone, own: own)
        case "share under the membership context":
            try home.links.forge(share9, by: home.mac, own: own, context: SignedSyncMembershipStatement.signingContext)
        case "admit by a stranger":
            let stranger = makeIdentity()
            try home.links.forge(admit(by: stranger), by: stranger, own: own)
        default:
            try home.links.forge(admit(by: home.phone), by: home.phone, own: own)
        }
        #expect(try home.outcome() == before)
        #expect(throws: SyncLinksRecord.SignError.notShared) {
            try home.links.admit(
                SyncMembershipRecord.Member(
                    device: puppet.device, person: home.sam, signingKey: puppet.signingKey.publicKey.rawRepresentation,
                    agreementKey: puppet.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
                    addedBy: home.phone.device, addedAt: 20, removed: false,
                ),
                person: home.sam, by: home.phone, own: own, now: 20,
            )
        }
    }

    /// The Mac's own record follows Sam's: a device Sam removes goes, one Sam adds comes, and the
    /// same records followed again sign nothing.
    @Test
    func `The steward follows what the person's own record does, and signs nothing twice`() throws {
        var home = try Home()
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
        #expect(try !home.follow())
        let laptop = makeIdentity()
        try home.sams.admit(laptop, by: home.samPhone, now: 5)
        try home.sams.present(by: laptop, now: 6)
        try home.sams.remove(home.samTablet.device, by: home.samPhone, now: 7)
        #expect(try home.follow())
        #expect(try home.active() == [home.samPhone.device, laptop.device])
        #expect(try !home.follow())
        #expect(try !home.follow(by: home.phone))
    }

    /// A device whose own key signed nothing in Sam's record is not taken, whoever
    /// admitted it there, until it signs its `present`.
    @Test
    func `A device comes in only once it has shown its key`() throws {
        var home = try Home(tabletPresent: false)
        #expect(try home.active() == [home.samPhone.device])
        try home.sams.present(by: home.samTablet, now: 8)
        try home.follow()
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
    }

    /// A device whose id is not the one its key derives is never admitted, and a forged admission
    /// of one is not even kept.
    @Test
    func `An id that is not its key's never becomes a linked device`() throws {
        var home = try Home()
        let foreign = SyncIdentity(
            device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
        )
        try home.sams.admit(foreign, by: home.samPhone, now: 5)
        try home.sams.present(by: foreign, now: 6)
        try home.follow()
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
        let share = try #require(home.resolved.people[home.sam]?.share)
        let before = home.links
        try home.links.forge(SyncMembershipStatement(
            kind: .admit, journal: home.links.journal, device: foreign.device, signer: home.mac.device, person: home.sam,
            signingKey: foreign.signingKey.publicKey.rawRepresentation, agreementKey: foreign.agreementKey.publicKey.rawRepresentation,
            name: "", platform: "iOS", under: share, prior: home.links.head(of: home.mac.device, about: home.sam), at: 20, seen: [],
        ), by: home.mac, own: home.own)
        #expect(home.links == before)
    }

    /// An id the owner's membership record holds is never a linked device: the steward does
    /// not sign it, a forged admission of it counts for nothing, and an owner admission after a
    /// linked one of the same id takes it.
    @Test
    func `An owner device's id never goes to a linked person`() throws {
        var home = try Home()
        try home.sams.admit(home.phone, by: home.samPhone, now: 5)
        try home.sams.present(by: home.phone, now: 6)
        try home.follow()
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
        #expect(throws: SyncLinksRecord.SignError.deviceTaken) {
            try home.links.admit(#require(home.own.members[home.phone.device]), person: home.sam, by: home.mac, own: home.own, now: 20)
        }
        // The tablet joins Kiri's journal too: from then on it is hers alone.
        try home.record.admit(home.samTablet, by: home.mac, now: 30)
        #expect(try home.active() == [home.samPhone.device])
        #expect(try home.own.isActive(home.samTablet.device))
        #expect(try home.resolved.membership(over: home.own).devices[home.samTablet.device]?.person == home.kiri)
    }

    /// An id two people's devices are both admitted under is active under neither.
    @Test
    func `An id active under two people is active under neither`() throws {
        var home = try Home()
        let alex = UUID()
        try home.links.share(with: alex, scope: .everything, by: home.mac, own: home.own, now: 20)
        let alexShare = try #require(home.resolved.people[alex]?.share)
        try home.links.forge(SyncMembershipStatement(
            kind: .admit, journal: home.links.journal, device: home.samTablet.device, signer: home.mac.device, person: alex,
            signingKey: home.samTablet.signingKey.publicKey.rawRepresentation,
            agreementKey: home.samTablet.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
            under: alexShare, prior: alexShare, at: 21, seen: [],
        ), by: home.mac, own: home.own)
        #expect(try home.active() == [home.samPhone.device])
        #expect(try home.active(alex).isEmpty)
    }

    /// Another owner device's share makes it the steward, following nothing until Sam's accept
    /// of its invite: the Mac signs nothing more for Sam, and the phone admits Sam's devices again
    /// once it takes the accept. The steward's own share keeps the record it follows.
    @Test
    func `A share from another owner device moves the steward`() throws {
        var home = try Home()
        let share = try home.links.share(with: home.sam, scope: .everything, by: home.phone, own: home.own, now: 20)
        #expect(try home.resolved.people[home.sam]?.steward == home.phone.device)
        #expect(try home.resolved.people[home.sam]?.follows == nil)
        #expect(try home.active().isEmpty)
        #expect(try !home.follow(by: home.mac))
        #expect(try !home.follow(by: home.phone))
        try SyncLinkedFollow.accept(
            home.sams, from: home.sam, answering: share, links: &home.links, own: home.own, followed: nil, by: home.phone, now: 21,
        )
        #expect(try home.resolved.people[home.sam]?.follows == home.sams.anchor)
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
        try home.links.share(with: home.sam, scope: .sessions, by: home.phone, own: home.own, now: 22)
        try home.follow(by: home.phone, now: 23)
        #expect(try home.resolved.people[home.sam]?.follows == home.sams.anchor)
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
    }

    /// Stop Sharing retires Sam's devices, which stay listed to be sent the stop; Sam stays a
    /// writer, so what he logged before still merges. The stop signs past the cap on people.
    @Test
    func `Stopping retires the person's devices, and the stop always signs`() throws {
        var home = try Home()
        for index in 1 ..< SyncLinksRecord.maxSharedPeople {
            try home.links.share(with: UUID(), scope: .sessions, by: home.mac, own: home.own, now: Int64(20 + index))
        }
        #expect(throws: SyncLinksRecord.SignError.full) {
            try home.links.share(with: UUID(), scope: .sessions, by: home.mac, own: home.own, now: 40)
        }
        try home.links.stop(sharingWith: home.sam, by: home.phone, own: home.own, now: 41)
        let membership = try home.resolved.membership(over: home.own)
        #expect(membership.readers[home.sam] == nil)
        #expect(membership.writers.contains(home.sam))
        #expect(membership.devices[home.samPhone.device]?.retired == true)
        #expect(membership.recipients(besides: home.mac.device) == [home.phone.device])
        #expect(try home.resolved.people[home.sam]?.devices.count == 2)
        #expect(try !home.follow())
    }

    /// A share Sam's devices held before the stop, sent again by anyone, shares nothing again:
    /// the stop's epoch is higher, on the owner's devices and on Sam's.
    @Test
    func `An older share replayed after a stop shares nothing again`() throws {
        var home = try Home()
        let before = home.links
        try home.links.stop(sharingWith: home.sam, by: home.mac, own: home.own, now: 20)
        var onSam = home.links.projection(for: home.sam)
        try onSam.merge(before.projection(for: home.sam), own: home.own, person: home.sam)
        #expect(try onSam.resolve(home.own).people[home.sam]?.scope == nil)
        let replayed = try home.links.merge(before, own: home.own)
        #expect(!replayed)
        #expect(try home.resolved.people[home.sam]?.scope == nil)
    }

    /// A reader keeps only what is about its own person, and only what an owner device signed.
    @Test
    func `A reader keeps only its own person's part`() throws {
        var home = try Home()
        let alex = UUID()
        try home.links.share(with: alex, scope: .sessions, by: home.mac, own: home.own, now: 20)
        var onSam = SyncLinksRecord(journal: home.links.journal)
        let merged = try onSam.merge(home.links, own: home.own, person: home.sam)
        #expect(merged)
        #expect(onSam == home.links.projection(for: home.sam))
        #expect(try onSam.resolve(home.own).people.keys.sorted() == [home.sam])
        #expect(try onSam.resolve(home.own).people[home.sam]?.activeDevices.count == 2)
    }

    /// Sixteen of Sam's devices at most are active, and the steward signs thirty-two admissions
    /// under one share; a new share starts the count again.
    @Test
    func `The caps hold sixteen active devices and thirty-two admissions per share`() throws {
        var home = try Home()
        var devices: [SyncIdentity] = []
        for index in 0 ..< 20 {
            let device = makeIdentity()
            try home.sams.admit(device, by: home.samPhone, now: Int64(10 + index))
            try home.sams.present(by: device, now: Int64(40 + index))
            devices.append(device)
        }
        try home.follow()
        #expect(try home.active().count == SyncLinksRecord.maxDevices)
        for device in devices.suffix(6) {
            try home.sams.remove(device.device, by: home.samPhone, now: 60)
        }
        var extras = Array(devices.prefix(14))
        // Sam churns: each removal frees a place, which the next device takes, until the
        // admissions under this share run out.
        var churned: Int64 = 0
        while try #require(home.resolved.people[home.sam]?.admissions) < SyncLinksRecord.maxAdmissions {
            try home.sams.remove(extras.removeFirst().device, by: home.samPhone, now: 100 + churned)
            let fresh = makeIdentity()
            try home.sams.admit(fresh, by: home.samPhone, now: 100 + churned)
            try home.sams.present(by: fresh, now: 100 + churned)
            extras.append(fresh)
            try home.follow(now: 100 + churned)
            churned += 1
            #expect(try home.active().count == SyncLinksRecord.maxDevices)
        }
        #expect(churned == 16)
        try home.sams.remove(extras.removeFirst().device, by: home.samPhone, now: 199)
        let late = makeIdentity()
        try home.sams.admit(late, by: home.samPhone, now: 200)
        try home.sams.present(by: late, now: 201)
        try home.follow(now: 202)
        #expect(try !home.active().contains(late.device))
        #expect(try home.active().count == SyncLinksRecord.maxDevices - 1)
        try home.links.share(with: home.sam, scope: .everything, by: home.mac, own: home.own, now: 203)
        try home.follow(now: 204)
        #expect(try home.active().contains(late.device))
        #expect(try home.active().count <= SyncLinksRecord.maxDevices)
    }

    /// A removed steward's shares and stops count as far as each standing removal of it names
    /// them, and its admissions never: Sam keeps being shared with and has no devices until the
    /// phone, invited again under the share in force, takes his accept. What the Mac signs after
    /// counts for nothing, and a removal that named nothing voids its share.
    @Test(arguments: [true, false])
    func `A removed steward's statements count only as its removal names them`(named: Bool) throws {
        var home = try Home()
        let heads = named ? home.links.heads(of: home.mac.device) : []
        try home.record.remove(home.mac.device, by: home.phone, now: 20, links: heads)
        #expect(try home.active().isEmpty)
        let person = try home.resolved.people[home.sam]
        #expect(person?.scope == (named ? .everything : nil))
        let own = try home.own
        #expect(person.map { SyncLinkedFollow.needsInvite($0, own: own) } == (named ? true : nil))
        // The thief on the Mac stops sharing and admits a puppet: neither counts.
        let before = try home.outcome()
        let share = try #require(home.links.head(of: home.mac.device, about: home.sam))
        try home.links.forge(SyncMembershipStatement(
            kind: .stop, journal: home.links.journal, device: home.mac.device, signer: home.mac.device, person: home.sam,
            epoch: 9, prior: share, at: 21, seen: [],
        ), by: home.mac, own: home.own)
        #expect(try home.outcome() == before)
        if let inForce = person?.share {
            try SyncLinkedFollow.accept(
                home.sams, from: home.sam, answering: inForce, links: &home.links, own: home.own, followed: nil, by: home.phone, now: 22,
            )
        } else {
            try home.links.share(with: home.sam, scope: .everything, follows: home.sams.anchor, by: home.phone, own: home.own, now: 22)
            try home.follow(by: home.phone)
        }
        #expect(try home.resolved.people[home.sam]?.steward == home.phone.device)
        #expect(try home.active() == [home.samPhone.device, home.samTablet.device])
    }

    /// The accept counts only from a device active in the record it brings, signed with the key
    /// that record holds for it, for the invite, journal and share it names.
    @Test
    func `An accept is bound to the device that sent it`() throws {
        let home = try Home()
        let accept = try SyncPersonLink.Accept(
            invite: UUID(), journal: home.record.journal, share: "s", record: home.sams, identity: home.samPhone,
        )
        #expect(accept.isSigned)
        let stranger = try SyncPersonLink.Accept(
            invite: UUID(), journal: home.record.journal, share: "s", record: home.sams, identity: makeIdentity(),
        )
        #expect(!stranger.isSigned)
        let other = try SyncMembershipRecord.found(journal: UUID(), person: UUID(), identity: makeIdentity(), name: "", platform: "iOS", now: 1)
        let moved = SyncPersonLink.Accept(
            invite: accept.invite, journal: accept.journal, share: accept.share, record: other, device: accept.device,
            signature: accept.signature,
        )
        #expect(!moved.isSigned)
        let reshared = SyncPersonLink.Accept(
            invite: accept.invite, journal: accept.journal, share: "t", record: home.sams, device: accept.device,
            signature: accept.signature,
        )
        #expect(!reshared.isSigned)
    }

    /// Each owner device's earlier shares go; its latest and the share in force stay. Measures
    /// the largest a person's part grows to: thirty-two admissions with the longest names and as
    /// many removals under one share, with the latest share or stop of each owner device.
    @Test
    func `A person's part stays within the stated bound`() throws {
        var home = try Home()
        for epoch in 0 ..< 5 {
            let device = epoch.isMultiple(of: 2) ? home.phone : home.mac
            try home.links.share(
                with: home.sam, scope: .everything, follows: home.sams.anchor, by: device, own: home.own, now: Int64(20 + epoch),
            )
        }
        try home.follow(by: home.phone)
        let longName = String(repeating: "\u{1}\"\\é", count: 40)
        var index = 0
        while try #require(home.resolved.people[home.sam]?.admissions) < SyncLinksRecord.maxAdmissions {
            let device = makeIdentity()
            try home.sams.admit(device, name: longName, by: home.samPhone, now: Int64(100 + index))
            try home.sams.present(by: device, now: Int64(100 + index))
            try home.follow(by: home.phone, now: Int64(100 + index))
            try home.sams.remove(device.device, by: home.samPhone, now: Int64(100 + index))
            try home.follow(by: home.phone, now: Int64(100 + index))
            index += 1
        }
        let bytes = home.links.projection(for: home.sam).bytes
        let bound = SyncLinksTestBound.perPerson(owners: 2)
        #expect(bytes <= bound, "\(bytes) of \(bound)")
        #expect(try home.resolved.people[home.sam]?.epoch == 6)
        #expect(home.links.statements.count == 2 + 2 * SyncLinksRecord.maxAdmissions - 2)
    }
}

/// The byte bounds the tests hold the links record to, from the largest statement of each kind:
/// an admission or removal whose `under` and `prior` are statement ids, and a share whose
/// `follows` and `prior` take the longest an id may.
nonisolated enum SyncLinksTestBound {
    private static func signedSize(signer: SyncIdentity, _ statement: SyncMembershipStatement) -> Int {
        // swiftlint:disable:next force_try
        try! SignedSyncMembershipStatement.sign(statement, with: signer.signingKey, context: SignedSyncMembershipStatement.linksContext).size
    }

    private static let sizes: (admission: Int, removal: Int, share: Int) = {
        let signer = SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
        let device = SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
        let id = String(repeating: "x", count: 43)
        let longest = String(repeating: "x", count: SyncMembershipRecord.maxSeenIDBytes)
        let admission = signedSize(signer: signer, SyncMembershipStatement(
            kind: .admit, journal: UUID(), device: device.device, signer: signer.device, person: UUID(),
            signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation,
            name: String(repeating: "w", count: SyncMembershipRecord.maxNameBytes),
            platform: String(repeating: "w", count: SyncMembershipRecord.maxPlatformBytes), under: id, prior: id,
            at: .max, seen: [],
        ))
        let removal = signedSize(signer: signer, SyncMembershipStatement(
            kind: .remove, journal: UUID(), device: device.device, signer: signer.device, person: UUID(), under: id, prior: id,
            at: .max, seen: [],
        ))
        let share = signedSize(signer: signer, SyncMembershipStatement(
            kind: .share, journal: UUID(), device: signer.device, signer: signer.device, person: UUID(), scope: "everything",
            follows: longest, epoch: SyncLinksRecord.maxEpoch, prior: longest, at: .max, seen: [],
        ))
        return (admission, removal, share)
    }()

    /// A person's part: ``SyncLinksRecord/maxAdmissions`` admissions and as many removals under
    /// the share in force, and a share or stop of the latest epoch from each owner device beside it.
    static func perPerson(owners: Int) -> Int {
        SyncLinksRecord.maxAdmissions * (sizes.admission + sizes.removal) + (owners + 1) * sizes.share
    }

    /// The whole record at the caps: ``SyncLinksRecord/maxLatest`` shares or stops for each of
    /// ``SyncLinksRecord/maxKeptPeople`` people, and for ``SyncLinksRecord/maxPeopleWithDevices``
    /// of them a share in force and ``SyncLinksRecord/maxChain`` statements read under it.
    static var record: Int {
        SyncLinksRecord.maxKeptPeople * SyncLinksRecord.maxLatest * sizes.share
            + SyncLinksRecord.maxPeopleWithDevices * (sizes.share + SyncLinksRecord.maxChain * max(sizes.admission, sizes.removal))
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
        let home = try Home()
        let invite = try SyncPersonLink.Invite(
            id: UUID(), journal: home.record.journal, record: home.record, links: home.links.projection(for: home.sam),
            share: #require(home.resolved.people[home.sam]?.share), scope: .everything,
        )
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

/// A journal shared with the owner is mirrored into the sharer's profile store, which is the
/// active journal only while the owner switches to it (`LinkedProfileTests`). Every path that reads the owner's doses (curves,
/// interactions, insights, widgets and the Live Activity through the dose log of the active
/// store; check-ins, reminders and inventory through a logged batch's bookkeeping) is checked
/// here against a dose in the mirror.
@Suite("Sync linked people: the mirror", .serialized, .ownLinkedSharers)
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
    func `A paired person's store stays out of the profiles, and the owner's dose log never holds its doses`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()
        let own = directory.activeContainer.mainContext
        own.insert(DoseEntry(substance: "Kiri's", amount: 1))
        try own.save()

        // Unshared, the person's store activates for nobody.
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

@Suite("Adding a person and the journal switch")
struct AddedPersonSwitchTests {
    @Test
    func `Off and never turned off by hand: adding someone turns it on`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: false, turnedOffByHand: false) == .turnOn)
    }

    @Test
    func `Turned off by hand while the journal had other devices: the owner is asked`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: false, turnedOffByHand: true) == .ask)
    }

    @Test
    func `On already: nothing changes, whatever was recorded when it was last off`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: true, turnedOffByHand: true) == .leave)
    }

    @Test
    func `The decoy and other profiles never turn it on`() {
        #expect(AddedPersonSwitch.step(offersSync: false, isOn: false, turnedOffByHand: false) == .leave)
        #expect(AddedPersonSwitch.step(offersSync: false, isOn: false, turnedOffByHand: true) == .leave)
    }
}
