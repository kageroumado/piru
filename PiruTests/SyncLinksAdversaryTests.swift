import CryptoKit
import Foundation
import Testing
@testable import Piru

/// SplitMix64: every key, id and choice below comes from it, so a seed replays the same history
/// byte for byte.
private nonisolated struct Mix: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x2545_F491_4F6C_DD1D &+ 1
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func bytes(_ count: Int) -> Data {
        Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &self) })
    }

    mutating func uuid() -> UUID {
        var raw = Array(bytes(16))
        raw[6] = (raw[6] & 0x0F) | 0x40
        raw[8] = (raw[8] & 0x3F) | 0x80
        return UUID(uuid: (
            raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
            raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15],
        ))
    }

    /// A device whose id derives from its signing key, as every real device's does.
    mutating func identity() -> SyncIdentity {
        // swiftlint:disable:next force_try
        try! SyncIdentity(signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
    }

    /// A device that claims `device` as its id under keys of its own.
    mutating func squatting(_ device: SyncDeviceID) -> SyncIdentity {
        // swiftlint:disable:next force_try
        try! SyncIdentity(device: device, signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
    }

    mutating func admissionKey() -> SyncAdmissionKey {
        // swiftlint:disable:next force_try
        try! SyncAdmissionKey(signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
    }
}

private nonisolated extension SyncMembershipRecord {
    /// Admits `device` as one of the owner's devices on `signer`'s signature, then signs its
    /// `present`: a device that joined and showed its key.
    mutating func join(_ device: SyncIdentity, name: String = "", by signer: SyncIdentity, now: Int64) throws {
        try admit(
            device.device, person: resolve().owner, signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: name, platform: "iOS", by: signer, now: now,
        )
        try present(by: device, now: now)
    }

    /// Admits `device` without its `present`: what a person can put in their own record about a
    /// device whose key they do not hold.
    mutating func claim(_ device: SyncIdentity, by signer: SyncIdentity, now: Int64) throws {
        try admit(
            device.device, person: resolve().owner, signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: signer, now: now,
        )
    }
}

private nonisolated extension SyncLinksRecord {
    /// `statement` signed by `signer` under the links context, as a device that ignores the app's
    /// checks signs it.
    static func forged(_ statement: SyncMembershipStatement, by signer: SyncIdentity) throws -> Self {
        let signed = try SignedSyncMembershipStatement.sign(statement, with: signer.signingKey, context: SignedSyncMembershipStatement.linksContext)
        return Self(journal: statement.journal, statements: [signed.id: signed])
    }

    func active(_ person: UUID, own: SyncMembershipRecord.Resolved) -> Set<SyncDeviceID> {
        Set(resolve(own).people[person]?.activeDevices.map(\.device) ?? [])
    }
}

/// Kiri's journal on her owner devices, shared with Sam, whose own journal is on his phone and
/// tablet, and with Alex, on his phone.
private nonisolated struct World {
    var mix: Mix
    let kiri: UUID, sam: UUID, alex: UUID
    let owners: [SyncIdentity]
    var record: SyncMembershipRecord
    let samPhone: SyncIdentity, samTablet: SyncIdentity, alexPhone: SyncIdentity
    var sams: SyncMembershipRecord
    var alexs: SyncMembershipRecord

    init(seed: UInt64, owners count: Int = 2) throws {
        var mix = Mix(seed: seed)
        kiri = mix.uuid()
        sam = mix.uuid()
        alex = mix.uuid()
        var owners: [SyncIdentity] = []
        for _ in 0 ..< count {
            owners.append(mix.identity())
        }
        self.owners = owners
        record = try .found(journal: mix.uuid(), person: kiri, identity: owners[0], name: "Mac", platform: "macOS", now: 1)
        for owner in owners.dropFirst() {
            try record.admit(
                owner.device, person: kiri, signingKey: owner.signingKey.publicKey.rawRepresentation,
                agreementKey: owner.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: owners[0], now: 2,
            )
        }
        samPhone = mix.identity()
        samTablet = mix.identity()
        alexPhone = mix.identity()
        sams = try .found(journal: mix.uuid(), person: mix.uuid(), identity: samPhone, name: "Phone", platform: "iOS", now: 1)
        try sams.join(samTablet, name: "Tablet", by: samPhone, now: 2)
        alexs = try .found(journal: mix.uuid(), person: mix.uuid(), identity: alexPhone, name: "Phone", platform: "iOS", now: 1)
        self.mix = mix
    }

    var own: SyncMembershipRecord.Resolved {
        get throws {
            try record.resolve()
        }
    }

    /// A links record shared with Sam and Alex from the first owner device, which follows both.
    func shared() throws -> SyncLinksRecord {
        let own = try own
        var links = SyncLinksRecord(journal: record.journal)
        try links.share(with: sam, scope: .everything, follows: sams.anchor, by: owners[0], own: own, now: 3)
        try links.share(with: alex, scope: .sessions, follows: alexs.anchor, by: owners[0], own: own, now: 3)
        SyncLinkedFollow.follow(sam, links: &links, own: own, followed: sams, by: owners[0], now: 4)
        SyncLinkedFollow.follow(alex, links: &links, own: own, followed: alexs, by: owners[0], now: 4)
        return links
    }
}

/// Every replica among `indices` takes every other's statements, twice round.
private nonisolated func gossip(_ replicas: inout [SyncLinksRecord], among indices: [Int], own: SyncMembershipRecord.Resolved) {
    gossip(&replicas, among: indices, owns: replicas.map { _ in own })
}

/// Every replica among `indices` takes every other's statements, twice round, each under its own
/// view of the membership record, `owns[index]`.
private nonisolated func gossip(_ replicas: inout [SyncLinksRecord], among indices: [Int], owns: [SyncMembershipRecord.Resolved]) {
    for _ in 0 ..< 2 {
        for from in indices {
            for to in indices where to != from {
                replicas[to].merge(replicas[from], own: owns[to])
            }
        }
    }
}

@Suite("Sync linked people against a thief and a malicious reader")
nonisolated struct SyncLinksAdversaryTests {
    // MARK: Round 8's findings

    /// R8-1. The record a steward follows is pinned by the share in force: Sam's new journal,
    /// accepted, moves it with a new share, and his old record, sent again by a thief on his
    /// phone or held by a replica that saw only the older share, never pulls it back.
    @Test
    func `R8-1: the anchor followed moves only with a new share, and never back`() throws {
        let world = try World(seed: 1)
        let own = try world.own
        let mac = world.owners[0]
        var links = try world.shared()
        let before = links
        let fresh = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: world.samPhone, name: "Phone", platform: "iOS", now: 5,
        )
        let share = try #require(links.resolve(own).people[world.sam]?.share)
        try SyncLinkedFollow.accept(fresh, from: world.sam, answering: share, links: &links, own: own, followed: nil, by: mac, now: 6)
        #expect(links.resolve(own).people[world.sam]?.follows == fresh.anchor)
        #expect(links.active(world.sam, own: own) == [world.samPhone.device])
        #expect(!SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: world.sams, by: mac, now: 7))
        let replayed = links.merge(before, own: own)
        #expect(!replayed)
        var older = before
        older.merge(links, own: own)
        #expect(older == links)
        #expect(older.resolve(own).people[world.sam]?.follows == fresh.anchor)
    }

    /// R8-2. Three owner devices share with Sam at once, each following him on its own replica:
    /// once they gossip they hold the same record, one of them is Sam's steward, its admissions
    /// are the ones that count, the others sign nothing, the record stays within the bound, and a
    /// stop from any of them signs.
    @Test
    func `R8-2: concurrent shares from three owner devices converge on one steward`() throws {
        let world = try World(seed: 2, owners: 3)
        let own = try world.own
        var replicas = world.owners.map { _ in SyncLinksRecord(journal: world.record.journal) }
        for (index, owner) in world.owners.enumerated() {
            try replicas[index].share(
                with: world.sam, scope: index == 1 ? .sessions : .everything, follows: world.sams.anchor, by: owner, own: own,
                now: Int64(10 + index),
            )
            SyncLinkedFollow.follow(world.sam, links: &replicas[index], own: own, followed: world.sams, by: owner, now: 20)
        }
        gossip(&replicas, among: Array(replicas.indices), own: own)
        #expect(Set(replicas).count == 1)
        let person = try #require(replicas[0].resolve(own).people[world.sam])
        #expect(person.scope == .sessions)
        #expect(replicas[0].active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device])
        for (index, owner) in world.owners.enumerated() {
            #expect(!SyncLinkedFollow.follow(world.sam, links: &replicas[index], own: own, followed: world.sams, by: owner, now: 30))
        }
        #expect(replicas[0].projection(for: world.sam).bytes <= SyncLinksTestBound.perPerson(owners: 3))
        let stopper = try #require(world.owners.firstIndex { $0.device != person.steward })
        try replicas[stopper].stop(sharingWith: world.sam, by: world.owners[stopper], own: own, now: 40)
        gossip(&replicas, among: Array(replicas.indices), own: own)
        #expect(replicas.allSatisfy { $0.resolve(own).people[world.sam]?.scope == nil })
    }

    /// R8-3. Alex, a malicious reader, writes into his own record Sam's tablet with its real keys
    /// and a device of his own keys under Sam's phone's id, and shows that one's key: neither
    /// comes in under him, Sam keeps both his devices, and an accept Alex signs for Sam's record
    /// is refused.
    @Test
    func `R8-3: a reader copying another reader's ids never takes their devices`() throws {
        var world = try World(seed: 3)
        let own = try world.own
        var links = try world.shared()
        let squat = world.mix.squatting(world.samPhone.device)
        try world.alexs.claim(world.samTablet, by: world.alexPhone, now: 10)
        try world.alexs.join(squat, by: world.alexPhone, now: 11)
        SyncLinkedFollow.follow(world.alex, links: &links, own: own, followed: world.alexs, by: world.owners[0], now: 12)
        #expect(links.active(world.alex, own: own) == [world.alexPhone.device])
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device])
        let share = try #require(links.resolve(own).people[world.sam]?.share)
        let accept = try SyncPersonLink.Accept(
            invite: UUID(), journal: world.record.journal, share: share, record: world.sams, identity: world.alexPhone,
        )
        #expect(!accept.isSigned)
        let squatted = try SyncPersonLink.Accept(
            invite: UUID(), journal: world.record.journal, share: share, record: world.sams, identity: squat,
        )
        #expect(!squatted.isSigned)
    }

    /// R8-4. What a reader holds and sends: his own record holds his own devices' statements
    /// alone, and his part of the links record holds statements about the people the journal is
    /// shared with now and nobody else: once sharing with Alex stops, Sam's part holds only Alex's
    /// stop, Alex's holds Alex alone, and the part of Lee, shared with after the stop, never
    /// names Alex.
    @Test
    func `R8-4: a reader's record holds nothing about anyone else, and his part only the people shared with`() throws {
        var world = try World(seed: 4)
        let own = try world.own
        var links = try world.shared()
        func people(in part: SyncLinksRecord) -> Set<UUID> {
            Set(part.statements.values.compactMap { $0.statement?.person })
        }
        let part = links.part(for: world.sam, in: links.resolve(own))
        #expect(people(in: part) == [world.sam, world.alex])
        #expect(Set(part.resolve(own).people.keys) == [world.sam, world.alex])
        #expect(part.tombstones.isEmpty)
        try links.stop(sharingWith: world.alex, by: world.owners[1], own: own, now: 10)
        let resolved = links.resolve(own)
        let samPart = links.part(for: world.sam, in: resolved)
        #expect(people(in: samPart) == [world.sam, world.alex])
        let aboutAlex = samPart.statements.values.compactMap(\.statement).filter { $0.person == world.alex }
        #expect(!aboutAlex.isEmpty && aboutAlex.allSatisfy { $0.kind == .stop })
        let lee = world.mix.uuid()
        try links.share(with: lee, scope: .sessions, by: world.owners[0], own: own, now: 20)
        #expect(people(in: links.part(for: lee, in: links.resolve(own))) == [world.sam, lee])
        #expect(people(in: links.part(for: world.alex, in: resolved)) == [world.alex])
        let samOwner = try world.sams.resolve().owner
        let kinds: Set<SyncMembershipStatement.Kind> = [.found, .admit, .remove, .rekey, .present]
        for statement in world.sams.statements.values.compactMap(\.statement) {
            #expect(kinds.contains(statement.kind))
            #expect(statement.person == nil || statement.person == samOwner)
        }
    }

    /// R8-5. Devices that joined Sam's record by its admission key, on two forks at once, are
    /// followed once each has shown its key, and a removal of one is followed too.
    @Test
    func `R8-5: devices that joined by an admission key, concurrently, are followed`() throws {
        var world = try World(seed: 5)
        let own = try world.own
        let key = world.mix.admissionKey()
        let first = world.mix.identity(), second = world.mix.identity()
        var sams = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: world.samPhone, name: "Phone", platform: "iOS", admission: key.publicKeys, now: 1,
        )
        var fork = sams
        try sams.admit(first, name: "", platform: "iOS", with: key, now: 2)
        try fork.admit(second, name: "", platform: "iOS", with: key, now: 2)
        try sams.present(by: first, now: 3)
        try fork.present(by: second, now: 3)
        sams.merge(fork)
        var links = SyncLinksRecord(journal: world.record.journal)
        try links.share(with: world.sam, scope: .everything, follows: sams.anchor, by: world.owners[0], own: own, now: 4)
        SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: sams, by: world.owners[0], now: 5)
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, first.device, second.device])
        try sams.remove(first.device, by: world.samPhone, now: 6)
        SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: sams, by: world.owners[0], now: 7)
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, second.device])
    }

    // MARK: Round 9's findings

    /// R9-1. Stop Sharing holds against an accept in flight: an accept of the share stopped is
    /// refused and changes nothing, the pending invite tied to it goes, and once Sam is shared
    /// with again only an accept of the new share counts.
    @Test
    func `R9-1: an accept answers its share only while it is in force`() throws {
        let world = try World(seed: 11)
        let own = try world.own
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        let first = try #require(links.resolve(own).people[world.sam]?.share)
        let invite = SyncPendingInvite(id: UUID(), journal: world.record.journal, share: first, scope: .everything, sentAt: 0)
        let accept = try SyncPersonLink.Accept(
            invite: invite.id, journal: world.record.journal, share: first, record: world.sams, identity: world.samPhone,
        )
        #expect(SyncLinkedFollow.handling(accept, from: world.sam, pending: invite, in: links.resolve(own)) == .take)
        try links.stop(sharingWith: world.sam, by: phone, own: own, now: 10)
        let stopped = links
        #expect(!SyncLinkedFollow.isInForce(invite, for: world.sam, in: links.resolve(own)))
        #expect(SyncLinkedFollow.handling(accept, from: world.sam, pending: invite, in: links.resolve(own)) == .drop)
        #expect(throws: SyncLinksRecord.SignError.notShared) {
            try SyncLinkedFollow.accept(
                world.sams, from: world.sam, answering: first, links: &links, own: own, followed: nil, by: mac, now: 11,
            )
        }
        #expect(links == stopped)
        let store = SyncMembershipStore(directory: URL.temporaryDirectory.appending(path: "piru-invites-\(UUID().uuidString)"))
        try store.setPendingInvite(invite, for: world.sam)
        #expect(try store.dropStaleInvites(links.resolve(own)).isEmpty)
        #expect(store.pendingInvites.isEmpty)
        let second = try links.share(with: world.sam, scope: .everything, by: mac, own: own, now: 12)
        #expect(throws: SyncLinksRecord.SignError.notShared) {
            try SyncLinkedFollow.accept(
                world.sams, from: world.sam, answering: first, links: &links, own: own, followed: nil, by: mac, now: 13,
            )
        }
        try SyncLinkedFollow.accept(
            world.sams, from: world.sam, answering: second, links: &links, own: own, followed: nil, by: mac, now: 14,
        )
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device])
    }

    /// R9-1. One owner device takes Sam's accept while another stops sharing with him, both at
    /// one epoch: once they gossip the stop holds on both, since a stop comes before a share of
    /// its epoch.
    @Test
    func `R9-1: a stop beats an accept taken at the same time`() throws {
        let world = try World(seed: 12)
        let own = try world.own
        var replicas = try [world.shared(), SyncLinksRecord(journal: world.record.journal)]
        replicas[1].merge(replicas[0], own: own)
        let share = try #require(replicas[1].resolve(own).people[world.sam]?.share)
        try replicas[0].stop(sharingWith: world.sam, by: world.owners[0], own: own, now: 10)
        try SyncLinkedFollow.accept(
            world.sams, from: world.sam, answering: share, links: &replicas[1], own: own, followed: nil, by: world.owners[1], now: 10,
        )
        #expect(replicas[1].resolve(own).people[world.sam]?.steward == world.owners[1].device)
        #expect(replicas[0].resolve(own).people[world.sam]?.epoch == replicas[1].resolve(own).people[world.sam]?.epoch)
        gossip(&replicas, among: [0, 1], own: own)
        #expect(replicas[0] == replicas[1])
        #expect(replicas[0].resolve(own).people[world.sam]?.scope == nil)
        #expect(replicas[0].resolve(own).membership(over: own).readers[world.sam] == nil)
    }

    /// R9-2. A thief on the Mac, Sam's steward, pins a journal of its own with a puppet in it
    /// and admits the puppet; the phone removes the Mac, naming its shares. Sam stays shared with,
    /// the puppet is out, nobody follows the thief's pin, and once the phone takes Sam's accept
    /// of a new invite under the share in force his real devices are back.
    @Test
    func `R9-2: a removed steward's pin is never followed, and an accept of a new invite moves it`() throws {
        var world = try World(seed: 13)
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        let puppet = world.mix.identity()
        let fake = try SyncMembershipRecord.found(
            journal: world.mix.uuid(), person: world.mix.uuid(), identity: puppet, name: "", platform: "iOS", now: 5,
        )
        try links.share(with: world.sam, scope: .everything, follows: fake.anchor, by: mac, own: world.own, now: 6)
        try SyncLinkedFollow.follow(world.sam, links: &links, own: world.own, followed: fake, by: mac, now: 7)
        #expect(try links.active(world.sam, own: world.own) == [puppet.device])
        try world.record.remove(mac.device, by: phone, now: 8, links: links.heads(of: mac.device))
        let own = try world.own
        let person = try #require(links.resolve(own).people[world.sam])
        #expect(person.scope == .everything)
        #expect(person.steward == mac.device)
        #expect(links.active(world.sam, own: own).isEmpty)
        #expect(SyncLinkedFollow.needsInvite(person, own: own))
        #expect(try SyncLinkedFollow.needsInvite(#require(links.resolve(own).people[world.alex]), own: own))
        #expect(!SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: fake, by: phone, now: 9))
        try SyncLinkedFollow.accept(
            world.sams, from: world.sam, answering: #require(person.share), links: &links, own: own, followed: nil, by: phone, now: 10,
        )
        let after = try #require(links.resolve(own).people[world.sam])
        #expect(after.steward == phone.device)
        #expect(after.follows == world.sams.anchor)
        #expect(!SyncLinkedFollow.needsInvite(after, own: own))
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device])
        #expect(links.resolve(own).membership(over: own).devices[puppet.device]?.retired != false)
    }

    /// R9-2, honest. Sam's steward, the Mac, is lost and removed, and Sam adds a laptop: his
    /// device list does not freeze. Both other owner devices invite him again and each takes his
    /// accept at once, signing two shares of one epoch; once they gossip one is steward, only its
    /// chain is kept, it follows his record, laptop included, and a later accept of the old share
    /// is dropped.
    @Test
    func `R9-2: a lost steward passes to the device whose accept is taken, one at a time`() throws {
        var world = try World(seed: 14, owners: 3)
        let mac = world.owners[0]
        var replicas = try [world.shared(), SyncLinksRecord(journal: world.record.journal), SyncLinksRecord(journal: world.record.journal)]
        try gossip(&replicas, among: [0, 1, 2], own: world.own)
        try world.record.remove(mac.device, by: world.owners[1], now: 8, links: replicas[0].heads(of: mac.device))
        let own = try world.own
        let laptop = world.mix.identity()
        try world.sams.join(laptop, by: world.samPhone, now: 9)
        let share = try #require(replicas[1].resolve(own).people[world.sam]?.share)
        for index in [1, 2] {
            #expect(try SyncLinkedFollow.needsInvite(#require(replicas[index].resolve(own).people[world.sam]), own: own))
            try SyncLinkedFollow.accept(
                world.sams, from: world.sam, answering: share, links: &replicas[index], own: own, followed: nil,
                by: world.owners[index], now: 10,
            )
        }
        gossip(&replicas, among: [1, 2], own: own)
        #expect(replicas[1] == replicas[2])
        let person = try #require(replicas[1].resolve(own).people[world.sam])
        let steward = try #require([1, 2].first { world.owners[$0].device == person.steward })
        let other = steward == 1 ? 2 : 1
        #expect(person.follows == world.sams.anchor)
        #expect(replicas[1].active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device, laptop.device])
        #expect(!SyncLinkedFollow.follow(
            world.sam, links: &replicas[other], own: own, followed: world.sams, by: world.owners[other], now: 11,
        ))
        let chain = replicas[1].statements.values.compactMap(\.statement)
            .filter { $0.person == world.sam && ($0.kind == .admit || $0.kind == .remove) }
        #expect(Set(chain.map(\.signer)) == [world.owners[steward].device])
        let late = try SyncPersonLink.Accept(
            invite: UUID(), journal: world.record.journal, share: share, record: world.sams, identity: world.samPhone,
        )
        #expect(SyncLinkedFollow.handling(late, from: world.sam, pending: nil, in: replicas[1].resolve(own)) == .drop)
    }

    /// R9-4. Epochs stay within ``SyncLinksRecord/maxEpoch``: a share or stop past it, or below
    /// one, is never stored; a share at it is refused; and a stop at it signs and stops sharing.
    @Test
    func `R9-4: an epoch at the limit never traps, and a stop there still stops`() throws {
        let world = try World(seed: 15)
        let own = try world.own
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        func share(epoch: Int64) throws -> SyncLinksRecord {
            try .forged(SyncMembershipStatement(
                kind: .share, journal: world.record.journal, device: mac.device, signer: mac.device, person: world.sam,
                scope: SyncShareScope.everything.rawValue, epoch: epoch, at: 9, seen: [],
            ), by: mac)
        }
        for epoch in [Int64.max, SyncLinksRecord.maxEpoch + 1, 0, -1, .min] {
            #expect(try share(epoch: epoch).statements.isEmpty, "epoch \(epoch)")
        }
        try links.merge(share(epoch: SyncLinksRecord.maxEpoch), own: own)
        #expect(links.resolve(own).people[world.sam]?.epoch == SyncLinksRecord.maxEpoch)
        #expect(throws: SyncLinksRecord.SignError.full) {
            try links.share(with: world.sam, scope: .sessions, by: phone, own: own, now: 10)
        }
        try links.stop(sharingWith: world.sam, by: phone, own: own, now: 11)
        let person = links.resolve(own).people[world.sam]
        #expect(person?.scope == nil)
        #expect(person?.epoch == SyncLinksRecord.maxEpoch)
        #expect(links.resolve(own).membership(over: own).readers[world.sam] == nil)
        #expect(throws: SyncLinksRecord.SignError.notShared) {
            try links.stop(sharingWith: world.sam, by: mac, own: own, now: 12)
        }
    }

    /// R9-5. Two owner devices, apart, each share with five people: merged in either order they
    /// hold one record, sharing with the eight whose shares come first by id and holding nothing
    /// of the other two, and no ninth share signs.
    @Test
    func `R9-5: the cap on people holds in the record, whatever order shares arrive in`() throws {
        var world = try World(seed: 16)
        let own = try world.own
        var first = SyncLinksRecord(journal: world.record.journal), second = first
        var shares: [UUID: String] = [:]
        for index in 0 ..< 5 {
            let one = world.mix.uuid(), other = world.mix.uuid()
            shares[one] = try first.share(with: one, scope: .sessions, by: world.owners[0], own: own, now: Int64(10 + index))
            shares[other] = try second.share(with: other, scope: .sessions, by: world.owners[1], own: own, now: Int64(10 + index))
        }
        var forward = first, backward = second
        forward.merge(second, own: own)
        backward.merge(first, own: own)
        #expect(forward == backward)
        let resolved = forward.resolve(own)
        let ordered = shares.sorted { $0.value < $1.value }.map(\.key)
        #expect(Set(resolved.shared) == Set(ordered.prefix(SyncLinksRecord.maxSharedPeople)))
        #expect(ordered.dropFirst(SyncLinksRecord.maxSharedPeople).allSatisfy { resolved.people[$0] == nil })
        #expect(forward.statements.count == SyncLinksRecord.maxSharedPeople)
        #expect(throws: SyncLinksRecord.SignError.full) {
            try forward.share(with: UUID(), scope: .sessions, by: world.owners[0], own: own, now: 20)
        }
    }

    /// R9-5. The largest record the caps let through, every statement at its longest, stays
    /// within ``SyncLinksRecord/maxRecordBytes``.
    @Test
    func `R9-5: the record's worst case stays within its byte bound`() {
        let bound = SyncLinksTestBound.record
        print("The links record at the caps: at most \(bound) bytes of \(SyncLinksRecord.maxRecordBytes)")
        #expect(bound <= SyncLinksRecord.maxRecordBytes)
    }

    /// R9 lows. A removal that names none of the Mac's statements leaves the phone's earlier
    /// share in force: compaction kept it, as the phone's latest.
    @Test
    func `R9-low: compaction keeps the share that is in force once a later one is voided`() throws {
        var world = try World(seed: 17)
        let mac = world.owners[0], phone = world.owners[1]
        var links = SyncLinksRecord(journal: world.record.journal)
        let fallback = try links.share(with: world.sam, scope: .everything, follows: world.sams.anchor, by: phone, own: world.own, now: 3)
        try SyncLinkedFollow.follow(world.sam, links: &links, own: world.own, followed: world.sams, by: phone, now: 4)
        try links.share(with: world.sam, scope: .sessions, by: mac, own: world.own, now: 5)
        #expect(links.statements[fallback] != nil)
        try world.record.remove(mac.device, by: phone, now: 6)
        let own = try world.own
        let person = try #require(links.resolve(own).people[world.sam])
        #expect(person.share == fallback)
        #expect(person.steward == phone.device)
        #expect(person.scope == .everything)
        #expect(SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: world.sams, by: phone, now: 7))
        #expect(links.active(world.sam, own: own) == [world.samPhone.device, world.samTablet.device])
    }

    /// R9 lows. However many people the Mac shared with and stopped, what a removal of it names
    /// fits in a statement, and with it named nothing about sharing changes.
    @Test
    func `R9-low: a removal names every share and stop of the removed device that is kept`() throws {
        var world = try World(seed: 18)
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        for index in 0 ..< 40 {
            let person = world.mix.uuid()
            try links.share(with: person, scope: .sessions, by: mac, own: world.own, now: Int64(10 + 2 * index))
            try links.stop(sharingWith: person, by: mac, own: world.own, now: Int64(11 + 2 * index))
        }
        let before = try links.resolve(world.own)
        #expect(before.people.count == SyncLinksRecord.maxKeptPeople)
        let heads = links.heads(of: mac.device)
        #expect(heads.count <= SyncLinksRecord.maxKeptPeople + SyncLinksRecord.maxPeopleWithDevices)
        #expect(heads.count <= SyncMembershipRecord.maxSeenCount)
        try world.record.remove(mac.device, by: phone, now: 100, links: heads)
        let after = try links.resolve(world.own)
        #expect(after.shares == before.shares)
        #expect(Set(heads).isSubset(of: after.kept))
    }

    /// R9 lows. A device listed under two people, retired under one and active under the other,
    /// joins the merged membership under the one it is active for, whichever person sorts first.
    @Test(arguments: 19 ..< 23)
    func `R9-low: the membership lists a device under the person it is active for`(seed: UInt64) throws {
        var world = try World(seed: seed)
        let own = try world.own
        var links = try world.shared()
        try world.sams.remove(world.samTablet.device, by: world.samPhone, now: 10)
        SyncLinkedFollow.follow(world.sam, links: &links, own: own, followed: world.sams, by: world.owners[0], now: 11)
        try world.alexs.join(world.samTablet, by: world.alexPhone, now: 12)
        SyncLinkedFollow.follow(world.alex, links: &links, own: own, followed: world.alexs, by: world.owners[0], now: 13)
        let resolved = links.resolve(own)
        #expect(resolved.people[world.sam]?.devices[world.samTablet.device]?.active == false)
        #expect(resolved.people[world.alex]?.devices[world.samTablet.device]?.active == true)
        let device = resolved.membership(over: own).devices[world.samTablet.device]
        #expect(device?.person == world.alex)
        #expect(device?.retired == false)
    }

    /// R9-6. A followed record goes to each owner device that has not had it as it is, so one
    /// that becomes steward later holds it too; an accept answering another owner device's
    /// invite under the share in force is left for that device, and one answering an older
    /// share is dropped.
    @Test
    func `R9-6: followed records go to each owner device, and another device's accept is left for it`() throws {
        var world = try World(seed: 23, owners: 3)
        let own = try world.own
        let links = try world.shared()
        let store = SyncMembershipStore(directory: URL.temporaryDirectory.appending(path: "piru-followed-\(UUID().uuidString)"))
        let others = world.owners.dropFirst().map(\.device)
        #expect(store.followedOwed(world.sams, to: others) == others)
        try store.followedShared(world.sams, with: [others[0]])
        #expect(store.followedOwed(world.sams, to: others) == [others[1]])
        let laptop = world.mix.identity()
        try world.sams.join(laptop, by: world.samPhone, now: 10)
        #expect(store.followedOwed(world.sams, to: others) == others)

        let share = try #require(links.resolve(own).people[world.sam]?.share)
        let mine = SyncPendingInvite(id: UUID(), journal: world.record.journal, share: share, scope: .everything, sentAt: 0)
        func accept(invite: UUID, share: String) throws -> SyncPersonLink.Accept {
            try SyncPersonLink.Accept(invite: invite, journal: world.record.journal, share: share, record: world.sams, identity: world.samPhone)
        }
        let resolved = links.resolve(own)
        #expect(try SyncLinkedFollow.handling(accept(invite: mine.id, share: share), from: world.sam, pending: mine, in: resolved) == .take)
        #expect(try SyncLinkedFollow.handling(accept(invite: UUID(), share: share), from: world.sam, pending: mine, in: resolved) == .leave)
        #expect(try SyncLinkedFollow.handling(accept(invite: UUID(), share: share), from: world.sam, pending: nil, in: resolved) == .leave)
        #expect(try SyncLinkedFollow.handling(accept(invite: mine.id, share: "older"), from: world.sam, pending: mine, in: resolved) == .drop)
    }

    // MARK: Round 11

    /// R11-1. A reader's device keeps the other readers' parts beside its own: its membership
    /// lists Alex's phone and Alex as a reader and writer, so what Alex wrote merges there. Once
    /// sharing with Alex stops, the next part carries his stop and his phone is retired: what it
    /// sent before still verifies, anything it sends now is refused, and a part from before the
    /// stop arriving late never makes it active again.
    @Test
    func `R11-1: a reader's device takes the other readers' devices while they are shared with`() throws {
        let world = try World(seed: 31)
        let own = try world.own
        var links = try world.shared()
        let store = SyncMembershipStore(directory: URL.temporaryDirectory.appending(path: "piru-peers-\(UUID().uuidString)"))
        let link = SyncLinkedJournal(journal: world.record.journal, sharer: world.kiri, me: world.sam, sharerName: "", sharerKey: Data())
        try store.save(world.record)
        let early = links.part(for: world.sam, in: links.resolve(own))
        #expect(try store.mergeLinked(early, link: link))
        #expect(store.links(for: link.journal).persons == [world.sam])
        #expect(store.peers(for: link.journal).persons == [world.alex])
        let before = try #require(store.linkedMembership(link))
        #expect(before.readers[world.alex] == .sessions)
        #expect(before.writers.contains(world.alex))
        #expect(before.devices[world.alexPhone.device]?.retired == false)
        #expect(before.devices[world.samPhone.device]?.retired == false)

        try links.stop(sharingWith: world.alex, by: world.owners[1], own: own, now: 10)
        #expect(try store.mergeLinked(links.part(for: world.sam, in: links.resolve(own)), link: link))
        let after = try #require(store.linkedMembership(link))
        #expect(after.readers[world.alex] == nil)
        #expect(after.devices[world.alexPhone.device]?.retired == true)
        #expect(after.devices[world.samPhone.device]?.retired == false)

        try store.mergeLinked(early, link: link)
        let late = try #require(store.linkedMembership(link))
        #expect(late.readers[world.alex] == nil)
        #expect(late.devices[world.alexPhone.device]?.retired == true)
    }

    /// R11-2. A removed owner device's stop more than ``SyncLinksRecord/maxEpochStep`` above
    /// every other device's share and stop is never named by its removal, so it never counts once
    /// the device is out: Sam stays shared with, at the epoch the honest share left, and another
    /// owner device can share with him again.
    @Test
    func `R11-2: a removed device's epoch jump is never named, and the person stays shareable`() throws {
        var world = try World(seed: 32)
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        let jump = try SyncLinksRecord.forged(SyncMembershipStatement(
            kind: .stop, journal: world.record.journal, device: mac.device, signer: mac.device, person: world.sam,
            epoch: SyncLinksRecord.maxEpoch - 1, at: 9, seen: [],
        ), by: mac)
        let stop = try #require(jump.statements.keys.first)
        try links.merge(jump, own: world.own)
        #expect(try links.resolve(world.own).people[world.sam]?.scope == nil)
        let heads = links.heads(of: mac.device)
        #expect(!heads.contains(stop))
        #expect(!heads.isEmpty)
        try world.record.remove(mac.device, by: phone, now: 10, links: heads)
        let own = try world.own
        let person = try #require(links.resolve(own).people[world.sam])
        #expect(person.scope == .everything)
        #expect(person.epoch == 1)
        try links.share(with: world.sam, scope: .sessions, follows: world.sams.anchor, by: phone, own: own, now: 11)
        let again = try #require(links.resolve(own).people[world.sam])
        #expect(again.scope == .sessions)
        #expect(again.epoch == 2)
        #expect(links.statements[stop] == nil)
    }

    /// R11-3. A stopped person who leaves the kept set leaves a tombstone at their stop's epoch:
    /// a share replayed from before the stop counts for nothing, the tombstone travels between
    /// owner devices with the record and through its file, never into a reader's copy, and a new
    /// share signs above it and counts.
    @Test
    func `R11-3: a forgotten stop leaves a tombstone that a replayed share never passes`() throws {
        var world = try World(seed: 33)
        let own = try world.own
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        let before = links
        try links.stop(sharingWith: world.sam, by: mac, own: own, now: 5)
        for index in 0 ..< SyncLinksRecord.maxKeptPeople {
            let person = world.mix.uuid()
            try links.share(with: person, scope: .sessions, by: mac, own: own, now: Int64(10 + 2 * index))
            try links.stop(sharingWith: person, by: mac, own: own, now: Int64(11 + 2 * index))
        }
        #expect(links.resolve(own).people[world.sam] == nil)
        #expect(links.tombstones[world.sam] == 2)
        let replayed = links.merge(before, own: own)
        #expect(!replayed)
        #expect(links.resolve(own).people[world.sam] == nil)

        var other = SyncLinksRecord(journal: world.record.journal)
        other.merge(links, own: own)
        #expect(other == links)
        other.merge(before, own: own)
        #expect(other.resolve(own).people[world.sam] == nil)
        var reader = SyncLinksRecord(journal: world.record.journal)
        reader.merge(links, own: own, takingTombstones: false)
        #expect(reader.tombstones[world.sam] == nil)
        let decoded = try JSONDecoder().decode(SyncLinksRecord.self, from: JSONEncoder().encode(links))
        #expect(decoded == links)

        try links.share(with: world.sam, scope: .everything, follows: world.sams.anchor, by: phone, own: own, now: 100)
        let person = try #require(links.resolve(own).people[world.sam])
        #expect(person.scope == .everything)
        #expect(person.epoch == 3)
    }

    /// R11-5. A reader's device that forgets a stopped reader past ``SyncLinksRecord/maxKeptPeople``
    /// keeps the tombstone its compaction left through every later merge, so a part from before
    /// the stop, replayed after it, never shares that reader again there.
    @Test
    func `R11-5: a reader keeps the tombstone of a stop its own copy forgot`() throws {
        var world = try World(seed: 35)
        let own = try world.own
        var links = try world.shared()
        let store = SyncMembershipStore(directory: URL.temporaryDirectory.appending(path: "piru-tombstones-\(UUID().uuidString)"))
        let link = SyncLinkedJournal(journal: world.record.journal, sharer: world.kiri, me: world.sam, sharerName: "", sharerKey: Data())
        try store.save(world.record)
        func send() throws {
            try store.mergeLinked(links.part(for: world.sam, in: links.resolve(own)), link: link)
        }
        let early = links.part(for: world.sam, in: links.resolve(own))
        try store.mergeLinked(early, link: link)
        try links.stop(sharingWith: world.alex, by: world.owners[1], own: own, now: 10)
        try send()
        for index in 0 ..< SyncLinksRecord.maxKeptPeople {
            let person = world.mix.uuid()
            try links.share(with: person, scope: .sessions, by: world.owners[0], own: own, now: Int64(20 + 2 * index))
            try links.stop(sharingWith: person, by: world.owners[0], own: own, now: Int64(21 + 2 * index))
            if index == SyncLinksRecord.maxKeptPeople / 2 {
                try send()
            }
        }
        try send()
        #expect(store.peers(for: link.journal).tombstones[world.alex] != nil)

        try store.mergeLinked(early, link: link)
        #expect(store.peers(for: link.journal).tombstones[world.alex] != nil)
        let late = try #require(store.linkedMembership(link))
        #expect(late.readers[world.alex] == nil)
        #expect(late.devices[world.alexPhone.device]?.retired != false)
    }

    /// R11-4. A stop for a person whose steward was removed before any accept moved it lists
    /// none of their devices: it goes to the devices of the record their share in force follows,
    /// once that record is held here, and to none of the owner's.
    @Test
    func `R11-4: a stop for a person with no devices listed goes to the devices of the record followed`() throws {
        var world = try World(seed: 34)
        let mac = world.owners[0], phone = world.owners[1]
        var links = try world.shared()
        try world.record.remove(mac.device, by: phone, now: 8, links: links.heads(of: mac.device))
        let own = try world.own
        try links.stop(sharingWith: world.sam, by: phone, own: own, now: 9)
        let person = try #require(links.resolve(own).people[world.sam])
        #expect(person.scope == nil)
        #expect(person.devices.isEmpty)
        #expect(person.follows == world.sams.anchor)
        let store = SyncMembershipStore(directory: URL.temporaryDirectory.appending(path: "piru-stop-\(UUID().uuidString)"))
        #expect(SyncMembershipGossip.stopRecipients(of: person, members: store, own: own).isEmpty)
        try store.takeFollowed(world.sams)
        let recipients = SyncMembershipGossip.stopRecipients(of: person, members: store, own: own)
        #expect(recipients.map(\.device) == [world.samPhone.device, world.samTablet.device].sorted())
        let shared = try #require(links.resolve(own).people[world.alex])
        #expect(SyncMembershipGossip.stopRecipients(of: shared, members: store, own: own).isEmpty)
    }

    // MARK: Fuzzer

    /// Random histories: two or three owner devices, each with its own links replica, its own
    /// view of the membership record and its own copy of Sam's and Alex's records; a thief on one
    /// of Sam's devices admitting puppets with junk names, removing his tablet and forking, fed
    /// to each owner device separately; Alex squatting Sam's ids and forging links statements;
    /// steward moves, each taking the accept of its invite or not; and an owner device that,
    /// before its removal, becomes Sam's steward following a journal of its own with a puppet in
    /// it, then is removed on one device while the others learn of it late, and forges after.
    /// 8 × 4 seeds, off the main actor; a failure names its seed.
    @Test(arguments: 0 ..< 8)
    func `Random attacks by a thief on a reader's device and a malicious reader keep the links invariants`(batch: UInt64) throws {
        for seed in batch * 4 ..< (batch + 1) * 4 {
            try Self.fuzz(seed: seed)
        }
    }

    /// One history and its checks:
    /// 1. the owner devices' replicas converge on one links record;
    /// 2. each person's part stays within ``SyncLinksTestBound/perPerson(owners:)``, and the
    ///    record within ``SyncLinksRecord/maxRecordBytes``;
    /// 3. once Sam's phone removes the thief, and each person whose steward is out or who
    ///    follows nothing has answered an invite under the share in force, Sam's active devices
    ///    are his honest ones active in his record, and his part resolves the same on his devices;
    /// 4. Alex's active devices are his phone alone: none of Sam's ids and nothing he squatted;
    /// 5. no statement Alex forged, nor any admission or removal the removed owner device
    ///    signed, is kept anywhere, and no puppet it pinned is listed active;
    /// 6. a stop from any owner device signs, and reaches every replica and Sam's part.
    static func fuzz(seed: UInt64) throws {
        var world = try World(seed: seed, owners: seed.isMultiple(of: 2) ? 3 : 2)
        let sam = world.sam, alex = world.alex
        let owners = world.owners
        let thief = world.mix.identity()
        try world.sams.join(thief, by: world.samPhone, now: 3)
        var views = owners.map { _ in world.record }
        var owns = try views.map { try $0.resolve() }
        var replicas = owners.map { _ in SyncLinksRecord(journal: world.record.journal) }
        replicas[0] = try world.shared()
        var samCopies = owners.map { _ in world.sams }
        var alexCopies = owners.map { _ in world.alexs }
        var honest = Array(owners.indices)
        gossip(&replicas, among: honest, owns: owns)
        var forks = [world.sams]
        var puppets: [SyncIdentity] = []
        var laptops: [SyncIdentity] = []
        var pinned: [SyncIdentity] = []
        var junk: Set<String> = []
        var removedOwner: Int?
        let longName = String(repeating: "\u{1}\"\\é", count: 40)
        var clock: Int64 = 10

        func deliver(_ links: SyncLinksRecord, to index: Int) {
            junk.formUnion(links.statements.keys)
            replicas[index].merge(links, own: owns[index])
        }

        for _ in 0 ..< Int.random(in: 20 ... 40, using: &world.mix) {
            clock += 1
            let index = try #require(honest.randomElement(using: &world.mix))
            switch Int.random(in: 0 ..< 12, using: &world.mix) {
            case 0, 1:
                let fork = Int.random(in: forks.indices, using: &world.mix)
                let puppet = world.mix.identity()
                if (try? forks[fork].join(puppet, name: longName, by: thief, now: clock)) != nil {
                    puppets.append(puppet)
                }
            case 2:
                let fork = Int.random(in: forks.indices, using: &world.mix)
                try? forks[fork].remove(world.samTablet.device, by: thief, now: clock)
            case 3:
                try forks.append(#require(forks.randomElement(using: &world.mix)))
            case 4:
                if laptops.count < 2 {
                    let laptop = world.mix.identity()
                    try world.sams.join(laptop, by: world.samPhone, now: clock)
                    laptops.append(laptop)
                }
            case 5:
                samCopies[index].merge(world.sams)
                if Bool.random(using: &world.mix) {
                    try samCopies[index].merge(#require(forks.randomElement(using: &world.mix)))
                }
                alexCopies[index].merge(world.alexs)
            case 6:
                SyncLinkedFollow.follow(sam, links: &replicas[index], own: owns[index], followed: samCopies[index], by: owners[index], now: clock)
                SyncLinkedFollow.follow(alex, links: &replicas[index], own: owns[index], followed: alexCopies[index], by: owners[index], now: clock)
            case 7:
                // Share My Journal from this device, whose accept arrives now or later.
                if let share = try? replicas[index].share(with: sam, scope: .everything, by: owners[index], own: owns[index], now: clock),
                   Bool.random(using: &world.mix) {
                    try? SyncLinkedFollow.accept(
                        samCopies[index], from: sam, answering: share, links: &replicas[index], own: owns[index], followed: nil,
                        by: owners[index], now: clock,
                    )
                }
            case 8:
                let to = try #require(honest.randomElement(using: &world.mix))
                replicas[to].merge(replicas[index], own: owns[to])
            case 9:
                switch Int.random(in: 0 ..< 3, using: &world.mix) {
                case 0: try? world.alexs.claim(world.samTablet, by: world.alexPhone, now: clock)
                case 1: try? world.alexs.join(world.mix.squatting(world.samPhone.device), by: world.alexPhone, now: clock)
                default:
                    let share = replicas[index].resolve(owns[index]).people[sam]?.share
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .stop, journal: world.record.journal, device: world.alexPhone.device, signer: world.alexPhone.device,
                        person: sam, epoch: 1000, at: clock, seen: [],
                    ), by: world.alexPhone), to: index)
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .remove, journal: world.record.journal, device: world.samPhone.device, signer: world.alexPhone.device,
                        person: sam, under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                    ), by: world.alexPhone), to: index)
                }
            case 10:
                // The membership record reaches another owner device.
                let to = try #require(honest.randomElement(using: &world.mix))
                views[to].merge(views[index])
                owns[to] = try views[to].resolve()
            default:
                if owners.count == 3, removedOwner == nil {
                    let target = try #require(honest.filter { $0 != index }.randomElement(using: &world.mix))
                    // Before its removal the thief on the target becomes Sam's steward following
                    // a journal of its own, admits the puppet in it, and gossips to the remover.
                    let puppet = world.mix.identity()
                    let fake = try SyncMembershipRecord.found(
                        journal: world.mix.uuid(), person: world.mix.uuid(), identity: puppet, name: "", platform: "iOS", now: clock,
                    )
                    if (try? replicas[target].share(
                        with: sam, scope: .everything, follows: fake.anchor, by: owners[target], own: owns[target], now: clock,
                    )) != nil {
                        SyncLinkedFollow.follow(sam, links: &replicas[target], own: owns[target], followed: fake, by: owners[target], now: clock)
                        pinned.append(puppet)
                    }
                    replicas[index].merge(replicas[target], own: owns[index])
                    try views[index].remove(
                        owners[target].device, by: owners[index], now: clock, links: replicas[index].heads(of: owners[target].device),
                    )
                    owns[index] = try views[index].resolve()
                    honest.removeAll { $0 == target }
                    removedOwner = target
                    // The thief on the removed device signs on: a stop and an admission of a puppet.
                    let share = replicas[index].resolve(owns[index]).people[sam]?.share
                    let head = replicas[target].heads(of: owners[target].device).first
                    let late = world.mix.identity()
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .stop, journal: world.record.journal, device: owners[target].device, signer: owners[target].device,
                        person: sam, epoch: 1000, prior: head, at: clock, seen: [],
                    ), by: owners[target]), to: index)
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .admit, journal: world.record.journal, device: late.device, signer: owners[target].device, person: sam,
                        signingKey: late.signingKey.publicKey.rawRepresentation, agreementKey: late.agreementKey.publicKey.rawRepresentation,
                        name: "", platform: "iOS", under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                    ), by: owners[target]), to: index)
                }
            }
        }

        // Every owner device learns of the removal.
        for index in honest {
            for other in honest {
                views[index].merge(views[other])
            }
        }
        let own = try views[honest[0]].resolve()
        owns = owners.map { _ in own }

        // Everything reaches Sam's phone, which removes the thief and its puppets.
        for fork in forks {
            world.sams.merge(fork)
        }
        clock += 1
        for device in [thief] + puppets {
            guard try world.sams.resolve().isActive(device.device) else { continue }
            try world.sams.remove(device.device, by: world.samPhone, now: clock)
        }
        let theirs = try world.sams.resolve()
        let expectedSam = Set(([world.samPhone, world.samTablet] + laptops).map(\.device).filter { theirs.isActive($0) })
        let expectedAlex: Set = [world.alexPhone.device]
        for index in honest {
            samCopies[index].merge(world.sams)
            alexCopies[index].merge(world.alexs)
        }

        // The owner devices follow and gossip until nothing changes. A person whose steward is
        // out, or whose share in force follows no record of theirs, answers the invite it owes
        // them, and the first owner device takes the accept; the first shares again only when
        // sharing stopped or a share's admissions ran out short of their devices.
        var shares = 0, accepts = 0
        for _ in 0 ..< 8 {
            let before = replicas
            clock += 1
            for index in honest {
                SyncLinkedFollow.follow(sam, links: &replicas[index], own: own, followed: samCopies[index], by: owners[index], now: clock)
                SyncLinkedFollow.follow(alex, links: &replicas[index], own: own, followed: alexCopies[index], by: owners[index], now: clock)
            }
            gossip(&replicas, among: honest, own: own)
            let resolved = replicas[honest[0]].resolve(own)
            for (person, expected, record) in [(sam, expectedSam, world.sams), (alex, expectedAlex, world.alexs)] {
                let scope: SyncShareScope = person == sam ? .everything : .sessions
                if let current = resolved.people[person], current.scope != nil, let share = current.share,
                   SyncLinkedFollow.needsInvite(current, own: own) || current.follows != record.anchor {
                    try SyncLinkedFollow.accept(
                        record, from: person, answering: share, links: &replicas[honest[0]], own: own, followed: nil,
                        by: owners[honest[0]], now: clock,
                    )
                    accepts += 1
                } else if resolved.people[person].map({
                    $0.scope == nil || $0.share == nil
                        || ($0.admissions >= SyncLinksRecord.maxAdmissions && Set($0.activeDevices.map(\.device)) != expected)
                }) ?? true {
                    try replicas[honest[0]].share(
                        with: person, scope: scope, follows: record.anchor, by: owners[honest[0]], own: own, now: clock,
                    )
                    shares += 1
                }
            }
            if replicas == before {
                break
            }
        }

        let label = "seed \(seed)"
        let settled = replicas[honest[0]]
        #expect(honest.allSatisfy { replicas[$0] == settled }, "\(label): replicas diverge")
        #expect(shares + accepts <= 4, "\(label): shared again \(shares) times, accepted \(accepts) times")
        for person in [sam, alex] {
            let bytes = settled.projection(for: person).bytes
            #expect(bytes <= SyncLinksTestBound.perPerson(owners: owners.count), "\(label): \(bytes) bytes")
        }
        #expect(settled.bytes <= SyncLinksRecord.maxRecordBytes, "\(label)")
        #expect(settled.active(sam, own: own) == expectedSam, "\(label): Sam's devices")
        #expect(settled.projection(for: sam).active(sam, own: own) == expectedSam, "\(label): Sam's part")
        #expect(settled.active(alex, own: own) == expectedAlex, "\(label): Alex's devices")
        #expect(junk.isDisjoint(with: honest.flatMap { replicas[$0].statements.keys }), "\(label): a forgery kept")
        if let removedOwner {
            let signed = honest.flatMap { replicas[$0].statements.values.compactMap(\.statement) }
                .filter { $0.signer == owners[removedOwner].device && ($0.kind == .admit || $0.kind == .remove) }
            #expect(signed.isEmpty, "\(label): the removed device's chain kept")
        }
        let membership = settled.resolve(own).membership(over: own)
        #expect(pinned.allSatisfy { membership.devices[$0.device].map(\.retired) ?? true }, "\(label): a pinned puppet listed active")

        let stopper = try #require(honest.randomElement(using: &world.mix))
        try replicas[stopper].stop(sharingWith: sam, by: owners[stopper], own: own, now: clock + 1)
        gossip(&replicas, among: honest, own: own)
        for index in honest {
            let membership = replicas[index].resolve(own).membership(over: own)
            #expect(membership.readers[sam] == nil, "\(label): still shared on \(index)")
            #expect(expectedSam.allSatisfy { membership.devices[$0]?.retired == true }, "\(label): a device not retired")
        }
        var onSam = settled.projection(for: sam)
        onSam.merge(replicas[stopper], own: own, person: sam)
        #expect(onSam.resolve(own).people[sam]?.scope == nil, "\(label): Sam's part still shared")
    }
}
