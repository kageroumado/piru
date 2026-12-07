import CryptoKit
import Foundation
import Testing
@testable import Piru

/// SplitMix64: every key, id and choice below comes from it, so a seed replays the same history
/// byte for byte.
private nonisolated struct Mix: RandomNumberGenerator {
    var state: UInt64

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

    mutating func identity() -> SyncIdentity {
        // swiftlint:disable:next force_try
        try! SyncIdentity(
            device: SyncDeviceID(uuid()), signingKey: .init(rawRepresentation: bytes(32)),
            agreementKey: .init(rawRepresentation: bytes(32)),
        )
    }

    mutating func admissionKey() -> SyncAdmissionKey {
        // swiftlint:disable:next force_try
        try! SyncAdmissionKey(signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
    }
}

/// Signs statements the way a device that ignores the app's checks would.
private nonisolated struct Forger {
    let journal: UUID
    let owner: UUID

    func admit(
        _ device: SyncIdentity, signer: SyncDeviceID, key: Curve25519.Signing.PrivateKey, seen: [String], at: Int64 = 9,
        signingKey: Data? = nil, person: UUID? = nil,
    ) throws -> SignedSyncMembershipStatement {
        try SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device.device, signer: signer, person: person ?? owner,
            signingKey: signingKey ?? device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", at: at,
            seen: seen.sorted(),
        ), with: key)
    }

    func remove(_ device: SyncDeviceID, by signer: SyncIdentity, seen: [String], at: Int64 = 9) throws -> SignedSyncMembershipStatement {
        try SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: signer.device, at: at, seen: seen.sorted(),
        ), with: signer.signingKey)
    }

    func rekey(_ key: SyncAdmissionKey, by signer: SyncIdentity, seen: [String]) throws -> SignedSyncMembershipStatement {
        try SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .rekey, journal: journal, device: signer.device, signer: signer.device,
            admissionKey: key.publicKeys.signingKey, admissionAgreementKey: key.publicKeys.agreementKey, at: 9,
            seen: seen.sorted(),
        ), with: signer.signingKey)
    }
}

private nonisolated extension SyncMembershipRecord {
    /// The record of `statements` from the same anchor, as gossip carries them.
    func carrying(_ statements: [SignedSyncMembershipStatement]) throws -> Self {
        try Self(
            journal: journal, anchor: anchor,
            statements: Dictionary(statements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
        )
    }

    /// Admits `device` as one of `person`'s on `signer`'s signature.
    mutating func admit(
        _ device: SyncIdentity, person: UUID, name: String = "", platform: String = "iOS", by signer: SyncIdentity, now: Int64,
    ) throws {
        try admit(
            device.device, person: person, signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: name, platform: platform, by: signer, now: now,
        )
    }

    /// Admits `device` as one of the linked `person`'s on an owner device's signature.
    mutating func admitLinked(_ device: SyncIdentity, person: UUID, follows: String = "own", by signer: SyncIdentity, now: Int64) throws {
        try admitLinked(
            Member(
                device: device.device, person: person, signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
                addedBy: signer.device, addedAt: now, removed: false,
            ),
            person: person, follows: follows, by: signer, now: now,
        )
    }

    /// Only the founding statement: a device that has heard nothing yet.
    func bare() throws -> Self {
        try Self(journal: journal, anchor: anchor, statements: statements.filter { $0.key == anchor })
    }
}

/// F's journal shared with L, and L's own journal with a thief X among its devices, where the
/// linked fuzzer starts: F's founder followed L's record on the accept, and each of F's owner
/// devices holds its own replica of F's record and its own copy of L's.
private nonisolated struct LinkedWorld {
    let forger: Forger
    let reader: UUID
    let owners: [SyncIdentity]
    let lOwner: UUID
    let lForger: Forger
    let honest: [SyncIdentity]
    let thief: SyncIdentity
    /// L's record before X's attack.
    let honestOwn: SyncMembershipRecord
    var record: SyncMembershipRecord
    var replicas: [SyncMembershipRecord]
    var views: [SyncMembershipRecord]
    /// The ids of what X signed into F's record.
    var forged: Set<String> = []

    var owner: UUID {
        forger.owner
    }

    var followers: [SyncIdentity] {
        owners
    }

    var honestStatements: [SignedSyncMembershipStatement] {
        honestOwn.statements.keys.sorted().compactMap { honestOwn.statements[$0] }
    }

    init(mix: inout Mix, clock: inout Int64) throws {
        forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        reader = mix.uuid()
        let key = mix.admissionKey()
        let founder = mix.identity()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: founder, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        var owners = [founder]
        for _ in 0 ..< Int.random(in: 1 ... 2, using: &mix) {
            let device = mix.identity()
            if Bool.random(using: &mix) {
                try record.admit(device, name: "", platform: "iOS", with: key, now: clock)
            } else {
                try record.admit(device, person: forger.owner, by: founder, now: clock)
            }
            owners.append(device)
            clock += 1
        }
        try record.share(with: reader, scope: Bool.random(using: &mix) ? .everything : .sessions, by: founder, now: clock)
        clock += 1
        lOwner = mix.uuid()
        let lPhone = mix.identity()
        var own = try SyncMembershipRecord.found(
            journal: mix.uuid(), person: lOwner, identity: lPhone, name: "Phone", platform: "iOS", now: 1,
        )
        var honest = [lPhone]
        for _ in 0 ..< Int.random(in: 0 ... 2, using: &mix) {
            let device = mix.identity()
            try own.admit(device, person: lOwner, by: lPhone, now: clock)
            honest.append(device)
            clock += 1
        }
        thief = mix.identity()
        try own.admit(thief, person: lOwner, by: honest[Int.random(in: honest.indices, using: &mix)], now: clock)
        clock += 1
        lForger = Forger(journal: own.journal, owner: lOwner)
        SyncLinkedFollow.follow(reader, in: &record, own: [own], pins: [own.anchor], by: founder, now: clock)
        clock += 1
        self.owners = owners
        self.honest = honest
        self.record = record
        honestOwn = own
        replicas = Array(repeating: record, count: owners.count)
        views = Array(repeating: own, count: owners.count)
    }

    /// Owner device `index` follows L's record from its own copy into its own replica.
    @discardableResult
    mutating func follow(_ index: Int, now: Int64) -> Bool {
        SyncLinkedFollow.follow(reader, in: &replicas[index], own: [views[index]], by: owners[index], now: now)
    }

    /// X signs into replica `index` what a device that ignores the app's checks would: a puppet,
    /// or a removal of an owner device or of one of L's, citing its own admission or every head.
    mutating func forge(into index: Int, mix: inout Mix) throws {
        let resolved = try replicas[index].resolve()
        guard let admission = resolved.members[thief.device]?.admission else { return }
        let seen = Bool.random(using: &mix) ? [admission] : resolved.frontier
        let statement = switch Int.random(in: 0 ..< 3, using: &mix) {
        case 0:
            try forger.admit(mix.identity(), signer: thief.device, key: thief.signingKey, seen: seen, person: reader)
        case 1:
            try forger.remove(owners[Int.random(in: owners.indices, using: &mix)].device, by: thief, seen: seen)
        default:
            try forger.remove(honest[Int.random(in: honest.indices, using: &mix)].device, by: thief, seen: seen)
        }
        let stored = replicas[index].insert(statement)
        #expect(!stored)
        forged.insert(statement.id)
    }
}

@Suite("Sync membership against a removed device")
nonisolated struct SyncMembershipAdversaryTests {
    // MARK: Named scenarios

    /// F founds with key K; D, then R, join with K; R removes D. D's backdated removals of
    /// everyone else retire K, which defeats R's admission, and R's removal defeats them: a
    /// conflict through a key with no ring, where every removal stands (the accepted limit in the
    /// protocol spec). Every device is out, D too, and each says why.
    @Test(arguments: 0 ..< 6)
    func `A thief whose remover joined by account takes the journal down with it, in every order`(order: Int) throws {
        var mix = Mix(state: 0xA11CE)
        let f = mix.identity(), a = mix.identity(), d = mix.identity(), r = mix.identity()
        let key = mix.admissionKey()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.admit(
            a.device,
            person: forger.owner,
            signingKey: a.signingKey.publicKey.rawRepresentation,
            agreementKey: a.agreementKey.publicKey.rawRepresentation,
            name: "A",
            platform: "iOS",
            by: f,
            now: 2,
        )
        try record.admit(d, name: "D", platform: "iOS", with: key, now: 3)
        let thiefSaw = record.statements.keys.sorted()
        try record.admit(r, name: "R", platform: "iOS", with: key, now: 4)
        try record.remove(d.device, by: r, now: 5)
        let removal = try #require(record.resolve().standing.first { record.statements[$0]?.statement?.kind == .remove })

        let backdated = try [f.device, a.device].map { try forger.remove($0, by: d, seen: thiefSaw) }
        var pieces = try [record] + backdated.map { try record.carrying(record.statements.values.filter { thiefSaw.contains($0.id) } + [$0]) }
        pieces = Self.permutation(order, of: pieces)
        var replica = try record.bare()
        for piece in pieces {
            replica.merge(piece)
        }
        let resolved = try replica.resolve()
        #expect(resolved.standing.contains(removal))
        #expect(resolved.active.isEmpty)
        for device in [f, a, r, d] {
            #expect(replica.removal(of: device.device) != nil)
        }
        #expect(replica.removal(of: r.device)?.mutual == true)
    }

    /// The mirror of the case above, and why it is accepted: T holds key K, H removes T, and T
    /// admits a puppet P with K, backdated, that removes H. H's removal only retires K; were it
    /// to fall, T would stay in the journal. Both T and P end removed.
    @Test(arguments: 0 ..< 6)
    func `A thief that still holds the key and admits a puppet to remove its remover ends removed`(order: Int) throws {
        var mix = Mix(state: 0xB0B)
        let f = mix.identity(), h = mix.identity(), t = mix.identity(), puppet = mix.identity()
        let key = mix.admissionKey()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.admit(
            h.device,
            person: forger.owner,
            signingKey: h.signingKey.publicKey.rawRepresentation,
            agreementKey: h.agreementKey.publicKey.rawRepresentation,
            name: "H",
            platform: "iOS",
            by: f,
            now: 2,
        )
        try record.admit(t, name: "T", platform: "iOS", with: key, now: 3)
        let thiefSaw = record.statements.keys.sorted()
        try record.remove(t.device, by: h, now: 4)
        let removal = try #require(record.resolve().standing.first { record.statements[$0]?.statement?.kind == .remove })

        let admitted = try forger.admit(puppet, signer: key.publicKeys.signer, key: key.signingKey, seen: thiefSaw)
        let removesH = try forger.remove(h.device, by: puppet, seen: [admitted.id])
        let past = record.statements.values.filter { thiefSaw.contains($0.id) }
        var pieces = try [record, record.carrying(past + [admitted]), record.carrying(past + [admitted, removesH])]
        pieces = Self.permutation(order, of: pieces)
        var replica = try record.bare()
        for piece in pieces {
            replica.merge(piece)
        }
        let resolved = try replica.resolve()
        #expect(resolved.standing.contains(removal))
        #expect(resolved.members[t.device]?.removed == true)
        #expect(!resolved.isActive(puppet.device))
        #expect(resolved.isActive(f.device))
        #expect(replica.removal(of: h.device)?.mutual == true)
    }

    @Test
    func `A verified statement that falls fills the held budget, not the main one`() throws {
        var mix = Mix(state: 7)
        let f = mix.identity(), a = mix.identity(), d = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        for (device, at) in [(a, Int64(2)), (d, 3)] {
            try record.admit(
                device.device,
                person: forger.owner,
                signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation,
                name: "",
                platform: "iOS",
                by: f,
                now: at,
            )
        }
        let thiefSaw = record.statements.keys.sorted()
        try record.remove(d.device, by: a, now: 4)
        #expect(record.unsettledBytes == 0)
        // D's backdated removal of F verifies (D was admitted in its past) and falls; it is kept,
        // since a later removal could put it on a ring.
        let backdated = try forger.remove(f.device, by: d, seen: thiefSaw)
        try record.merge(record.carrying(record.statements.values.filter { thiefSaw.contains($0.id) } + [backdated]))
        #expect(record.statements[backdated.id] != nil)
        #expect(try record.resolve().verified.contains(backdated.id))
        #expect(record.unsettledBytes == backdated.size)
    }

    @Test
    func `Copies of a removal on a ring with the removal of their signer never stop a member signing`() throws {
        var mix = Mix(state: 65)
        let f = mix.identity(), r = mix.identity(), d = mix.identity(), g = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        for (index, device) in [r, d, g].enumerated() {
            try record.admit(
                device.device,
                person: forger.owner,
                signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation,
                name: "",
                platform: "iOS",
                by: f,
                now: Int64(2 + index),
            )
        }
        let thiefSaw = record.statements.keys.sorted()
        var onG = record
        try record.remove(d.device, by: r, now: 6)
        // The relay hands G D's flood first, while D is still active there.
        let copies = try (0 ..< 80).map { try forger.remove(r.device, by: d, seen: thiefSaw, at: Int64(100 + $0)) }
        try onG.merge(onG.carrying(Array(onG.statements.values) + copies))
        onG.merge(record)
        let resolved = try onG.resolve()
        #expect(resolved.members[d.device]?.removed == true)
        #expect(resolved.members[r.device]?.removed == true)
        #expect(copies.allSatisfy { resolved.standing.contains($0.id) })
        #expect(resolved.frontier.count < SyncMembershipRecord.maxSeenCount)
        let newcomer = mix.identity()
        try onG.admit(
            newcomer.device,
            person: forger.owner,
            signingKey: newcomer.signingKey.publicKey.rawRepresentation,
            agreementKey: newcomer.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: g,
            now: 7,
        )
        try onG.remove(f.device, by: g, now: 8)
        #expect(try onG.resolve().isActive(newcomer.device))
    }

    @Test
    func `A member's flood of concurrent statements leaves others signing with at most 64 ids`() throws {
        var mix = Mix(state: 66)
        let f = mix.identity(), b = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.admit(
            b.device,
            person: forger.owner,
            signingKey: b.signingKey.publicKey.rawRepresentation,
            agreementKey: b.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: f,
            now: 2,
        )
        let base = record.statements.keys.sorted()
        for index in 0 ..< 90 {
            let statement = try forger.remove(SyncDeviceID(mix.uuid()), by: b, seen: base, at: Int64(10 + index))
            let stored = record.insert(statement)
            #expect(stored)
        }
        try record.merge(record.carrying(Array(record.statements.values)))
        #expect(try record.resolve().heads.count > SyncMembershipRecord.maxSeenCount)
        let newcomer = mix.identity()
        try record.admit(
            newcomer.device,
            person: forger.owner,
            signingKey: newcomer.signingKey.publicKey.rawRepresentation,
            agreementKey: newcomer.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: f,
            now: 3,
        )
        try record.remove(b.device, by: f, now: 4)
        let resolved = try record.resolve()
        #expect(resolved.isActive(newcomer.device))
        #expect(!resolved.isActive(b.device))
    }

    @Test
    func `A backdated admission of a joining device's id under another key shadows nothing`() throws {
        var mix = Mix(state: 0xD)
        let f = mix.identity(), a = mix.identity(), d = mix.identity(), x = mix.identity(), impostor = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        for (device, at) in [(a, Int64(2)), (d, 3)] {
            try record.admit(
                device.device,
                person: forger.owner,
                signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation,
                name: "",
                platform: "iOS",
                by: f,
                now: at,
            )
        }
        let thiefSaw = record.statements.keys.sorted()
        try record.remove(d.device, by: a, now: 4)
        // D learns X's id from the join and admits it under its own key, then cites that from a
        // removal the record keeps.
        let shadow = try forger.admit(
            x,
            signer: d.device,
            key: d.signingKey,
            seen: thiefSaw,
            signingKey: impostor.signingKey.publicKey.rawRepresentation,
        )
        let kept = try forger.remove(f.device, by: d, seen: [shadow.id])
        try record.merge(record.carrying(record.statements.values.filter { thiefSaw.contains($0.id) } + [shadow, kept]))
        #expect(record.statements[shadow.id] != nil)

        try record.admit(
            x.device,
            person: forger.owner,
            signingKey: x.signingKey.publicKey.rawRepresentation,
            agreementKey: x.agreementKey.publicKey.rawRepresentation,
            name: "X",
            platform: "iOS",
            by: a,
            now: 5,
        )
        #expect(try record.resolve().isActive(x.device))
        // X signs with its own key, and that counts.
        let y = mix.identity()
        try record.admit(
            y.device,
            person: forger.owner,
            signingKey: y.signingKey.publicKey.rawRepresentation,
            agreementKey: y.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: x,
            now: 6,
        )
        #expect(try record.resolve().isActive(y.device))
        // The impostor's key signs nothing that counts.
        let impostorX = SyncIdentity(device: x.device, signingKey: impostor.signingKey, agreementKey: impostor.agreementKey)
        let forged = try forger.remove(a.device, by: impostorX, seen: record.resolve().frontier)
        try record.merge(record.carrying(Array(record.statements.values) + [forged]))
        #expect(try record.resolve().isActive(a.device))
    }

    @Test
    func `An id two standing admissions name with different keys is taken by neither`() throws {
        var mix = Mix(state: 0xE)
        let f = mix.identity(), b = mix.identity(), x = mix.identity(), other = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.admit(
            b.device,
            person: forger.owner,
            signingKey: b.signingKey.publicKey.rawRepresentation,
            agreementKey: b.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: f,
            now: 2,
        )
        var onB = record
        try record.admit(
            x.device,
            person: forger.owner,
            signingKey: x.signingKey.publicKey.rawRepresentation,
            agreementKey: x.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: f,
            now: 3,
        )
        try onB.admit(
            x.device,
            person: forger.owner,
            signingKey: other.signingKey.publicKey.rawRepresentation,
            agreementKey: other.agreementKey.publicKey.rawRepresentation,
            name: "",
            platform: "iOS",
            by: b,
            now: 3,
        )
        record.merge(onB)
        onB.merge(record)
        #expect(try record.resolve() == onB.resolve())
        let member = try #require(record.resolve().members[x.device])
        #expect(member.removed)
        #expect(record.removal(of: x.device) == .init(remover: nil, mutual: false))
    }

    /// F founds with key K and admits D; H joins with K after; H removes D. D's backdated removal
    /// of itself, which has K's `found` in its past, would retire K under H's admission and take H
    /// out with D. A removal of its own signer counts for nothing, and the app never signs one.
    @Test
    func `A removed device's removal of itself retires no key`() throws {
        var mix = Mix(state: 190)
        let f = mix.identity(), d = mix.identity(), h = mix.identity()
        let key = mix.admissionKey()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.admit(
            d.device,
            person: forger.owner,
            signingKey: d.signingKey.publicKey.rawRepresentation,
            agreementKey: d.agreementKey.publicKey.rawRepresentation,
            name: "D",
            platform: "iOS",
            by: f,
            now: 2,
        )
        #expect(throws: SyncMembershipRecord.SignError.unknownDevice) { try record.remove(d.device, by: d, now: 3) }
        try record.admit(h, name: "H", platform: "iOS", with: key, now: 3)
        try record.remove(d.device, by: h, now: 4)
        let removal = try #require(record.resolve().standing.first { record.statements[$0]?.statement?.kind == .remove })

        let leaves = try forger.remove(d.device, by: d, seen: [#require(record.resolve().members[d.device]?.admission)])
        try record.merge(record.carrying(Array(record.statements.values) + [leaves]))
        let resolved = try record.resolve()
        #expect(resolved.standing.contains(removal))
        #expect(!resolved.standing.contains(leaves.id))
        #expect(resolved.isActive(h.device))
        #expect(!resolved.isActive(d.device))
    }

    /// F admits H and D; H removes D and then admits X; D's backdated removal of H puts the two
    /// on a ring. X's admission, which D's removal had not seen, falls with H and is dropped with
    /// H's unsettled statements, so X's own record no longer names it: X is told it is out.
    @Test
    func `A device whose admission fell and was dropped is told it is out`() throws {
        var mix = Mix(state: 12)
        let f = mix.identity(), h = mix.identity(), d = mix.identity(), x = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        for (device, at) in [(h, Int64(2)), (d, 3)] {
            try record.admit(
                device.device,
                person: forger.owner,
                signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation,
                name: "",
                platform: "iOS",
                by: f,
                now: at,
            )
        }
        let thiefSaw = try record.resolve().frontier
        try record.remove(d.device, by: h, now: 4)
        try record.admit(
            x.device,
            person: forger.owner,
            signingKey: x.signingKey.publicKey.rawRepresentation,
            agreementKey: x.agreementKey.publicKey.rawRepresentation,
            name: "X",
            platform: "iOS",
            by: h,
            now: 5,
        )
        let root = FileManager.default.temporaryDirectory.appending(path: "piru-fallen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let members = SyncMembershipStore(stateDirectory: root)
        try members.save(record)
        #expect(SyncMembershipGossip.removal(of: x, journal: forger.journal, members: members) == nil)

        let ring = try forger.remove(h.device, by: d, seen: thiefSaw)
        let gossip = try record.carrying(Array(record.statements.values) + [ring])
        _ = try SyncMembershipGossip.take(.membership(gossip), journal: forger.journal, members: members, identity: x)
        let kept = try #require(try members.record(for: forger.journal))
        #expect(try kept.resolve().members[x.device] == nil)
        #expect(SyncMembershipGossip.removal(of: x, journal: forger.journal, members: members) == .init(remover: "", mutual: false))
    }

    // MARK: Linked people (rule 7)

    /// F shares with L, whose phone and tablet F admitted from L's own record; O joins after. The
    /// phone and tablet sign into F's record as devices that ignore the app's checks would: O's
    /// id under L with the phone's keys or O's copied, a removal of O, a removal of the tablet and
    /// a puppet of their own. None of it is stored, before or after F stops sharing, and O stays
    /// F's device and active.
    @Test(arguments: [false, true])
    func `A linked device never takes or evicts an owner device by naming its id`(copied: Bool) throws {
        var mix = Mix(state: copied ? 0xF1C : 0xF1)
        let f = mix.identity(), lPhone = mix.identity(), lTablet = mix.identity(), o = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        let key = mix.admissionKey()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        try record.admitLinked(lPhone, person: reader, by: f, now: 3)
        try record.admitLinked(lTablet, person: reader, by: f, now: 4)
        let phoneAdmission = try #require(record.resolve().members[lPhone.device]?.admission)
        let tabletAdmission = try #require(record.resolve().members[lTablet.device]?.admission)
        try record.admit(o, name: "O", platform: "iOS", with: key, now: 5)

        let stand = copied ? o : SyncIdentity(device: o.device, signingKey: lPhone.signingKey, agreementKey: lPhone.agreementKey)
        for stopped in [false, true] {
            if stopped {
                try record.stopSharing(with: reader, by: f, now: 6)
            }
            let frontier = try record.resolve().frontier
            let forged = try [
                forger.admit(stand, signer: lPhone.device, key: lPhone.signingKey, seen: [phoneAdmission], person: reader),
                forger.remove(o.device, by: lTablet, seen: frontier),
                forger.remove(lTablet.device, by: lPhone, seen: [phoneAdmission, tabletAdmission]),
                forger.admit(mix.identity(), signer: lPhone.device, key: lPhone.signingKey, seen: frontier, person: reader),
            ]
            let held = record.statements
            for statement in forged {
                let stored = record.insert(statement)
                #expect(!stored)
            }
            try record.merge(record.carrying(Array(held.values) + forged))
            #expect(record.statements == held)
            let resolved = try record.resolve()
            #expect(resolved.isActive(o.device))
            #expect(resolved.members[o.device]?.person == forger.owner)
            #expect(resolved.members[lTablet.device]?.removed == false)
            #expect(resolved.admissionKeys[key.publicKeys.signer] != nil)
        }
    }

    /// R7-1. A thief on L's phone churns L's own record: sixteen puppets at a time, named with the
    /// longest names and platforms whose every byte JSON escapes, admitted and then removed. F's
    /// three devices each follow their own copy of L's record and gossip only at the end. Each
    /// signs at most the admission cap, the linked statements stay within the bytes the protocol
    /// states, and every device of F still signs Stop Sharing.
    @Test
    func `R7-1 A churned record of the reader's never fills the sharer's, and Stop Sharing signs`() throws {
        var mix = Mix(state: 0xE71)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        let owners = [mix.identity(), mix.identity(), mix.identity()]
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: owners[0], name: "F", platform: "macOS", now: 1,
        )
        for (index, device) in owners.dropFirst().enumerated() {
            try record.admit(device, person: forger.owner, by: owners[0], now: Int64(2 + index))
        }
        try record.share(with: reader, scope: .everything, by: owners[0], now: 4)
        let lOwner = mix.uuid(), lPhone = mix.identity(), thief = mix.identity()
        var own = try SyncMembershipRecord.found(
            journal: mix.uuid(), person: lOwner, identity: lPhone, name: "Phone", platform: "iOS", now: 1,
        )
        try own.admit(thief, person: lOwner, by: lPhone, now: 2)
        SyncLinkedFollow.follow(reader, in: &record, own: [own], pins: [own.anchor], by: owners[0], now: 5)
        var replicas = Array(repeating: record, count: owners.count)
        let name = String(repeating: "\u{1}", count: SyncMembershipRecord.maxNameBytes)
        let platform = String(repeating: "\u{1}", count: SyncMembershipRecord.maxPlatformBytes)
        var clock: Int64 = 10
        for _ in 0 ..< 6 {
            let puppets = (0 ..< SyncMembershipRecord.maxLinkedDevices).map { _ in mix.identity() }
            for puppet in puppets {
                try own.admit(puppet, person: lOwner, name: name, platform: platform, by: thief, now: Int64.min / 2 + clock)
                clock += 1
            }
            for index in replicas.indices {
                SyncLinkedFollow.follow(reader, in: &replicas[index], own: [own], by: owners[index], now: clock)
            }
            for puppet in puppets {
                try own.remove(puppet.device, by: thief, now: clock)
                clock += 1
            }
            for index in replicas.indices {
                SyncLinkedFollow.follow(reader, in: &replicas[index], own: [own], by: owners[index], now: clock)
            }
        }
        for index in replicas.indices {
            for other in replicas.indices where other != index {
                replicas[index].merge(replicas[other])
            }
        }
        let merged = replicas[0]
        for owner in owners {
            let signed = merged.statements.values.filter { signed in
                guard let statement = signed.statement, statement.signer == owner.device else { return false }
                return (statement.kind == .admit && statement.person == reader) || statement.kind == .remove
            }
            let admissions = signed.count { $0.statement?.kind == .admit }
            let bytes = signed.reduce(0) { $0 + $1.size }
            #expect(admissions <= SyncMembershipRecord.maxLinkedAdmissions)
            #expect(bytes <= 64 * 1024, "\(admissions) admissions and \(signed.count - admissions) removals take \(bytes) bytes")
        }
        #expect(merged.settledBytes <= SyncLinkedFollow.removalCeiling)
        #expect(replicas.allSatisfy { $0.statements == merged.statements })
        for (index, owner) in owners.enumerated() {
            var stopping = merged
            try stopping.stopSharing(with: reader, by: owner, now: clock + Int64(index))
            #expect(try stopping.resolve().shares[reader]?.scope == nil)
        }
    }

    /// R7-2. L's phone, tablet and a third device X are in F's record. A thief on X removes the
    /// tablet in L's record, backdated, and admits puppets; F follows. The thief's statements in
    /// F's record are refused, so it evicts nothing there. The phone, which had not seen X's
    /// statements, removes X, which takes down X's removal of the tablet and the puppets, whose
    /// admissions fall. F follows: X and its puppets are out, the tablet is back, and every
    /// statement F signed is still in F's record.
    @Test
    func `R7-2 A thief on a reader's device evicts nothing, and the reader's removal of it takes effect`() throws {
        var mix = Mix(state: 0xE72)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid(), f = mix.identity()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1,
        )
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        let lOwner = mix.uuid(), phone = mix.identity(), tablet = mix.identity(), thief = mix.identity()
        var own = try SyncMembershipRecord.found(journal: mix.uuid(), person: lOwner, identity: phone, name: "", platform: "iOS", now: 1)
        try own.admit(tablet, person: lOwner, by: phone, now: 2)
        try own.admit(thief, person: lOwner, by: phone, now: 3)
        SyncLinkedFollow.follow(reader, in: &record, own: [own], pins: [own.anchor], by: f, now: 3)
        let phoneView = own

        var stolen = own
        try stolen.remove(tablet.device, by: thief, now: -1_000_000)
        let puppets = (0 ..< 3).map { _ in mix.identity() }
        for puppet in puppets {
            try stolen.admit(puppet, person: lOwner, by: thief, now: Int64.min / 2)
        }
        #expect(SyncLinkedFollow.follow(reader, in: &record, own: [stolen], by: f, now: 4))
        #expect(try !record.resolve().isActive(tablet.device))
        let thiefAdmission = try #require(record.resolve().members[thief.device]?.admission)
        let forged = try [
            forger.remove(phone.device, by: thief, seen: [thiefAdmission]),
            forger.remove(f.device, by: thief, seen: record.resolve().frontier),
            forger.admit(mix.identity(), signer: thief.device, key: thief.signingKey, seen: [thiefAdmission], person: reader),
        ]
        for statement in forged {
            let stored = record.insert(statement)
            #expect(!stored)
        }
        let signedByF = Set(record.statements.keys)

        var answer = phoneView
        try answer.remove(thief.device, by: phone, now: 5)
        answer.merge(stolen)
        #expect(try answer.resolve().isActive(tablet.device))
        let answered = try answer.resolve()
        for puppet in puppets where answered.isActive(puppet.device) {
            try answer.remove(puppet.device, by: phone, now: 6)
        }
        #expect(SyncLinkedFollow.follow(reader, in: &record, own: [answer], by: f, now: 7))
        let resolved = try record.resolve()
        let active = Set(resolved.active.filter { $0.person == reader }.map(\.device))
        #expect(active == [phone.device, tablet.device])
        #expect(signedByF.isSubset(of: Set(record.statements.keys)))
        #expect(!SyncLinkedFollow.follow(reader, in: &record, own: [answer], by: f, now: 8))
    }

    /// R7-3. F shares with L and Q, and admitted L's phone. Q's own record admits a device with
    /// the phone's id, under the phone's keys or its own; F follows Q, and Q's device signs a
    /// removal of the phone into F's record. The phone stays L's and active. Two of F's devices
    /// that admit the id concurrently, one for L and one for Q, leave it to the admission first
    /// by id on every replica, touch no other device, and sign nothing more.
    @Test(arguments: [false, true])
    func `R7-3 Another reader never claims or removes a reader's device`(copied: Bool) throws {
        var mix = Mix(state: copied ? 0xE73C : 0xE73)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let l = mix.uuid(), q = mix.uuid(), f = mix.identity(), m = mix.identity()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1,
        )
        try record.admit(m, person: forger.owner, by: f, now: 2)
        try record.share(with: l, scope: .everything, by: f, now: 3)
        try record.share(with: q, scope: .sessions, by: f, now: 4)
        let lPhone = mix.identity(), qPhone = mix.identity(), qPerson = mix.uuid()
        let lOwn = try SyncMembershipRecord.found(journal: mix.uuid(), person: mix.uuid(), identity: lPhone, name: "", platform: "iOS", now: 1)
        var qOwn = try SyncMembershipRecord.found(journal: mix.uuid(), person: qPerson, identity: qPhone, name: "", platform: "iOS", now: 1)
        let claim = copied ? lPhone : SyncIdentity(device: lPhone.device, signingKey: qPhone.signingKey, agreementKey: qPhone.agreementKey)
        try qOwn.admit(claim, person: qPerson, by: qPhone, now: 2)
        let before = record

        SyncLinkedFollow.follow(l, in: &record, own: [lOwn], pins: [lOwn.anchor], by: f, now: 5)
        SyncLinkedFollow.follow(q, in: &record, own: [qOwn], pins: [qOwn.anchor], by: m, now: 6)
        let qAdmission = try #require(record.resolve().members[qPhone.device]?.admission)
        #expect(try !record.insert(forger.remove(lPhone.device, by: qPhone, seen: [qAdmission])))
        let resolved = try record.resolve()
        #expect(resolved.isActive(lPhone.device))
        #expect(resolved.members[lPhone.device]?.person == l)
        #expect(resolved.isActive(qPhone.device))

        var onF = before, onM = before
        SyncLinkedFollow.follow(l, in: &onF, own: [lOwn], pins: [lOwn.anchor], by: f, now: 5)
        SyncLinkedFollow.follow(q, in: &onM, own: [qOwn], pins: [qOwn.anchor], by: m, now: 5)
        let forL = try #require(onF.resolve().members[lPhone.device]?.admission)
        let forQ = try #require(onM.resolve().members[lPhone.device]?.admission)
        var other = onM
        other.merge(onF)
        onF.merge(onM)
        let contested = try onF.resolve()
        #expect(try other.resolve().members == contested.members)
        #expect(contested.members[lPhone.device]?.person == (forL < forQ ? l : q))
        #expect(Set(contested.active.map(\.device)) == [f.device, m.device, lPhone.device, qPhone.device])
        #expect(!SyncLinkedFollow.follow(l, in: &onF, own: [lOwn], by: f, now: 7))
        #expect(!SyncLinkedFollow.follow(q, in: &onF, own: [qOwn], by: m, now: 7))
    }

    /// R7-4. L's phone and tablet are in F's record. A thief on L's third device admits twenty
    /// puppets in L's record, backdated to near the earliest clock there is. F follows: the phone
    /// and tablet stay, the puppets take only the free places under the cap, and L's new laptop
    /// waits. Once L removes the thief and its puppets, F follows: the puppets go and the laptop
    /// comes in. The phone and tablet are active throughout.
    @Test
    func `R7-4 A backdated puppet evicts no device of the reader's`() throws {
        var mix = Mix(state: 0xE74)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid(), f = mix.identity()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1,
        )
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        let lOwner = mix.uuid(), phone = mix.identity(), tablet = mix.identity(), thief = mix.identity()
        var own = try SyncMembershipRecord.found(journal: mix.uuid(), person: lOwner, identity: phone, name: "", platform: "iOS", now: 100)
        try own.admit(tablet, person: lOwner, by: phone, now: 101)
        try own.admit(thief, person: lOwner, by: phone, now: 102)
        SyncLinkedFollow.follow(reader, in: &record, own: [own], pins: [own.anchor], by: f, now: 3)
        let puppets = (0 ..< 20).map { _ in mix.identity() }
        for (index, puppet) in puppets.enumerated() {
            try own.admit(puppet, person: lOwner, by: thief, now: Int64.min + Int64(index))
        }
        let laptop = mix.identity()
        try own.admit(laptop, person: lOwner, by: phone, now: 103)
        SyncLinkedFollow.follow(reader, in: &record, own: [own], by: f, now: 4)
        var resolved = try record.resolve()
        #expect(resolved.isActive(phone.device) && resolved.isActive(tablet.device))
        #expect(resolved.active.count { $0.person == reader } == SyncMembershipRecord.maxLinkedDevices)
        #expect(!resolved.isActive(laptop.device))

        try own.remove(thief.device, by: phone, now: 104)
        let answered = try own.resolve()
        for puppet in puppets where answered.isActive(puppet.device) {
            try own.remove(puppet.device, by: phone, now: 105)
        }
        SyncLinkedFollow.follow(reader, in: &record, own: [own], by: f, now: 5)
        resolved = try record.resolve()
        #expect(Set(resolved.active.filter { $0.person == reader }.map(\.device)) == [phone.device, tablet.device, laptop.device])
    }

    /// R7-5. A signer's statements waiting on an absent predecessor past the cap are left out by
    /// id, so records built from the same statements, whatever order their dictionaries keep,
    /// hold the same ones.
    @Test
    func `R7-5 The cap on waiting statements keeps the same ones in any dictionary order`() throws {
        var mix = Mix(state: 0xE75)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let f = mix.identity(), a = mix.identity()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1,
        )
        try record.admit(a, person: forger.owner, by: f, now: 2)
        let absent = try forger.remove(SyncDeviceID(mix.uuid()), by: a, seen: record.resolve().frontier)
        let waiting = try (0 ..< 24).map { _ in try forger.remove(SyncDeviceID(mix.uuid()), by: a, seen: [absent.id]) }
        let all = Array(record.statements.values) + waiting
        var shuffled: [String: SignedSyncMembershipStatement] = [:]
        shuffled.reserveCapacity(4096)
        for statement in all.shuffled(using: &mix) {
            shuffled[statement.id] = statement
        }
        let one = try SyncMembershipRecord(journal: record.journal, anchor: record.anchor, statements: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }))
        let other = try SyncMembershipRecord(journal: record.journal, anchor: record.anchor, statements: shuffled)
        let kept = Set(waiting.map(\.id).sorted().prefix(SyncMembershipRecord.maxUnsettledPerSigner))
        #expect(Set(one.statements.keys) == Set(record.statements.keys).union(kept))
        #expect(one.statements == other.statements)
    }

    // MARK: Caps

    /// F founds with K; A and D join; H rekeys to K2, which D gets with the account. D, still a
    /// member, floods 80 concurrent heads that never saw the rekey. A's removal of D cites the
    /// rekey whatever the flood, so K2 retires and D's puppet admitted with K2 stays out.
    @Test
    func `A flood of heads never cuts a current key from a removal`() throws {
        var mix = Mix(state: 0xF2)
        let f = mix.identity(), a = mix.identity(), d = mix.identity(), puppet = mix.identity()
        let key = mix.admissionKey(), fresh = mix.admissionKey()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.admit(a.device, person: forger.owner, signingKey: a.signingKey.publicKey.rawRepresentation, agreementKey: a.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 2)
        try record.admit(d.device, person: forger.owner, signingKey: d.signingKey.publicKey.rawRepresentation, agreementKey: d.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 3)
        let thiefSaw = try record.resolve().frontier
        try record.rekey(to: fresh.publicKeys, by: f, now: 4)
        let rekey = try #require(record.statements.first { $0.value.statement?.kind == .rekey }?.key)
        for index in 0 ..< 80 {
            #expect(try record.insert(forger.remove(SyncDeviceID(mix.uuid()), by: d, seen: thiefSaw, at: Int64(100 + index))))
        }
        try record.merge(record.carrying(Array(record.statements.values)))
        #expect(try record.resolve().heads.count > SyncMembershipRecord.maxSeenCount)
        try record.remove(d.device, by: a, now: 200)
        #expect(try record.resolve().admissionKeys.isEmpty)

        let admitted = try forger.admit(puppet, signer: fresh.publicKeys.signer, key: fresh.signingKey, seen: [rekey])
        try record.merge(record.carrying(Array(record.statements.values) + [admitted]))
        #expect(try !record.resolve().isActive(puppet.device))
    }

    /// R removes D. D fills replica B's cap with removals of A that never count, then hands
    /// replica A a backdated removal of R, on a ring with R's removal of D. B takes it from A
    /// past the cap, so both put R out.
    @Test
    func `A removed device's full cap never splits replicas on a ring`() throws {
        var mix = Mix(state: 0xF3)
        let f = mix.identity(), a = mix.identity(), r = mix.identity(), d = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        for (index, device) in [a, r, d].enumerated() {
            try record.admit(device.device, person: forger.owner, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: Int64(2 + index))
        }
        let thiefSaw = try record.resolve().frontier
        let past = record.statements.values.filter { _ in true }
        try record.remove(d.device, by: r, now: 6)
        var onA = record, onB = record
        let junk = try (0 ..< 20).map { try forger.remove(a.device, by: d, seen: thiefSaw, at: Int64(10 + $0)) }
        try onB.merge(onB.carrying(Array(past) + junk))
        #expect(onB.statements.count < record.statements.count + junk.count)
        let ring = try forger.remove(r.device, by: d, seen: thiefSaw, at: 50)
        try onA.merge(onA.carrying(Array(past) + [ring]))
        #expect(try !onA.resolve().isActive(r.device))
        onB.merge(onA)
        onA.merge(onB)
        #expect(try onA.resolve().members == onB.resolve().members)
        #expect(try !onB.resolve().isActive(r.device))
    }

    /// F shares with L; M and T are F's devices. On replica B, where T is still active, T signs a
    /// chain of rekeys past the held budget, and M stops sharing on B, citing them. Replica A
    /// holds F's removal of T and takes B's record: the stop reaches A, and gossip settles.
    @Test
    func `A stop behind a removed device's junk reaches a replica that removed it`() throws {
        var mix = Mix(state: 0xF5)
        let f = mix.identity(), m = mix.identity(), t = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        for (index, device) in [m, t].enumerated() {
            try record.admit(device.device, person: forger.owner, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: Int64(3 + index))
        }
        var onA = record, onB = record
        var junk: [SignedSyncMembershipStatement] = []
        var tip = try record.resolve().frontier
        var bytes = 0
        while bytes <= SyncMembershipRecord.maxHeldBytes + 8 * 1024 {
            let rekey = try forger.rekey(mix.admissionKey(), by: t, seen: tip)
            junk.append(rekey)
            bytes += rekey.size
            tip = [rekey.id]
        }
        try onB.merge(onB.carrying(Array(record.statements.values) + junk))
        #expect(junk.allSatisfy { onB.statements[$0.id] != nil })
        try onB.stopSharing(with: reader, by: m, now: 20)
        let stop = try #require(onB.statements.first { $0.value.statement?.kind == .stop }?.key)
        #expect(try #require(onB.statements[stop]?.statement).seen == tip)

        try onA.remove(t.device, by: f, now: 20)
        onA.merge(onB)
        #expect(onA.statements[stop] != nil)
        #expect(try onA.resolve().shares[reader]?.scope == nil)
        onB.merge(onA)
        onA.merge(onB)
        let settled = !onA.merge(onB)
        #expect(settled)
        #expect(try onA.resolve().members == onB.resolve().members)
        #expect(try onA.resolve().shares == onB.resolve().shares)
        #expect(try !onB.resolve().isActive(t.device))
    }

    /// Histories the fuzzer once failed on, replayed: a removed device's removal of itself (190),
    /// a frontier filled by a puppet's ring copies (124), a device admitted after the removal by a
    /// key-admitted device (160), a removal one replica's full cap refused that stands on another
    /// (9, 10, 22), or that waits on its signer's refused admission (19), and an honest removal
    /// citing flood heads a replica refused (173, 193).
    @Test(arguments: [9, 10, 19, 22, 124, 160, 173, 190, 193] as [UInt64])
    func `Fuzzer counterexamples stay fixed`(seed: UInt64) throws {
        try Self.fuzz(seed: seed)
    }

    // MARK: Fuzzer

    /// Random histories: honest devices admitted by device or by key, a device D among them,
    /// removed by an honest device H, and D signing backdated admissions, removals, rekeys and
    /// floods within what it held, delivered in random pieces and orders to three replicas,
    /// which then take the honest record and gossip with each other.
    /// 8 × 4 seeds, run off the main actor; a failure names its seed, which replays the same
    /// history. Hundreds more pass in an optimized build of the same function.
    @Test(arguments: 0 ..< 8)
    func `Random backdated attacks by a removed device never break the membership invariants`(batch: UInt64) throws {
        for seed in batch * 4 ..< (batch + 1) * 4 {
            try Self.fuzz(seed: seed)
        }
    }

    /// One history and its checks (the invariants in `Specs/sync-relay-protocol.md`, "Out of a
    /// journal" and the accepted limit):
    /// 1. every honest removal of D stands;
    /// 2. D and every device or key it made end inactive, and D removes an honest device only
    ///    when an honest remover of it goes too (a ring, or a conflict through a support or key);
    /// 3. replicas holding the same statements resolve the same, whatever the order;
    /// 4. every honest device still active can sign a statement;
    /// 5. every honest device that ends out is told so: a removal or a fallen admission explains
    ///    it, or the record admits it no more; a remover that ends out is out mutually;
    /// 6. replicas that D fed different parts of what it signed, which then gossip, resolve the
    ///    same members;
    /// 7. an honest member's statement that cites D's junk, signed where D was still active,
    ///    reaches every replica where that member is active.
    static func fuzz(seed: UInt64) throws {
        var mix = Mix(state: seed &* 0x2545_F491_4F6C_DD1D &+ 1)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let founder = mix.identity()
        var key = mix.admissionKey()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: founder, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        var honest = [founder]
        var clock: Int64 = 2

        func admitHonest(byKey: Bool) throws -> SyncIdentity {
            let device = mix.identity()
            let resolved = try record.resolve()
            let admitters = honest.filter { resolved.isActive($0.device) }
            if byKey, resolved.admissionKeys[key.publicKeys.signer] != nil {
                try record.admit(device, name: "", platform: "iOS", with: key, now: clock)
            } else if let admitter = admitters.randomElement(using: &mix) {
                try record.admit(
                    device.device,
                    person: forger.owner,
                    signingKey: device.signingKey.publicKey.rawRepresentation,
                    agreementKey: device.agreementKey.publicKey.rawRepresentation,
                    name: "",
                    platform: "iOS",
                    by: admitter,
                    now: clock,
                )
            }
            clock += 1
            return device
        }

        for _ in 0 ..< Int.random(in: 1 ... 3, using: &mix) {
            try honest.append(admitHonest(byKey: Bool.random(using: &mix)))
        }
        let thief = try admitHonest(byKey: Bool.random(using: &mix))
        for _ in 0 ..< Int.random(in: 0 ... 2, using: &mix) {
            try honest.append(admitHonest(byKey: Bool.random(using: &mix)))
        }
        let thiefSaw = Set(record.statements.keys)
        let thiefView = try record.resolve()
        let thiefKey = key
        // D holds the key when it is on the account; a device admitted by key always is.
        let thiefHoldsKey = thiefView.members[thief.device]?.addedBy.isAdmissionKey == true || Bool.random(using: &mix)
        // Some honest work D never sees, then the removal.
        for _ in 0 ..< Int.random(in: 0 ... 2, using: &mix) {
            try honest.append(admitHonest(byKey: Bool.random(using: &mix)))
        }
        // A rekey D gets with the account but never merges, and D's flood of concurrent heads
        // before its removal, past what a statement cites.
        var heldKeys: [(key: SyncAdmissionKey, introducer: String)] = []
        if Bool.random(using: &mix), let signer = honest.first(where: { (try? record.resolve().isActive($0.device)) == true }) {
            let fresh = mix.admissionKey()
            try record.rekey(to: fresh.publicKeys, by: signer, now: clock)
            clock += 1
            key = fresh
            if let introducer = try record.resolve().admissionKeys[fresh.publicKeys.signer]?.introducedBy {
                heldKeys.append((fresh, introducer))
            }
        }
        if Bool.random(using: &mix) {
            let tip = thiefView.frontier
            for copy in 0 ..< Int.random(in: 60 ... 80, using: &mix) {
                try record.insert(forger.remove(SyncDeviceID(mix.uuid()), by: thief, seen: tip, at: clock + Int64(copy)))
            }
            clock += 100
            try record.merge(record.carrying(Array(record.statements.values)))
        }
        let beforeRemoval = try record.resolve()
        let remover = try #require(honest.filter { beforeRemoval.isActive($0.device) }.randomElement(using: &mix))
        try record.remove(thief.device, by: remover, now: clock)
        clock += 1
        let removal = try #require(record.statements.first { _, signed in
            signed.statement.map { $0.kind == .remove && $0.device == thief.device && $0.signer == remover.device } == true
        }?.key)
        // Honest work after: a rekey, a device joining by the new key, one by device.
        let afterRemoval = try record.resolve()
        if Bool.random(using: &mix), let signer = honest.first(where: { afterRemoval.isActive($0.device) }) {
            key = mix.admissionKey()
            try record.rekey(to: key.publicKeys, by: signer, now: clock)
            clock += 1
            try honest.append(admitHonest(byKey: true))
        }
        if Bool.random(using: &mix) {
            try honest.append(admitHonest(byKey: false))
        }
        let honestStatements = record.statements.keys.sorted().compactMap { record.statements[$0] }
        let honestOnly = try record.resolve()

        // D's attack, within what it held and what it signs.
        var known = record.statements.filter { thiefSaw.contains($0.key) }
        var signers: [(identity: SyncIdentity, admission: String)] = []
        if let admission = thiefView.members[thief.device]?.admission {
            signers.append((thief, admission))
        }
        var keys: [(key: SyncAdmissionKey, introducer: String)] = []
        if thiefHoldsKey, let current = thiefView.admissionKeys[thiefKey.publicKeys.signer] {
            keys.append((thiefKey, current.introducedBy))
        }
        if thiefHoldsKey {
            for held in heldKeys {
                keys.append(held)
                if let introducer = record.statements[held.introducer] {
                    known[held.introducer] = introducer
                }
            }
        }
        var forged: [SignedSyncMembershipStatement] = []
        var made: [SyncDeviceID] = []
        let targets = thiefView.members.keys.sorted() + [remover.device]
        func seen(_ required: String) -> [String] {
            var ids: Set<String> = [required]
            for _ in 0 ..< Int.random(in: 0 ... 2, using: &mix) {
                if let id = known.keys.sorted().randomElement(using: &mix) { ids.insert(id) }
            }
            return ids.sorted()
        }
        for _ in 0 ..< Int.random(in: 2 ... 14, using: &mix) {
            guard let signer = signers.randomElement(using: &mix) else { break }
            var batch: [SignedSyncMembershipStatement] = []
            switch Int.random(in: 0 ..< 11, using: &mix) {
            case 0 ..< 4:
                let target = (targets + made).randomElement(using: &mix) ?? remover.device
                try batch.append(forger.remove(target, by: signer.identity, seen: seen(signer.admission), at: clock))
            case 4 ..< 6:
                let puppet = mix.identity()
                if let byKey = keys.randomElement(using: &mix), Bool.random(using: &mix) {
                    try batch.append(forger.admit(puppet, signer: byKey.key.publicKeys.signer, key: byKey.key.signingKey, seen: seen(byKey.introducer)))
                } else {
                    try batch.append(forger.admit(puppet, signer: signer.identity.device, key: signer.identity.signingKey, seen: seen(signer.admission)))
                }
                signers.append((puppet, batch[0].id))
                made.append(puppet.device)
            case 6:
                // An honest id under a key D holds.
                let victim = (honest.randomElement(using: &mix) ?? founder)
                let stand = SyncIdentity(device: victim.device, signingKey: mix.identity().signingKey, agreementKey: victim.agreementKey)
                try batch.append(forger.admit(stand, signer: signer.identity.device, key: signer.identity.signingKey, seen: seen(signer.admission)))
            case 8:
                // Removals that never count, enough to fill D's cap on whichever replica gets them.
                let victim = (honest.filter { $0.device != remover.device }.randomElement(using: &mix) ?? founder).device
                for copy in 0 ..< Int.random(in: 16 ... 20, using: &mix) {
                    try batch.append(forger.remove(victim, by: signer.identity, seen: seen(signer.admission), at: clock + Int64(copy)))
                }
            case 7:
                let fresh = mix.admissionKey()
                let rekey = try forger.rekey(fresh, by: signer.identity, seen: seen(signer.admission))
                batch.append(rekey)
                keys.append((fresh, rekey.id))
                made.append(fresh.publicKeys.signer)
            default:
                let tip = seen(signer.admission)
                for copy in 0 ..< Int.random(in: 10 ... 70, using: &mix) {
                    try batch.append(forger.remove(remover.device, by: signer.identity, seen: tip, at: clock + Int64(copy)))
                }
            }
            clock += 100
            for statement in batch {
                known[statement.id] = statement
                forged.append(statement)
            }
        }

        // Delivery: pieces, each a random handful with its past, in random orders.
        let all = honestStatements + forged
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func withPast(_ ids: [String]) -> [SignedSyncMembershipStatement] {
            var taken: Set<String> = []
            var stack = ids
            while let id = stack.popLast() {
                guard taken.insert(id).inserted, let statement = byID[id] else { continue }
                stack += statement.statement?.seen ?? []
            }
            return taken.sorted().compactMap { byID[$0] }
        }
        var replicas: [SyncMembershipRecord] = []
        for _ in 0 ..< 3 {
            var replica = try record.bare()
            // D picks what each replica gets of what it signed.
            let share = Double.random(in: 0.2 ... 1, using: &mix)
            let delivered = honestStatements + forged.filter { _ in Double.random(in: 0 ... 1, using: &mix) < share }
            let order = delivered.map(\.id).shuffled(using: &mix)
            var start = 0
            while start < order.count {
                let end = min(order.count, start + Int.random(in: 1 ... 12, using: &mix))
                try replica.merge(record.carrying(withPast(Array(order[start ..< end]))))
                start = end
            }
            // The honest devices' own record, as they gossip it.
            replica.merge(record)
            replicas.append(replica)
        }
        // From a replica that had not heard of D's removal: D's chain of rekeys past the held
        // budget, and an honest member's statement behind it. Drawn from its own generator, so
        // the rest of the history stays what the seed made it.
        var side = Mix(state: seed ^ 0x0B5C_0DE5)
        var behindJunk: (id: String, signer: SyncDeviceID)?
        if Bool.random(using: &side), let admission = thiefView.members[thief.device]?.admission,
           let member = honest.first(where: { thiefView.isActive($0.device) }),
           let memberAdmission = thiefView.members[member.device]?.admission {
            var chain: [SignedSyncMembershipStatement] = []
            var tip = [admission]
            var bytes = 0
            while bytes <= SyncMembershipRecord.maxHeldBytes + 8 * 1024 {
                let rekey = try forger.rekey(side.admissionKey(), by: thief, seen: tip)
                chain.append(rekey)
                bytes += rekey.size
                tip = [rekey.id]
            }
            let head = try forger.rekey(side.admissionKey(), by: member, seen: tip + [memberAdmission])
            let unaware = record.statements.filter { thiefSaw.contains($0.key) }.values
            try replicas[0].merge(record.carrying(Array(unaware) + chain + [head]))
            behindJunk = (head.id, member.device)
        }
        // Then the replicas gossip until none takes anything new from another.
        for _ in 0 ..< 6 {
            var changed = false
            for index in replicas.indices {
                for other in replicas.indices where other != index {
                    changed = replicas[index].merge(replicas[other]) || changed
                }
            }
            if !changed { break }
        }
        // 6.
        let members = try replicas.map { try $0.resolve().members }
        #expect(members.allSatisfy { $0 == members[0] }, "seed \(seed): replicas disagree after gossip")

        let honestDevices = honest.map(\.device).filter { honestOnly.isActive($0) }
        var outcomes: [Set<String>: SyncMembershipRecord.Resolved] = [:]
        for replica in replicas {
            let resolved = try replica.resolve()
            let context = Comment(rawValue: "seed \(seed)")
            // 1.
            #expect(resolved.standing.contains(removal), context)
            // 2.
            #expect(!resolved.isActive(thief.device), context)
            #expect(made.allSatisfy { !resolved.isActive($0) && resolved.admissionKeys[$0] == nil }, context)
            let lost = honestDevices.filter { !resolved.isActive($0) }
            if !lost.isEmpty {
                #expect(!resolved.isActive(remover.device), "seed \(seed): \(lost.count) honest out, remover still in")
            }
            // 7. A statement behind junk reaches every replica where its signer is active.
            if let behindJunk, resolved.isActive(behindJunk.signer) {
                #expect(replica.statements[behindJunk.id] != nil, "seed \(seed): a head behind junk never arrived")
            }
            // 3.
            let held = Set(replica.statements.keys)
            if let earlier = outcomes[held] {
                #expect(earlier == resolved, context)
            }
            outcomes[held] = resolved
            // 4.
            if let signer = honest.first(where: { resolved.isActive($0.device) }) {
                var copy = replica
                let newcomer = mix.identity()
                #expect(throws: Never.self, context) {
                    try copy.admit(
                        newcomer.device,
                        person: forger.owner,
                        signingKey: newcomer.signingKey.publicKey.rawRepresentation,
                        agreementKey: newcomer.agreementKey.publicKey.rawRepresentation,
                        name: "",
                        platform: "iOS",
                        by: signer,
                        now: clock,
                    )
                }
                #expect(try copy.resolve().isActive(newcomer.device), context)
            }
            // 5.
            // A device the record admits no more learns it from SyncMembershipGossip.removal.
            for device in lost {
                #expect(replica.removal(of: device) != nil || resolved.members[device] == nil, context)
            }
            if !resolved.isActive(remover.device) {
                #expect(replica.removal(of: remover.device)?.mutual == true, context)
            }
        }
    }

    /// Random histories against a linked person L: F's journal with two or three owner devices,
    /// admitted by device or by key, shared with L, each following L's own record. A thief X on
    /// one of L's devices signs into L's record whatever a device there may: puppets, some with
    /// the longest escaped names, backdated or citing only what it chooses, removals of L's other
    /// devices, admissions of F's device ids, and in half the histories churn past the caps. It
    /// signs into F's record too, and hands each of F's devices its own part of L's record. F's
    /// devices follow, gossip F's record and their copies of L's, and follow again. Then an honest
    /// device of L removes X and every device L does not know, and L's whole record reaches F.
    @Test(arguments: 0 ..< 8)
    func `Random attacks by a thief on a reader's device stay within the caps and end once the reader removes it`(
        batch: UInt64,
    ) throws {
        for seed in batch * 4 ..< (batch + 1) * 4 {
            try Self.fuzzLinked(seed: seed)
        }
    }

    /// One linked history and its checks:
    /// 1. F's replicas end holding the same statements and resolving the same members;
    /// 2. nothing X signs into F's record is stored, and every owner device stays active and F's,
    ///    with the same admission keys;
    /// 3. each of F's devices signs at most ``SyncMembershipRecord/maxLinkedAdmissions`` linked
    ///    admissions, and each still signs Stop Sharing;
    /// 4. X is out of F's record once L's removes it, and every device of L's active in F's
    ///    record is active in L's;
    /// 5. every device active in L's record is active in F's, unless a cap stops it or its id is
    ///    taken in F's record.
    static func fuzzLinked(seed: UInt64) throws {
        var mix = Mix(state: seed &* 0x9E37_79B9_7F4A_7C15 &+ 7)
        let context = Comment(rawValue: "linked seed \(seed)")
        var clock: Int64 = 2
        var world = try LinkedWorld(mix: &mix, clock: &clock)
        let honestOnly = try world.record.resolve()
        let thiefOwn = try #require(world.honestOwn.resolve().members[world.thief.device]?.admission)

        // X's attack on L's record.
        var stolen = world.honestOwn
        var signers = [world.thief]
        var puppets: [SyncIdentity] = []
        let escaped = String(repeating: "\u{1}", count: SyncMembershipRecord.maxNameBytes)
        let churn = Bool.random(using: &mix)
        for _ in 0 ..< Int.random(in: 3 ... (churn ? 70 : 14), using: &mix) {
            let signer = try #require(signers.randomElement(using: &mix))
            let at = Bool.random(using: &mix) ? Int64.random(in: Int64.min / 2 ... 0, using: &mix) : clock
            clock += 1
            switch Int.random(in: 0 ..< (churn ? 8 : 6), using: &mix) {
            case 0, 6:
                let puppet = mix.identity()
                try? stolen.admit(puppet, person: world.lOwner, name: Bool.random(using: &mix) ? escaped : "", by: signer, now: at)
                puppets.append(puppet)
                signers.append(puppet)
            case 1:
                // A puppet citing only X's admission.
                let puppet = mix.identity()
                _ = try stolen.insert(world.lForger.admit(puppet, signer: world.thief.device, key: world.thief.signingKey, seen: [thiefOwn], at: at))
                puppets.append(puppet)
            case 2:
                let victim = try #require(world.owners.randomElement(using: &mix))
                let stand = Bool.random(using: &mix) ? victim : SyncIdentity(device: victim.device, signingKey: signer.signingKey, agreementKey: signer.agreementKey)
                try? stolen.admit(stand, person: world.lOwner, by: signer, now: at)
            case 3, 7:
                let target = try #require((puppets + world.honest).randomElement(using: &mix))
                try? stolen.remove(target.device, by: signer, now: at)
            default:
                let index = Int.random(in: 0 ..< world.followers.count, using: &mix)
                try world.forge(into: index, mix: &mix)
            }
        }

        // Each of F's devices gets its own part of L's record and follows, in three rounds; in
        // a quarter of the histories one of them stops sharing on the way.
        let attack = stolen.statements.filter { world.honestOwn.statements[$0.key] == nil }
        let stopAt = Int.random(in: 0 ..< 36, using: &mix)
        var step = 0
        for _ in 0 ..< 3 {
            for index in world.followers.indices.shuffled(using: &mix) {
                if step == stopAt {
                    try world.replicas[index].stopSharing(with: world.reader, by: world.followers[index], now: clock)
                }
                step += 1
                let part = attack.keys.sorted().filter { _ in Int.random(in: 0 ..< 3, using: &mix) == 0 }
                try world.views[index].merge(stolen.carrying(Self.closed(part, in: stolen.statements) + world.honestStatements))
                world.follow(index, now: clock)
                clock += 1
                if Bool.random(using: &mix) {
                    let other = Int.random(in: 0 ..< world.followers.count, using: &mix)
                    world.replicas[index].merge(world.replicas[other])
                }
                if Bool.random(using: &mix) {
                    let other = Int.random(in: 0 ..< world.followers.count, using: &mix)
                    world.views[index].merge(world.views[other])
                }
            }
        }

        // L's honest answer: a device that saw what X signed, or one that saw none of it, removes
        // X, then an honest device still active removes every device L does not know.
        var final = world.honestOwn
        let sawIt = Bool.random(using: &mix) ? stolen : world.honestOwn
        if let answering = try world.honest.first(where: { try sawIt.resolve().isActive($0.device) }) {
            final = sawIt
            try final.remove(world.thief.device, by: answering, now: clock)
        } else {
            let answering = try #require(world.honest.randomElement(using: &mix))
            try final.remove(world.thief.device, by: answering, now: clock)
        }
        final.merge(stolen)
        clock += 1
        let known = Set(world.honest.map(\.device))
        if let cleaner = try world.honest.first(where: { try final.resolve().isActive($0.device) }) {
            for device in try final.resolve().ownerDevices where !known.contains(device.device) {
                try final.remove(device.device, by: cleaner, now: clock)
            }
        }
        let own = try final.resolve()
        #expect(!own.isActive(world.thief.device), context)

        // L's whole record reaches every device of F, which follow and gossip until settled.
        for index in world.views.indices {
            world.views[index].merge(final)
        }
        for _ in 0 ..< 8 {
            var changed = false
            for index in world.followers.indices {
                for other in world.followers.indices where other != index {
                    changed = world.replicas[index].merge(world.replicas[other]) || changed
                }
                changed = world.follow(index, now: clock) || changed
                clock += 1
            }
            if !changed { break }
        }

        // 1.
        let statements = world.replicas[0].statements
        #expect(world.replicas.allSatisfy { $0.statements == statements }, context)
        let resolved = try world.replicas[0].resolve()
        #expect(try world.replicas.allSatisfy { try $0.resolve().members == resolved.members }, context)
        // 2.
        #expect(world.forged.allSatisfy { statements[$0] == nil }, context)
        for owner in world.owners {
            #expect(resolved.isActive(owner.device), context)
            #expect(resolved.members[owner.device]?.person == world.owner, context)
        }
        #expect(Set(resolved.admissionKeys.keys) == Set(honestOnly.admissionKeys.keys), context)
        // 3.
        let shared = resolved.shares[world.reader]?.scope != nil
        for follower in world.followers {
            let admissions = statements.values.count { signed in
                signed.statement.map { $0.signer == follower.device && $0.kind == .admit && $0.person == world.reader } == true
            }
            #expect(admissions <= SyncMembershipRecord.maxLinkedAdmissions, context)
            var stopping = world.replicas[0]
            try stopping.stopSharing(with: world.reader, by: follower, now: clock)
            #expect(try stopping.resolve().shares[world.reader]?.scope == nil, context)
        }
        // 4.
        let linked = resolved.active.filter { $0.person == world.reader }
        if shared {
            #expect(!resolved.isActive(world.thief.device), context)
            #expect(linked.allSatisfy { own.isActive($0.device) && own.members[$0.device]?.person == own.owner }, context)
        } else {
            #expect(linked.allSatisfy { resolved.membership.devices[$0.device]?.retired == true }, context)
        }
        // 5.
        let capped = world.replicas[0].linkedAdmissionsSinceShare(of: world.reader) >= SyncMembershipRecord.maxLinkedAdmissions
            || linked.count >= SyncMembershipRecord.maxLinkedDevices
            || world.replicas[0].settledBytes > SyncLinkedFollow.admissionCeiling
        guard shared, !capped else { return }
        for device in own.ownerDevices where !resolved.isActive(device.device) {
            let taken = resolved.members[device.device].map {
                $0.person != world.reader || $0.signingKey != device.signingKey || $0.agreementKey != device.agreementKey
                    || ($0.removed && $0.removedBy == nil)
            } == true
            #expect(taken, context)
        }
    }

    /// `ids` and every statement of `statements` in their past.
    static func closed(_ ids: [String], in statements: [String: SignedSyncMembershipStatement]) -> [SignedSyncMembershipStatement] {
        var stack = ids
        var taken: Set<String> = []
        var result: [SignedSyncMembershipStatement] = []
        while let id = stack.popLast() {
            guard taken.insert(id).inserted, let statement = statements[id] else { continue }
            result.append(statement)
            stack += statement.statement?.seen ?? []
        }
        return result
    }

    // MARK: Helpers

    static func permutation<T>(_ index: Int, of items: [T]) -> [T] {
        var rest = items
        var result: [T] = []
        var index = index
        while !rest.isEmpty {
            let factorial = (1 ..< rest.count).reduce(1, *)
            result.append(rest.remove(at: (index / factorial) % rest.count))
            index %= factorial
        }
        return result
    }
}
