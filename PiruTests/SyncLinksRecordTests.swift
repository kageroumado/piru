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
