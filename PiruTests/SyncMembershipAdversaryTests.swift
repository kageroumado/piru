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

    /// Only the founding statement: a device that has heard nothing yet.
    func bare() throws -> Self {
        try Self(journal: journal, anchor: anchor, statements: statements.filter { $0.key == anchor })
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

    // MARK: Linked devices and caps

    /// F shares with L and admits L's phone; O joins after. L's phone names O's id under its own
    /// person, with its own keys or with O's copied, citing only its own admission, before and
    /// after F stops sharing; another of L's devices then removes "its" O. O stays F's device and
    /// active in every case.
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
        try record.admit(lPhone.device, person: reader, signingKey: lPhone.signingKey.publicKey.rawRepresentation, agreementKey: lPhone.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 3)
        try record.admit(lTablet.device, person: reader, signingKey: lTablet.signingKey.publicKey.rawRepresentation, agreementKey: lTablet.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 4)
        let phoneAdmission = try #require(record.resolve().members[lPhone.device]?.admission)
        let tabletAdmission = try #require(record.resolve().members[lTablet.device]?.admission)
        try record.admit(o, name: "O", platform: "iOS", with: key, now: 5)
        try record.stopSharing(with: reader, by: f, now: 6)

        let stand = copied ? o : SyncIdentity(device: o.device, signingKey: lPhone.signingKey, agreementKey: lPhone.agreementKey)
        let squat = try forger.admit(stand, signer: lPhone.device, key: lPhone.signingKey, seen: [phoneAdmission], person: reader)
        let evicts = try forger.remove(o.device, by: lTablet, seen: [squat.id, tabletAdmission])
        try record.merge(record.carrying(Array(record.statements.values) + [squat, evicts]))
        let resolved = try record.resolve()
        #expect(resolved.isActive(o.device))
        #expect(resolved.members[o.device]?.person == forger.owner)
        #expect(!resolved.standing.contains(squat.id))
        #expect(!resolved.standing.contains(evicts.id))
        #expect(resolved.admissionKeys[key.publicKeys.signer] != nil)
    }

    /// F shares with L and admits L's three devices. A thief on one of them removes the other
    /// two. Once L's own journal removes the thief, one of them answers with a removal that
    /// leaves out everything the thief signed: the thief is out, the answering device goes with
    /// it on a ring, and the third device is back. No removal of a linked device pauses joining.
    @Test
    func `A thief on a reader's device that removed the others is answered and stops reading`() throws {
        var mix = Mix(state: 0xF4)
        let f = mix.identity(), thief = mix.identity(), first = mix.identity(), second = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        let key = mix.admissionKey()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        for (index, device) in [thief, first, second].enumerated() {
            try record.admit(device.device, person: reader, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: Int64(3 + index))
        }
        try record.remove(first.device, by: thief, now: 10)
        try record.remove(second.device, by: thief, now: 11)
        #expect(try !record.resolve().isActive(first.device))
        #expect(throws: SyncMembershipRecord.SignError.notAMember) { try record.remove(thief.device, by: first, now: 12) }

        try record.remove(thief.device, by: first, now: 12, revoking: [thief.device])
        let resolved = try record.resolve()
        #expect(!resolved.isActive(thief.device))
        #expect(!resolved.isActive(first.device))
        #expect(resolved.isActive(second.device))
        #expect(resolved.admissionKeys[key.publicKeys.signer] != nil)
        #expect(!resolved.membership.recipients(besides: f.device).contains(thief.device))
    }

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

    /// F shares with L and admits L's phone. The phone sends one record admitting sixteen devices
    /// of its own, which sign rekeys, which rule 7 never lets count, until the record is full;
    /// one signs some under a second key it admitted itself with. F's merge drops every rekey,
    /// and F still signs, Stop Sharing included.
    @Test
    func `A linked person's puppets never fill the record`() throws {
        var mix = Mix(state: 0xF6)
        let f = mix.identity(), phone = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        try record.admit(phone.device, person: reader, signingKey: phone.signingKey.publicKey.rawRepresentation, agreementKey: phone.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 3)
        let phoneAdmission = try #require(record.resolve().members[phone.device]?.admission)
        var flood = Array(record.statements.values)
        var puppets: [(identity: SyncIdentity, admission: String)] = []
        for _ in 0 ..< SyncMembershipRecord.maxLinkedDevices {
            let puppet = mix.identity()
            let admitted = try forger.admit(puppet, signer: phone.device, key: phone.signingKey, seen: [phoneAdmission], person: reader)
            flood.append(admitted)
            puppets.append((puppet, admitted.id))
        }
        // One puppet admits itself under a second key and signs rekeys with that one.
        let second = mix.identity()
        let rekeyed = SyncIdentity(device: puppets[0].identity.device, signingKey: second.signingKey, agreementKey: second.agreementKey)
        let selfAdmission = try forger.admit(rekeyed, signer: rekeyed.device, key: puppets[0].identity.signingKey, seen: [puppets[0].admission], person: reader)
        let underSecond = try (0 ..< 4).map { _ in try forger.rekey(mix.admissionKey(), by: rekeyed, seen: [selfAdmission.id]) }
        flood += [selfAdmission] + underSecond
        var bytes = flood.reduce(0) { $0 + $1.size }
        var rekeys = underSecond.map(\.id)
        while true {
            let puppet = puppets[rekeys.count % puppets.count]
            let rekey = try forger.rekey(mix.admissionKey(), by: puppet.identity, seen: [puppet.admission])
            guard bytes + rekey.size <= SyncMembershipRecord.maxRecordBytes else { break }
            flood.append(rekey)
            rekeys.append(rekey.id)
            bytes += rekey.size
        }
        let incoming = try record.carrying(flood)
        #expect(incoming.statements.count == flood.count)

        var mine = record
        mine.mergeWithinLinkedBudgets(incoming)
        #expect(rekeys.allSatisfy { mine.statements[$0] == nil })
        #expect(try puppets.allSatisfy { try mine.resolve().isActive($0.identity.device) })
        try mine.stopSharing(with: reader, by: f, now: 50)
        #expect(try mine.resolve().shares[reader]?.scope == nil)
    }

    /// F shares with L and admits L's phone and tablet. A thief on the phone signs 33 statements
    /// rule 7 lets count: a removal of the tablet and 32 admissions of devices of its own. One
    /// replica gets the removal and 31 admissions, the other all 32 admissions, so each holds a
    /// full budget of its own. After gossip both keep the same 32, the first by clock and id,
    /// evicting what they held past them, and resolve the same members; F still signs.
    @Test
    func `Replicas fed different parts of a linked budget keep the same part`() throws {
        var mix = Mix(state: 0xF7)
        let f = mix.identity(), phone = mix.identity(), tablet = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        for (index, device) in [phone, tablet].enumerated() {
            try record.admit(device.device, person: reader, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: Int64(3 + index))
        }
        let honest = try record.resolve()
        let phoneAdmission = try #require(honest.members[phone.device]?.admission)
        let tabletAdmission = try #require(honest.members[tablet.device]?.admission)
        let removal = try forger.remove(tablet.device, by: phone, seen: [phoneAdmission, tabletAdmission])
        let admissions = try (0 ..< SyncMembershipRecord.maxLinkedBudget).map { _ in
            try forger.admit(mix.identity(), signer: phone.device, key: phone.signingKey, seen: [phoneAdmission], person: reader)
        }
        let flood = [removal] + admissions
        let first = Set(flood.map(\.id).sorted().prefix(SyncMembershipRecord.maxLinkedBudget))
        let held = Array(record.statements.values)

        var one = record, other = record
        try one.mergeWithinLinkedBudgets(record.carrying(held + [removal] + admissions.dropFirst()))
        try other.mergeWithinLinkedBudgets(record.carrying(held + admissions))
        #expect(one.statements[removal.id] != nil)
        one.mergeWithinLinkedBudgets(other)
        other.mergeWithinLinkedBudgets(one)
        let changed = one.mergeWithinLinkedBudgets(other)
        #expect(!changed)

        let floodIDs = Set(flood.map(\.id))
        #expect(Set(one.statements.keys).intersection(floodIDs) == first)
        #expect(Set(other.statements.keys).intersection(floodIDs) == first)
        let members = try one.resolve().members
        #expect(try other.resolve().members == members)
        #expect(members[tablet.device]?.removed == first.contains(removal.id))
        try one.stopSharing(with: reader, by: f, now: 50)
        #expect(try one.resolve().shares[reader]?.scope == nil)
    }

    /// F shares with L and admits L's phone, which admits L's tablet; the tablet admits the
    /// phone's id under the phone's own key, so two chains place the phone, one through the
    /// tablet, which the phone placed. Both flood. Every delivery order of the same statements
    /// leaves the same statements kept: no signer's budget depends on which walk reached it first.
    @Test
    func `A signer two admission chains place keeps the same statements in every delivery order`() throws {
        var mix = Mix(state: 0xF8)
        let f = mix.identity(), phone = mix.identity(), tablet = mix.identity()
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        var record = try SyncMembershipRecord.found(journal: forger.journal, person: forger.owner, identity: f, name: "F", platform: "macOS", now: 1)
        try record.share(with: reader, scope: .everything, by: f, now: 2)
        try record.admit(phone.device, person: reader, signingKey: phone.signingKey.publicKey.rawRepresentation, agreementKey: phone.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: f, now: 3)
        let phoneAdmission = try #require(record.resolve().members[phone.device]?.admission)
        let tabletAdmission = try forger.admit(tablet, signer: phone.device, key: phone.signingKey, seen: [phoneAdmission], at: 0, person: reader)
        let back = try forger.admit(phone, signer: tablet.device, key: tablet.signingKey, seen: [tabletAdmission.id], at: 0, person: reader)
        var flood = [tabletAdmission, back]
        for index in 0 ..< 40 {
            try flood.append(forger.remove(tablet.device, by: phone, seen: [back.id], at: Int64(1 + index % 7)))
            try flood.append(forger.admit(mix.identity(), signer: tablet.device, key: tablet.signingKey, seen: [back.id], at: Int64(index % 5), person: reader))
        }
        let held = Array(record.statements.values)

        var kept: [Set<String>] = []
        var members: [[SyncDeviceID: SyncMembershipRecord.Member]] = []
        for _ in 0 ..< 8 {
            var replica = try record.bare()
            var rest = flood.shuffled(using: &mix)
            while !rest.isEmpty {
                let piece = rest.prefix(Int.random(in: 1 ... 9, using: &mix))
                rest.removeFirst(piece.count)
                try replica.mergeWithinLinkedBudgets(record.carrying(held + flood.prefix(2) + piece))
            }
            kept.append(Set(replica.statements.keys))
            try members.append(replica.resolve().members)
        }
        #expect(kept.allSatisfy { $0 == kept[0] })
        #expect(members.allSatisfy { $0 == members[0] })
        #expect(kept[0].intersection(flood.map(\.id)).count <= 2 * SyncMembershipRecord.maxLinkedBudget + 2)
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

    /// Linked histories the fuzzer once failed on: a fallen removal by the answering device
    /// standing in its revoking past (29), a device admitted by a reader that goes out on a ring
    /// (35), and a puppet admitted by a puppet that removed the thief (53).
    @Test(arguments: [29, 35, 53] as [UInt64])
    func `Linked fuzzer counterexamples stay fixed`(seed: UInt64) throws {
        try Self.fuzzLinked(seed: seed)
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

    /// Random histories against a linked person's device: F's journal, with owner devices
    /// admitted by device or by key, shared with L, whose devices F admits; one of them, X, signs
    /// backdated admissions of owner ids (with its own keys or copied ones), removals of owner
    /// devices and of L's others, puppets that remove in turn, before and after F stops sharing,
    /// and in half the histories a flood past one budget, by X or a puppet. L's own journal then
    /// removes X and its puppets, and L's honest devices answer with revoking removals of every
    /// one of them from what they hold. X feeds each of three replicas its own part, and every
    /// merge goes through the linked budgets, as the app's does.
    @Test(arguments: 0 ..< 8)
    func `Random attacks by a linked device never touch the owner's devices and end its reading`(batch: UInt64) throws {
        for seed in batch * 4 ..< (batch + 1) * 4 {
            try Self.fuzzLinked(seed: seed)
        }
    }

    /// One linked history and its checks:
    /// 1. every owner device active without X's statements stays active and the owner's, and no
    ///    admission key X's statements touch retires;
    /// 2. once L's honest devices answer, X and its puppets are out, and an honest device of L
    ///    that is out went out on a ring, or was admitted by one that did before it saw the
    ///    thief's removal;
    /// 3. replicas X fed different parts, after gossip, keep the same part of the flood and
    ///    resolve the same members.
    static func fuzzLinked(seed: UInt64) throws {
        var mix = Mix(state: seed &* 0x9E37_79B9_7F4A_7C15 &+ 7)
        let forger = Forger(journal: mix.uuid(), owner: mix.uuid())
        let reader = mix.uuid()
        let founder = mix.identity()
        let key = mix.admissionKey()
        var record = try SyncMembershipRecord.found(
            journal: forger.journal, person: forger.owner, identity: founder, name: "F", platform: "macOS",
            admission: key.publicKeys, now: 1,
        )
        var clock: Int64 = 2
        var owners = [founder]
        func admitOwner() throws {
            let device = mix.identity()
            if Bool.random(using: &mix) {
                try record.admit(device, name: "", platform: "iOS", with: key, now: clock)
            } else {
                let admitter = try #require(owners.randomElement(using: &mix))
                try record.admit(device.device, person: forger.owner, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: admitter, now: clock)
            }
            owners.append(device)
            clock += 1
        }
        try admitOwner()
        try record.share(with: reader, scope: Bool.random(using: &mix) ? .everything : .sessions, by: founder, now: clock)
        clock += 1
        var readers: [SyncIdentity] = []
        for _ in 0 ..< Int.random(in: 2 ... 4, using: &mix) {
            let device = mix.identity()
            let admitter = try #require(owners.randomElement(using: &mix))
            try record.admit(device.device, person: reader, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: admitter, now: clock)
            readers.append(device)
            clock += 1
        }
        if Bool.random(using: &mix), let admitter = readers.first {
            let device = mix.identity()
            try record.admit(device.device, person: reader, signingKey: device.signingKey.publicKey.rawRepresentation, agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: admitter, now: clock)
            readers.append(device)
            clock += 1
        }
        let thief = try #require(readers.randomElement(using: &mix))
        let thiefView = try record.resolve()
        let thiefAdmission = try #require(thiefView.members[thief.device]?.admission)
        // Owner devices that join after X last merged, and maybe a stop.
        for _ in 0 ..< Int.random(in: 1 ... 2, using: &mix) {
            try admitOwner()
        }
        if Bool.random(using: &mix) {
            try record.stopSharing(with: reader, by: founder, now: clock)
            clock += 1
        }
        let honestStatements = record.statements.keys.sorted().compactMap { record.statements[$0] }
        let honestOnly = try record.resolve()

        // X's attack.
        var forged: [SignedSyncMembershipStatement] = []
        var signers: [(identity: SyncIdentity, admission: String)] = [(thief, thiefAdmission)]
        let ids = honestOnly.members.keys.sorted()
        for _ in 0 ..< Int.random(in: 3 ... 12, using: &mix) {
            let signer = try #require(signers.randomElement(using: &mix))
            let seen = Bool.random(using: &mix) ? [signer.admission] : Array(Set([signer.admission] + (honestOnly.frontier.randomElement(using: &mix).map { [$0] } ?? []))).sorted()
            switch Int.random(in: 0 ..< 5, using: &mix) {
            case 0:
                // An owner id under L, with copied keys or its own.
                let victim = try #require(owners.randomElement(using: &mix))
                let stand = Bool.random(using: &mix) ? victim : SyncIdentity(device: victim.device, signingKey: signer.identity.signingKey, agreementKey: signer.identity.agreementKey)
                try forged.append(forger.admit(stand, signer: signer.identity.device, key: signer.identity.signingKey, seen: seen, person: reader))
            case 1:
                let puppet = mix.identity()
                let admitted = try forger.admit(puppet, signer: signer.identity.device, key: signer.identity.signingKey, seen: seen, person: reader)
                forged.append(admitted)
                signers.append((puppet, admitted.id))
            default:
                let target = try #require(ids.randomElement(using: &mix))
                try forged.append(forger.remove(target, by: signer.identity, seen: seen, at: clock))
            }
            clock += 1
        }

        // A flood past one budget: X, or a puppet of its own, signs 33 to 44 statements rule 7
        // lets count (admissions of devices of its own, removals), and each replica gets its own
        // part of them. Drawn from its own generator.
        var spill = Mix(state: seed ^ 0xB0D6E7)
        var flood: [SignedSyncMembershipStatement] = []
        var floodPuppets: [SyncDeviceID] = []
        if Bool.random(using: &spill) {
            var flooder: (identity: SyncIdentity, admission: String) = (thief, thiefAdmission)
            if Bool.random(using: &spill) {
                let puppet = spill.identity()
                let admitted = try forger.admit(puppet, signer: thief.device, key: thief.signingKey, seen: [thiefAdmission], person: reader)
                flood.append(admitted)
                floodPuppets.append(puppet.device)
                flooder = (puppet, admitted.id)
            }
            for _ in 0 ..< Int.random(in: 33 ... 44, using: &spill) {
                let at = Int64.random(in: 0 ... 20, using: &spill)
                if Bool.random(using: &spill) {
                    let puppet = spill.identity()
                    try flood.append(forger.admit(puppet, signer: flooder.identity.device, key: flooder.identity.signingKey, seen: [flooder.admission], at: at, person: reader))
                    floodPuppets.append(puppet.device)
                } else {
                    let target = try #require(ids.randomElement(using: &spill))
                    try flood.append(forger.remove(target, by: flooder.identity, seen: [flooder.admission], at: at))
                }
            }
        }

        var replicas: [SyncMembershipRecord] = []
        for _ in 0 ..< 3 {
            var replica = try record.bare()
            let delivered = honestStatements + forged.filter { _ in Bool.random(using: &mix) }
            let byID = Dictionary(delivered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var start = 0
            let order = delivered.map(\.id).shuffled(using: &mix)
            while start < order.count {
                let end = min(order.count, start + Int.random(in: 1 ... 8, using: &mix))
                var piece: [SignedSyncMembershipStatement] = []
                var stack = Array(order[start ..< end])
                var taken: Set<String> = []
                while let id = stack.popLast() {
                    guard taken.insert(id).inserted, let statement = byID[id] else { continue }
                    piece.append(statement)
                    stack += statement.statement?.seen ?? []
                }
                try replica.mergeWithinLinkedBudgets(record.carrying(piece))
                start = end
            }
            let part = flood.filter { _ in Int.random(in: 0 ..< 10, using: &spill) < 7 }
            var next = 0
            while next < part.count {
                let end = min(part.count, next + Int.random(in: 1 ... 12, using: &spill))
                try replica.mergeWithinLinkedBudgets(record.carrying(honestStatements + part[next ..< end]))
                next = end
            }
            replica.mergeWithinLinkedBudgets(record)
            replicas.append(replica)
        }
        func gossip() {
            for _ in 0 ..< 6 {
                var changed = false
                for index in replicas.indices {
                    for other in replicas.indices where other != index {
                        changed = replicas[index].mergeWithinLinkedBudgets(replicas[other]) || changed
                    }
                }
                if !changed { break }
            }
        }
        gossip()
        // 3, for the flood: every replica keeps the same part of it, within two budgets.
        let floodIDs = Set(flood.map(\.id))
        let floodKept = replicas.map { Set($0.statements.keys).intersection(floodIDs) }
        #expect(floodKept.allSatisfy { $0 == floodKept[0] }, "linked seed \(seed): replicas keep different parts of the flood")
        #expect(floodKept[0].count <= 2 * SyncMembershipRecord.maxLinkedBudget, "linked seed \(seed): the flood passed its budgets")
        // A puppet flood: X admits sixteen devices of its own in one record, each signing rekeys
        // and admitting one more under the owner, which signs a rekey in turn. A merge through
        // the linked budgets take none of the rekeys. Drawn from its own generator.
        var side = Mix(state: seed ^ 0xF100D)
        if Bool.random(using: &side) {
            var flood = honestStatements
            var rekeys: [String] = []
            for _ in 0 ..< SyncMembershipRecord.maxLinkedDevices {
                let puppet = side.identity(), nested = side.identity()
                let admitted = try forger.admit(puppet, signer: thief.device, key: thief.signingKey, seen: [thiefAdmission], person: reader)
                let claimed = try forger.admit(nested, signer: puppet.device, key: puppet.signingKey, seen: [admitted.id])
                let made = try [
                    forger.rekey(side.admissionKey(), by: puppet, seen: [admitted.id]),
                    forger.rekey(side.admissionKey(), by: puppet, seen: [admitted.id]),
                    forger.rekey(side.admissionKey(), by: nested, seen: [claimed.id]),
                ]
                flood += [admitted, claimed] + made
                rekeys += made.map(\.id)
            }
            let incoming = try record.carrying(flood)
            for replica in replicas {
                var copy = replica
                copy.mergeWithinLinkedBudgets(incoming)
                #expect(rekeys.allSatisfy { copy.statements[$0] == nil }, "linked seed \(seed): a puppet's rekey went in")
            }
        }
        // L's journal removes X and never saw its puppets: L's honest devices answer, each
        // removing every one it still can, and what they sign goes round.
        let honestReaders = readers.filter { $0.device != thief.device }
        let outdated = signers.map(\.identity.device) + floodPuppets
        var view = replicas[0]
        for _ in 0 ..< 3 {
            for device in honestReaders {
                for target in outdated where (try? view.resolve().isActive(target)) == true {
                    _ = try? view.remove(target, by: device, now: clock, revoking: Set(outdated))
                    clock += 1
                }
            }
        }
        for index in replicas.indices {
            replicas[index].mergeWithinLinkedBudgets(view)
        }
        gossip()

        let context = Comment(rawValue: "linked seed \(seed)")
        let members = try replicas.map { try $0.resolve().members }
        // 3.
        #expect(members.allSatisfy { $0 == members[0] }, context)
        for replica in replicas {
            let resolved = try replica.resolve()
            // 1.
            for owner in owners where honestOnly.isActive(owner.device) {
                #expect(resolved.isActive(owner.device), context)
                #expect(resolved.members[owner.device]?.person == forger.owner, context)
            }
            #expect(Set(resolved.admissionKeys.keys) == Set(honestOnly.admissionKeys.keys), context)
            // 2. While shared, once answered: an honest device of L is out only on a ring, or
            // because the device that admitted it went out on one before having seen it.
            guard resolved.shares[reader]?.scope != nil, !honestReaders.isEmpty else { continue }
            #expect(!resolved.isActive(thief.device), context)
            #expect(outdated.allSatisfy { !resolved.isActive($0) }, context)
            for device in honestReaders where honestOnly.isActive(device.device) && !resolved.isActive(device.device) {
                let admitter = honestOnly.members[device.device]?.addedBy
                let outOnRing = { (id: SyncDeviceID?) in id.map { replica.removal(of: $0)?.mutual == true } == true }
                #expect(outOnRing(device.device) || outOnRing(admitter), context)
            }
        }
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
