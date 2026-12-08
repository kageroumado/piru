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
    for _ in 0 ..< 2 {
        for from in indices {
            for to in indices where to != from {
                replicas[to].merge(replicas[from], own: own)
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
        try SyncLinkedFollow.accept(fresh, from: world.sam, scope: .everything, links: &links, own: own, followed: nil, by: mac, now: 6)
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
        let accept = try SyncPersonLink.Accept(invite: UUID(), journal: world.record.journal, record: world.sams, identity: world.alexPhone)
        #expect(!accept.isSigned)
        let squatted = try SyncPersonLink.Accept(invite: UUID(), journal: world.record.journal, record: world.sams, identity: squat)
        #expect(!squatted.isSigned)
    }

    /// R8-4. What a reader holds and sends: his own record holds his own devices' statements
    /// alone, and his part of the links record holds statements about him alone.
    @Test
    func `R8-4: a reader's record and part hold nothing about anyone else`() throws {
        let world = try World(seed: 4)
        let own = try world.own
        let links = try world.shared()
        let part = links.projection(for: world.sam)
        #expect(part.statements.values.allSatisfy { $0.statement?.person == world.sam })
        #expect(part.resolve(own).people.keys.sorted() == [world.sam])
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

    // MARK: Fuzzer

    /// Random histories: two or three owner devices, each with its own links replica and its own
    /// copy of Sam's and Alex's records; a thief on one of Sam's devices admitting puppets with
    /// junk names, removing his tablet and forking, fed to each owner device separately; Alex
    /// squatting Sam's ids and forging links statements; steward moves; and an owner device
    /// removed, which then forges. 8 × 4 seeds, off the main actor; a failure names its seed.
    @Test(arguments: 0 ..< 8)
    func `Random attacks by a thief on a reader's device and a malicious reader keep the links invariants`(batch: UInt64) throws {
        for seed in batch * 4 ..< (batch + 1) * 4 {
            try Self.fuzz(seed: seed)
        }
    }

    /// One history and its checks:
    /// 1. the owner devices' replicas converge on one links record;
    /// 2. each person's part stays within ``SyncLinksTestBound/perPerson(owners:)``;
    /// 3. once Sam's phone removes the thief, Sam's active devices are his honest ones active in
    ///    his record, and his part resolves the same on his devices;
    /// 4. Alex's active devices are his phone alone: none of Sam's ids and nothing he squatted;
    /// 5. no statement Alex or the removed owner device forged is kept anywhere;
    /// 6. a stop from any owner device signs, and reaches every replica and Sam's part.
    static func fuzz(seed: UInt64) throws {
        var world = try World(seed: seed, owners: seed.isMultiple(of: 2) ? 3 : 2)
        let sam = world.sam, alex = world.alex
        let owners = world.owners
        let thief = world.mix.identity()
        try world.sams.join(thief, by: world.samPhone, now: 3)
        var own = try world.own
        var replicas = owners.map { _ in SyncLinksRecord(journal: world.record.journal) }
        replicas[0] = try world.shared()
        var samCopies = owners.map { _ in world.sams }
        var alexCopies = owners.map { _ in world.alexs }
        var honest = Array(owners.indices)
        gossip(&replicas, among: honest, own: own)
        var forks = [world.sams]
        var puppets: [SyncIdentity] = []
        var laptops: [SyncIdentity] = []
        var junk: Set<String> = []
        var removedOwner: Int?
        let longName = String(repeating: "\u{1}\"\\é", count: 40)
        var clock: Int64 = 10

        func deliver(_ links: SyncLinksRecord, to index: Int) {
            junk.formUnion(links.statements.keys)
            replicas[index].merge(links, own: own)
        }

        for _ in 0 ..< Int.random(in: 20 ... 40, using: &world.mix) {
            clock += 1
            let index = try #require(honest.randomElement(using: &world.mix))
            switch Int.random(in: 0 ..< 11, using: &world.mix) {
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
                SyncLinkedFollow.follow(sam, links: &replicas[index], own: own, followed: samCopies[index], by: owners[index], now: clock)
                SyncLinkedFollow.follow(alex, links: &replicas[index], own: own, followed: alexCopies[index], by: owners[index], now: clock)
            case 7:
                try? replicas[index].share(with: sam, scope: .everything, by: owners[index], own: own, now: clock)
            case 8:
                let to = try #require(honest.randomElement(using: &world.mix))
                replicas[to].merge(replicas[index], own: own)
            case 9:
                switch Int.random(in: 0 ..< 3, using: &world.mix) {
                case 0: try? world.alexs.claim(world.samTablet, by: world.alexPhone, now: clock)
                case 1: try? world.alexs.join(world.mix.squatting(world.samPhone.device), by: world.alexPhone, now: clock)
                default:
                    let share = replicas[index].resolve(own).people[sam]?.share
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .stop, journal: world.record.journal, device: world.alexPhone.device, signer: world.alexPhone.device,
                        person: sam, epoch: 1000, at: clock, seen: [],
                    ), by: world.alexPhone), to: index)
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .remove, journal: world.record.journal, device: world.samPhone.device, signer: world.alexPhone.device,
                        person: sam, under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                    ), by: world.alexPhone), to: index)
                }
            default:
                if owners.count == 3, removedOwner == nil {
                    let target = try #require(honest.filter { $0 != index }.randomElement(using: &world.mix))
                    try world.record.remove(
                        owners[target].device, by: owners[index], now: clock, links: replicas[index].heads(of: owners[target].device),
                    )
                    own = try world.own
                    honest.removeAll { $0 == target }
                    removedOwner = target
                    // The thief on the removed device signs on: a stop and an admission of a puppet.
                    let share = replicas[index].resolve(own).people[sam]?.share
                    let head = replicas[target].heads(of: owners[target].device).first
                    let puppet = world.mix.identity()
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .stop, journal: world.record.journal, device: owners[target].device, signer: owners[target].device,
                        person: sam, epoch: 1000, prior: head, at: clock, seen: [],
                    ), by: owners[target]), to: index)
                    try deliver(.forged(SyncMembershipStatement(
                        kind: .admit, journal: world.record.journal, device: puppet.device, signer: owners[target].device, person: sam,
                        signingKey: puppet.signingKey.publicKey.rawRepresentation, agreementKey: puppet.agreementKey.publicKey.rawRepresentation,
                        name: "", platform: "iOS", under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                    ), by: owners[target]), to: index)
                }
            }
        }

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

        // The owner devices follow and gossip until nothing changes. The first shares again when
        // a person's steward is out or their share's admissions ran out short of their devices.
        var shares = 0
        for _ in 0 ..< 8 {
            let before = replicas
            clock += 1
            for index in honest {
                SyncLinkedFollow.follow(sam, links: &replicas[index], own: own, followed: samCopies[index], by: owners[index], now: clock)
                SyncLinkedFollow.follow(alex, links: &replicas[index], own: own, followed: alexCopies[index], by: owners[index], now: clock)
            }
            gossip(&replicas, among: honest, own: own)
            let resolved = replicas[honest[0]].resolve(own)
            for (person, expected, anchor) in [(sam, expectedSam, world.sams.anchor), (alex, expectedAlex, world.alexs.anchor)] {
                let current = resolved.people[person]
                let stalled = current.map {
                    $0.scope == nil || !own.isActive($0.steward ?? SyncDeviceID())
                        || ($0.admissions >= SyncLinksRecord.maxAdmissions && Set($0.activeDevices.map(\.device)) != expected)
                } ?? true
                if stalled {
                    try replicas[honest[0]].share(
                        with: person, scope: person == sam ? .everything : .sessions, follows: anchor, by: owners[honest[0]], own: own, now: clock,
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
        #expect(shares <= 4, "\(label): shared again \(shares) times")
        for person in [sam, alex] {
            let bytes = settled.projection(for: person).bytes
            #expect(bytes <= SyncLinksTestBound.perPerson(owners: owners.count), "\(label): \(bytes) bytes")
        }
        #expect(settled.bytes <= SyncLinksRecord.maxRecordBytes, "\(label)")
        #expect(settled.active(sam, own: own) == expectedSam, "\(label): Sam's devices")
        #expect(settled.projection(for: sam).active(sam, own: own) == expectedSam, "\(label): Sam's part")
        #expect(settled.active(alex, own: own) == expectedAlex, "\(label): Alex's devices")
        #expect(junk.isDisjoint(with: honest.flatMap { replicas[$0].statements.keys }), "\(label): a forgery kept")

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
