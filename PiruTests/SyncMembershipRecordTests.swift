import CryptoKit
import Foundation
import Testing
@testable import Piru

private func makeIdentity() -> SyncIdentity {
    SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
}

private extension SyncMembershipRecord {
    mutating func admit(_ identity: SyncIdentity, by admitter: SyncIdentity, person: UUID, now: Int64) throws {
        try admit(
            identity.device, person: person, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
            by: admitter, now: now,
        )
    }

    /// Signs a statement directly, as a device that ignores the app's checks would, and offers
    /// it to the record. Answers whether the record stored it.
    @discardableResult
    mutating func forge(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, keys: SyncIdentity?, signer: SyncIdentity,
        seen: [String]? = nil, person: UUID = UUID(),
    ) throws -> Bool {
        try insert(forged(kind, about: device, keys: keys, signer: signer, seen: seen, person: person))
    }

    func forged(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, keys: SyncIdentity?, signer: SyncIdentity,
        seen: [String]? = nil, person: UUID = UUID(),
    ) throws -> SignedSyncMembershipStatement {
        let statement = SyncMembershipStatement(
            kind: kind, journal: journal, device: device, signer: signer.device,
            person: keys == nil ? nil : person, signingKey: keys?.signingKey.publicKey.rawRepresentation,
            agreementKey: keys?.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", at: 9,
            seen: seen ?? statements.keys.sorted(),
        )
        return try SignedSyncMembershipStatement.sign(statement, with: signer.signingKey)
    }

    func id(admitting device: SyncDeviceID) -> String? {
        statements.first { $0.value.statement?.kind == .admit && $0.value.statement?.device == device }?.key
    }
}

@Suite("Sync membership record")
struct SyncMembershipRecordTests {
    let owner = UUID()
    let journal = UUID()

    private func founded(by founder: SyncIdentity) throws -> SyncMembershipRecord {
        try SyncMembershipRecord.found(journal: journal, person: owner, identity: founder, name: "Mac", platform: "macOS", now: 1)
    }

    // MARK: Admission and removal

    @Test
    func `The founder is the first member, and admits others`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let resolved = try record.resolve()
        #expect(resolved.owner == owner)
        #expect(resolved.active.map(\.device) == [a.device, b.device])
        #expect(resolved.members[b.device]?.addedBy == a.device)
        #expect(resolved.membership.devices[b.device]?.signingKey == b.signingKey.publicKey.rawRepresentation)
    }

    @Test
    func `Statements from keys no admission names are refused`() throws {
        let a = makeIdentity(), stranger = makeIdentity(), victim = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        let stored1 = try record.forge(.admit, about: stranger.device, keys: stranger, signer: stranger)
        #expect(!stored1)
        let stored2 = try record.forge(.admit, about: victim.device, keys: victim, signer: stranger)
        #expect(!stored2)
        let stored3 = try record.forge(.found, about: a.device, keys: a, signer: a, seen: [])
        #expect(!stored3)
        try record.admit(b, by: a, person: owner, now: 2)
        let impostor = SyncIdentity(device: b.device, signingKey: Curve25519.Signing.PrivateKey(), agreementKey: b.agreementKey)
        let stored4 = try record.forge(.remove, about: a.device, keys: nil, signer: impostor)
        #expect(!stored4)
        #expect(try record.resolve().active.map(\.device) == [a.device, b.device])
        #expect(throws: SyncMembershipRecord.SignError.notAMember) {
            var copy = record
            try copy.admit(victim, by: stranger, person: owner, now: 3)
        }
    }

    @Test
    func `A removed device cannot re-admit itself, under its id or a new one`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let beforeRemoval = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)

        // B, removed, signs as though it never heard of its removal...
        let bAgain = SyncIdentity(device: SyncDeviceID(), signingKey: b.signingKey, agreementKey: b.agreementKey)
        try record.forge(.admit, about: bAgain.device, keys: bAgain, signer: b, seen: beforeRemoval)
        // ...and as though it had.
        let newKeys = makeIdentity()
        try record.forge(.admit, about: newKeys.device, keys: newKeys, signer: b)
        // A member re-admitting the removed id gets nothing back either.
        try record.forge(.admit, about: b.device, keys: b, signer: a)

        let resolved = try record.resolve()
        #expect(resolved.active.map(\.device) == [a.device])
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.membership.devices[b.device]?.retired == true)
        #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            var copy = record
            try copy.admit(b, by: a, person: owner, now: 4)
        }
    }

    @Test
    func `What a removed device admitted before its remover saw it stands; what it admitted after does not`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: b, person: owner, now: 3)
        let aSaw = record
        var bLater = record
        try bLater.admit(d, by: b, person: owner, now: 4)
        record = aSaw
        try record.remove(b.device, by: a, now: 5)
        record.merge(bLater)
        let resolved = try record.resolve()
        #expect(resolved.isActive(c.device))
        #expect(!resolved.isActive(b.device))
        #expect(resolved.members[d.device] == nil)
    }

    @Test
    func `A removed device cannot re-admit through a proxy it backdates`() throws {
        let a = makeIdentity(), b = makeIdentity(), x = makeIdentity(), y = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let bSaw = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)
        try record.forge(.admit, about: x.device, keys: x, signer: b, seen: bSaw, person: owner)
        let admitX = try #require(record.id(admitting: x.device))
        try record.forge(.admit, about: y.device, keys: y, signer: x, seen: bSaw + [admitX], person: owner)
        #expect(record.id(admitting: y.device) != nil)
        let resolved = try record.resolve()
        #expect(resolved.members[x.device] == nil)
        #expect(resolved.members[y.device] == nil)
        #expect(resolved.active.map(\.device) == [a.device])
    }

    @Test
    func `A removal wins over a concurrent re-admission of the same device`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        var onA = record, onC = record
        try onA.remove(b.device, by: a, now: 4)
        try onC.forge(.admit, about: b.device, keys: b, signer: c)
        onA.merge(onC)
        onC.merge(onA)
        #expect(try onA.resolve() == onC.resolve())
        #expect(try !onA.resolve().isActive(b.device))
    }

    @Test
    func `Any device can be removed by a member, the founder too`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.remove(a.device, by: b, now: 3)
        let resolved = try record.resolve()
        #expect(!resolved.isActive(a.device))
        #expect(resolved.active.map(\.device) == [b.device])
    }

    @Test
    func `Two devices that remove each other concurrently are both removed`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        var onB = record, onC = record
        try onB.remove(c.device, by: b, now: 4)
        try onC.remove(b.device, by: c, now: 4)
        onB.merge(onC)
        onC.merge(onB)
        #expect(try onB.resolve() == onC.resolve())
        let resolved = try onB.resolve()
        #expect(resolved.active.map(\.device) == [a.device])
        #expect(resolved.members[c.device]?.removedBy == b.device)
        #expect(resolved.members[b.device]?.removedBy == c.device)
    }

    @Test(arguments: 0 ..< 12)
    func `A stolen founder that removes everyone is out, takes only its remover with it, in any arrival order`(
        seed: UInt64,
    ) throws {
        // The founder, a stolen phone, removes every other device before it learns that the iPad
        // removed it.
        let thief = makeIdentity(), mac = makeIdentity(), pad = makeIdentity()
        var full = try founded(by: thief)
        try full.admit(mac, by: thief, person: owner, now: 2)
        try full.admit(pad, by: thief, person: owner, now: 3)
        var stolen = full
        try full.remove(thief.device, by: pad, now: 4)
        try stolen.remove(mac.device, by: thief, now: 5)
        try stolen.remove(pad.device, by: thief, now: 6)
        full.merge(stolen)
        #expect(full.statements.count == 6)

        var random = SeededRandom(seed: seed)
        var record = try SyncMembershipRecord(
            journal: journal, anchor: full.anchor, statements: [full.anchor: #require(full.statements[full.anchor])],
        )
        // A statement whose signer's admission has not arrived is refused; gossip brings it again.
        var arriving = full.statements.values.shuffled(using: &random)
        while !arriving.isEmpty {
            let count = arriving.count
            arriving.removeAll { record.statements[$0.id] != nil || record.insert($0) }
            try #require(arriving.count < count)
        }
        let resolved = try record.resolve()
        #expect(try resolved == full.resolve())
        #expect(resolved.members[thief.device]?.removed == true)
        #expect(resolved.members[pad.device]?.removed == true, "The device that removed the thief goes too")
        #expect(resolved.members[pad.device]?.removedBy == thief.device)
        #expect(resolved.active.map(\.device) == [mac.device], "The thief's removal of the Mac had not been seen by its own removal")
    }

    @Test
    func `With two devices, a mutual removal leaves none, and the remover can found again`() throws {
        let thief = makeIdentity(), phone = makeIdentity()
        var record = try founded(by: thief)
        try record.admit(phone, by: thief, person: owner, now: 2)
        var onPhone = record
        try onPhone.remove(thief.device, by: phone, now: 3)
        try record.remove(phone.device, by: thief, now: 3)
        record.merge(onPhone)
        let resolved = try record.resolve()
        #expect(resolved.active.isEmpty)
        #expect(resolved.members[phone.device]?.removedBy == thief.device)
        // The removed device takes a new identity and founds a journal of its own.
        let fresh = try SyncMembershipRecord.found(
            journal: UUID(), person: owner, identity: makeIdentity(), name: "Phone", platform: "iOS", now: 4,
        )
        #expect(try fresh.resolve().active.count == 1)
    }

    @Test(arguments: 0 ..< 6)
    func `A ring of three concurrent removals removes all three`(seed: UInt64) throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        for (index, device) in [b, c, d].enumerated() {
            try record.admit(device, by: a, person: owner, now: Int64(2 + index))
        }
        var onB = record, onC = record, onD = record
        try onB.remove(c.device, by: b, now: 5)
        try onC.remove(d.device, by: c, now: 5)
        try onD.remove(b.device, by: d, now: 5)
        var random = SeededRandom(seed: seed)
        var merged = record
        for branch in [onB, onC, onD].shuffled(using: &random) {
            merged.merge(branch)
        }
        #expect(try merged.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `A conflict through a support removes every device in it and no other`() throws {
        // A admits C, the thief, then B. B removes the thief; the thief removes A with a past from
        // before A admitted B, so its removal defeats B's admission and with it B's removal.
        let a = makeIdentity(), thief = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(c, by: a, person: owner, now: 2)
        try record.admit(thief, by: a, person: owner, now: 3)
        let thiefSaw = record.statements.keys.sorted()
        try record.admit(b, by: a, person: owner, now: 4)
        try record.remove(thief.device, by: b, now: 5)
        try record.forge(.remove, about: a.device, keys: nil, signer: thief, seen: thiefSaw)
        let resolved = try record.resolve()
        #expect(resolved.members[thief.device]?.removed == true)
        #expect(resolved.members[a.device]?.removed == true)
        #expect(resolved.members[b.device] == nil)
        #expect(resolved.isActive(c.device))
    }

    @Test
    func `A device holding a second admission gains nothing in a mutual removal`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        let plain = record
        // A second admission of C, by A, with the same keys and a past from before B's
        // admission, and a forged one signed by C itself.
        try record.forge(.admit, about: c.device, keys: c, signer: a, seen: [record.anchor], person: owner)
        try record.forge(.admit, about: c.device, keys: c, signer: c, person: owner)
        for var copy in [plain, record] {
            var onB = copy, onC = copy
            try onB.remove(c.device, by: b, now: 4)
            try onC.remove(b.device, by: c, now: 4)
            copy.merge(onB)
            copy.merge(onC)
            #expect(try copy.resolve().active.map(\.device) == [a.device])
        }
    }

    @Test
    func `A removal retires the admission key, and only a rekey by an active device names a new one`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        let first = SyncAdmissionKey.random()
        var record = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: a, name: "Mac", platform: "macOS", admission: first.publicKeys, now: 1,
        )
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        var onB = record
        try record.remove(c.device, by: a, now: 4)
        var resolved = try record.resolve()
        #expect(resolved.admissionKeys.isEmpty)
        #expect(resolved.retiredKeys == [first.publicKeys.signer])
        #expect(SyncSameAccount.isPaused(resolved))

        // B names a key before it learns A removed it: the removal had not seen the rekey, so it
        // does not count, and joining stays paused.
        try onB.rekey(to: SyncAdmissionKey.random().publicKeys, by: b, now: 5)
        try record.remove(b.device, by: a, now: 6)
        record.merge(onB)
        #expect(try record.resolve().admissionKeys.isEmpty)

        let second = SyncAdmissionKey.random()
        try record.rekey(to: second.publicKeys, by: a, now: 7)
        resolved = try record.resolve()
        #expect(Set(resolved.admissionKeys.keys) == [second.publicKeys.signer])
        #expect(!SyncSameAccount.isPaused(resolved))
        let d = makeIdentity()
        try record.admit(d, name: "", platform: "iOS", with: second, now: 8)
        #expect(try record.resolve().isActive(d.device))
    }

    @Test
    func `A removal notice carries the removal and its past, and nothing signed after it`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.remove(b.device, by: a, now: 3)
        try record.admit(c, by: a, person: owner, now: 4)
        let notice = try #require(record.removalNotice(of: b.device, by: a.device))
        #expect(notice.statements.count == 3)
        #expect(notice.id(admitting: c.device) == nil)
        #expect(try !notice.resolve().isActive(b.device))
        #expect(record.removalNotice(of: c.device, by: a.device) == nil)
    }

    @Test
    func `A removed device's backdated removals of others do not count`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        try record.admit(d, by: a, person: owner, now: 4)
        let bSaw = record
        try record.remove(b.device, by: a, now: 5)
        try record.remove(d.device, by: c, now: 6)
        var onB = bSaw
        try onB.remove(c.device, by: b, now: 7)
        try onB.remove(a.device, by: b, now: 8)
        record.merge(onB)

        let resolved = try record.resolve()
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.members[d.device]?.removed == true, "C's own removal of D still counts")
        // B's backdated removal of A and A's removal of B remove each other: both stand. Its
        // removal of C, which A's removal had not seen, falls.
        #expect(resolved.members[a.device]?.removedBy == b.device)
        #expect(resolved.active.map(\.device) == [c.device])
    }

    @Test
    func `A removed device gains nothing through a proxy it backdates`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), x = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        let bSaw = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 4)
        try record.forge(.admit, about: x.device, keys: x, signer: b, seen: bSaw, person: owner)
        let admitX = try #require(record.id(admitting: x.device))
        for target in [a.device, c.device] {
            try record.forge(.remove, about: target, keys: nil, signer: x, seen: bSaw + [admitX])
        }
        // X's removal of A had not seen A's removal of B, and A's removal of B defeats B's
        // admission of X: a conflict through a support, so both removals stand. A goes, as it
        // would had B backdated a removal of A itself; X is never admitted, and C stays.
        let resolved = try record.resolve()
        #expect(resolved.members[x.device] == nil)
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.active.map(\.device) == [c.device])
    }

    @Test
    func `A removal concurrent with an unrelated admission counts, and so does the admission`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        var onA = record, onC = record
        try onA.remove(b.device, by: a, now: 4)
        try onC.admit(d, by: c, person: owner, now: 4)
        onA.merge(onC)
        onC.merge(onA)
        #expect(try onA.resolve() == onC.resolve())
        let resolved = try onA.resolve()
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.active.map(\.device) == [a.device, c.device, d.device])
    }

    @Test
    func `A stolen device removed by its owner takes only its remover with it`() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "piru-stolen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["Mac", "iPad", "Phone"]
        let devices = names.map { name in
            (name: name, identity: makeIdentity(), members: SyncMembershipStore(stateDirectory: root.appending(path: name)))
        }
        let (mac, pad, phone) = (devices[0], devices[1], devices[2])
        var record = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: mac.identity, name: mac.name, platform: "macOS", now: 1,
        )
        try record.admit(pad.identity, by: mac.identity, person: owner, now: 2)
        try record.admit(phone.identity, by: mac.identity, person: owner, now: 3)
        for device in devices {
            try device.members.save(record)
        }

        // The owner removes the phone on the iPad, and the iPad's record reaches the Mac.
        let removing = try pad.members.remove(phone.identity.device, journal: journal, by: pad.identity, now: 4)
        _ = try SyncMembershipGossip.take(.membership(removing), journal: journal, members: mac.members, identity: mac.identity)

        // The thief, who never took the removal in, removes every other device and sends that out.
        var stolen = try #require(try phone.members.record(for: journal))
        for victim in [mac, pad] {
            try stolen.remove(victim.identity.device, by: phone.identity, now: 5)
        }
        // The two removals of each other both stand: the iPad is out with the phone, and resets.
        // The phone's removal of the Mac falls, since the iPad's removal of it had not seen it.
        for victim in [mac, pad] {
            _ = try SyncMembershipGossip.take(.membership(stolen), journal: journal, members: victim.members, identity: victim.identity)
            let resolved = try #require(try victim.members.record(for: journal)).resolve()
            #expect(resolved.active.map(\.device) == [mac.identity.device])
        }
        #expect(SyncMembershipGossip.removal(of: mac.identity, journal: journal, members: mac.members) == nil)
        #expect(SyncMembershipGossip.removal(of: pad.identity, journal: journal, members: pad.members) == .init(remover: "", mutual: true))

        // The phone learns it is out once a record holding the removal reaches it.
        _ = try SyncMembershipGossip.take(.membership(removing), journal: journal, members: phone.members, identity: phone.identity)
        #expect(SyncMembershipGossip.removal(of: phone.identity, journal: journal, members: phone.members) != nil)
        let onPhone = try #require(try phone.members.record(for: journal)).resolve()
        #expect(onPhone.members[phone.identity.device]?.removedBy == pad.identity.device)
    }

    @Test
    func `A statement that saw an admission later left out still counts`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        var onB = record
        try onB.admit(c, by: b, person: owner, now: 3)
        try record.remove(b.device, by: a, now: 4)
        record.merge(onB)
        #expect(try record.resolve().members[c.device] == nil)
        try record.admit(d, by: a, person: owner, now: 5)
        #expect(try record.resolve().isActive(d.device))
    }

    // MARK: Causal order

    @Test
    func `A statement waits until everything it saw has arrived`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var full = try founded(by: a)
        try full.admit(b, by: a, person: owner, now: 2)
        let admitB = try #require(full.id(admitting: b.device))
        try full.admit(c, by: a, person: owner, now: 3)
        let admitC = try #require(full.id(admitting: c.device))

        var partial = try founded(by: a)
        let stored5 = try partial.insert(#require(full.statements[admitC]))
        #expect(stored5)
        #expect(try partial.resolve().active.map(\.device) == [a.device])
        let stored6 = try partial.insert(#require(full.statements[admitB]))
        #expect(stored6)
        #expect(try Set(partial.resolve().active.map(\.device)) == [a.device, b.device, c.device])
    }

    @Test
    func `A statement citing a predecessor that does not exist never takes effect`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.forge(.admit, about: b.device, keys: b, signer: a, seen: record.statements.keys.sorted() + ["fabricated"])
        #expect(try record.resolve().members[b.device] == nil)
    }

    @Test
    func `Seen names the frontier, and a statement has seen everything below it`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let admitB = try #require(record.id(admitting: b.device))
        try record.admit(c, by: a, person: owner, now: 3)
        let admitC = try #require(record.id(admitting: c.device))
        #expect(record.statements[admitC]?.statement?.seen == [admitB])

        // A removal naming only C's admission has seen B's admission too, so it counts.
        try record.forge(.remove, about: b.device, keys: nil, signer: a, seen: [admitC])
        #expect(try record.resolve().members[b.device]?.removed == true)
        // A seen list that also names what is already below is taken, with the same past.
        try record.forge(.admit, about: d.device, keys: d, signer: a, seen: [record.anchor, admitB, admitC], person: owner)
        #expect(try record.resolve().isActive(d.device))
        let frontier = try record.resolve().frontier
        try record.forge(.remove, about: c.device, keys: nil, signer: a, seen: frontier)
        let removal = try #require(record.statements.values.compactMap(\.statement).first { $0.kind == .remove && $0.device == c.device })
        #expect(removal.seen.count == 2, "The frontier: B's removal and D's admission, each unseen by the other")
    }

    @Test
    func `Concurrent branches merged give a frontier of one id per branch`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        var onB = record
        try onB.admit(c, by: b, person: owner, now: 3)
        try record.admit(d, by: a, person: owner, now: 3)
        record.merge(onB)
        let frontier = try record.resolve().frontier
        #expect(try Set(frontier) == [#require(record.id(admitting: c.device)), #require(record.id(admitting: d.device))])
        try record.remove(c.device, by: a, now: 4)
        let removal = try #require(record.statements.values.compactMap(\.statement).first { $0.kind == .remove })
        #expect(removal.seen == frontier)
        // Every statement any producer signed lists its frontier, never its whole past.
        #expect(record.statements.values.compactMap(\.statement).allSatisfy { $0.seen.count <= 2 })
    }

    @Test
    func `A statement with more seen ids than the cap is refused`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        let wide = [record.anchor] + (0 ..< SyncMembershipRecord.maxSeenCount).map { "missing-\($0)" }
        let stored = try record.forge(.admit, about: b.device, keys: b, signer: a, seen: wide, person: owner)
        #expect(!stored)
    }

    @Test(arguments: 0 ..< 40)
    func `Every arrival order of the same records resolves the same members`(seed: UInt64) throws {
        let devices = (0 ..< 6).map { _ in makeIdentity() }
        let (a, b, c, d, e, f) = (devices[0], devices[1], devices[2], devices[3], devices[4], devices[5])
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        // Concurrent branches: B admits D and E; B and C remove each other; A removes D, then B;
        // the removed B backdates an admission of F.
        var onB = record, onC = record, onA = record
        try onB.admit(d, by: b, person: owner, now: 4)
        onA.merge(onB)
        let bBefore = onB.statements.keys.sorted()
        try onB.admit(e, by: b, person: owner, now: 5)
        try onB.remove(c.device, by: b, now: 6)
        try onC.remove(b.device, by: c, now: 6)
        try onA.remove(d.device, by: a, now: 7)
        try onA.remove(b.device, by: a, now: 8)
        var full = record
        for branch in [onA, onB, onC] {
            full.merge(branch)
        }
        try full.forge(.admit, about: f.device, keys: f, signer: b, seen: bBefore, person: owner)
        // A merge drops what the removed B signed that cannot count, so every device that merges
        // ends on the statements a merge of the whole record keeps.
        var settled = try founded(by: a)
        settled.merge(full)
        let expected = try settled.resolve()

        // Devices hand each other partial records in any order, single statements and whole
        // records alike, and every device ends on the same members once it has all of them.
        var random = SeededRandom(seed: seed)
        let shuffled = full.statements.values.shuffled(using: &random)
        var piecemeal = try founded(by: a)
        for statement in shuffled {
            piecemeal.insert(statement)
            _ = try piecemeal.resolve()
        }
        let half = shuffled.count / 2
        var left = try founded(by: a), right = try founded(by: a)
        for statement in shuffled[..<half] {
            left.insert(statement)
        }
        for statement in shuffled[half...] {
            right.insert(statement)
        }
        let pieces = [piecemeal, left, right, full].shuffled(using: &random)
        var gathered = try founded(by: a)
        for piece in pieces {
            gathered.merge(piece)
        }
        var reversed = try founded(by: a)
        for piece in pieces.reversed() {
            reversed.merge(piece)
        }
        // Every device keeps the same statements, not only the same members.
        #expect(Set(gathered.statements.keys) == Set(settled.statements.keys))
        #expect(Set(reversed.statements.keys) == Set(settled.statements.keys))
        #expect(try gathered.resolve() == expected)
        #expect(try reversed.resolve() == expected)
        #expect(expected.members[f.device] == nil)
        // A's removal of B stands, so B's concurrent removal of C and admission of E do not.
        #expect(expected.active.map(\.device) == [a.device, c.device])
    }

    @Test
    func `A causal chain ten thousand deep grounds without recursion`() async {
        let anchor = "anchor"
        // Each link names only the one below it, as an honest frontier does: the walk goes all
        // the way down, so recursion would take one frame per link on the pool's stack.
        let deep = await Task.detached {
            var seen: [String: Set<String>] = ["0": [anchor]]
            for link in 1 ..< 10000 {
                seen["\(link)"] = ["\(link - 1)"]
            }
            return SyncMembershipRecord.grounded(seen, anchor: anchor)
        }.value
        #expect(deep.count == 10001)

        // A chain whose lowest link names a statement that is not there grounds nowhere, and
        // neither does a cycle.
        let broken = await Task.detached {
            var seen: [String: Set<String>] = ["0": ["missing"], "x": ["y"], "y": ["x"]]
            for link in 1 ..< 10000 {
                seen["\(link)"] = ["\(link - 1)"]
            }
            return SyncMembershipRecord.grounded(seen, anchor: anchor)
        }.value
        #expect(broken == [anchor])
    }

    // MARK: Storage

    @Test
    func `A record travels as JSON and resolves the same on arrival`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.remove(b.device, by: a, now: 3)
        let decoded = try JSONDecoder().decode(SyncMembershipRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)
        #expect(try decoded.resolve() == record.resolve())
    }

    @Test
    func `A record whose anchor is missing or forged does not resolve`() throws {
        let a = makeIdentity(), b = makeIdentity()
        let record = try founded(by: a)
        let other = try SyncMembershipRecord.found(journal: journal, person: owner, identity: b, name: "", platform: "", now: 1)
        let swapped = try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: other.statements)
        #expect(throws: SyncMembershipRecord.ResolveError.noAnchor) { try swapped.resolve() }
        var merged = record
        let changed = merged.merge(other)
        #expect(!changed)
    }

    @Test
    func `Statements for another journal or with no anchor in their past are refused`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        var other = try SyncMembershipRecord.found(journal: UUID(), person: owner, identity: a, name: "", platform: "", now: 1)
        try other.admit(b, by: a, person: owner, now: 2)
        for statement in other.statements.values {
            let taken = record.insert(statement)
            #expect(!taken)
        }
        let stored7 = try record.forge(.admit, about: b.device, keys: b, signer: a, seen: [])
        #expect(!stored7)
    }

    @Test
    func `A junk flood stops at its key's cap and never evicts held statements`() throws {
        let a = makeIdentity(), b = makeIdentity(), x = makeIdentity(), y = makeIdentity(), stranger = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        // A's admission of Y arrives before the admission of X it saw: held.
        var ahead = record
        try ahead.admit(x, by: a, person: owner, now: 3)
        try ahead.admit(y, by: a, person: owner, now: 4)
        let admitX = try #require(ahead.id(admitting: x.device).flatMap { ahead.statements[$0] })
        let admitY = try #require(ahead.id(admitting: y.device).flatMap { ahead.statements[$0] })
        let stored8 = record.insert(admitY)
        #expect(stored8)

        // B floods held junk; past its cap the record refuses, and keeps everything it held.
        var stored = 0
        for index in 0 ..< SyncMembershipRecord.maxUnsettledPerSigner + 20 {
            if try record.forge(
                .admit,
                about: SyncDeviceID(),
                keys: makeIdentity(),
                signer: b,
                seen: [record.anchor, "missing-\(index)"],
            ) {
                stored += 1
            }
        }
        #expect(stored == SyncMembershipRecord.maxUnsettledPerSigner)
        let stored9 = try record.forge(.admit, about: SyncDeviceID(), keys: stranger, signer: stranger)
        #expect(!stored9)
        #expect(record.statements[admitY.id] != nil)

        let stored10 = record.insert(admitX)
        #expect(stored10)
        #expect(try record.resolve().isActive(y.device))
    }

    @Test
    func `A removed device's statements stop at its cap, and go once a resolution finds they cannot count`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)

        // While B is active, C's record takes in B's flood whole.
        var onC = record
        for _ in 0 ..< 40 {
            try onC.forge(.remove, about: SyncDeviceID(), keys: nil, signer: b)
        }
        let flooded = onC.statements.count

        // A removes B without having seen the flood; once C merges that, the flood goes.
        try record.remove(b.device, by: a, now: 4)
        let before = record.statements.count
        // Backdated statements by the removed B go in up to its cap, and the next resolution
        // drops them, since none can count.
        var stored = 0
        for _ in 0 ..< 40 {
            if try record.forge(.remove, about: SyncDeviceID(), keys: nil, signer: b, seen: [record.anchor]) {
                stored += 1
            }
        }
        #expect(stored == SyncMembershipRecord.maxUnsettledPerSigner)
        try record.admit(makeIdentity(), by: a, person: owner, now: 5)
        #expect(record.statements.count == before + 1)

        onC.merge(record)
        #expect(onC.statements.count == record.statements.count)
        #expect(onC.statements.count < flooded)
        try onC.remove(a.device, by: c, now: 6)
        let resolved = try onC.resolve()
        #expect(resolved.isActive(c.device))
        #expect(!resolved.isActive(a.device))
    }

    @Test
    func `A statement cited in seen goes in from a merge even when its signer was removed`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        // C takes in B's admission of D, and signs on top of it, before it hears of B's removal.
        var onC = record
        try onC.admit(d, by: b, person: owner, now: 4)
        try onC.admit(makeIdentity(), by: c, person: owner, now: 5)
        try record.remove(b.device, by: a, now: 4)
        record.merge(onC)
        onC.merge(record)
        #expect(record.statements.keys.sorted() == onC.statements.keys.sorted())
        #expect(try record.resolve() == onC.resolve())
        #expect(try record.resolve().members[d.device] == nil)
    }

    @Test
    func `An oversize name or statement is refused on insert and decode, and a long name is cut to fit`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        let huge = SyncMembershipStatement(
            kind: .admit, journal: journal, device: b.device, signer: a.device, person: owner,
            signingKey: b.signingKey.publicKey.rawRepresentation, agreementKey: b.agreementKey.publicKey.rawRepresentation,
            name: String(repeating: "x", count: 700_000), platform: "iOS", at: 2, seen: [record.anchor],
        )
        let signed = try SignedSyncMembershipStatement.sign(huge, with: a.signingKey)
        let taken = record.insert(signed)
        #expect(!taken)
        #expect(throws: SyncMembershipRecord.RecordError.tooLarge) {
            try SyncMembershipRecord(
                journal: journal, anchor: record.anchor, statements: record.statements.merging([signed.id: signed]) { $1 },
            )
        }

        // Just past a limit: refused on insert, and left out when a record holding it decodes.
        for (name, platform) in [(String(repeating: "x", count: 65), "iOS"), ("", String(repeating: "y", count: 33))] {
            let over = SyncMembershipStatement(
                kind: .admit, journal: journal, device: b.device, signer: a.device, person: owner,
                signingKey: b.signingKey.publicKey.rawRepresentation, agreementKey: b.agreementKey.publicKey.rawRepresentation,
                name: name, platform: platform, at: 2, seen: [record.anchor],
            )
            let signedOver = try SignedSyncMembershipStatement.sign(over, with: a.signingKey)
            let overTaken = record.insert(signedOver)
            #expect(!overTaken)
            let decoded = try SyncMembershipRecord(
                journal: journal, anchor: record.anchor, statements: record.statements.merging([signedOver.id: signedOver]) { $1 },
            )
            #expect(decoded.statements[signedOver.id] == nil)
            #expect(try decoded.resolve().members[b.device] == nil)
        }

        let long = String(repeating: "端末", count: 40)
        try record.admit(
            c.device, person: owner, signingKey: c.signingKey.publicKey.rawRepresentation,
            agreementKey: c.agreementKey.publicKey.rawRepresentation, name: long, platform: "iOS", by: a, now: 3,
        )
        let name = try #require(record.resolve().members[c.device]?.name)
        #expect(name.utf8.count <= SyncMembershipRecord.maxNameBytes)
        #expect(long.hasPrefix(name) && !name.isEmpty)
    }

    @Test
    func `A full record refuses more, signing into it throws, and it still seals into one envelope`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        let anchor = record.anchor
        while try record.forge(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [anchor]) {}
        #expect(throws: SyncMembershipRecord.SignError.refused) {
            try record.admit(b, by: a, person: owner, now: 2)
        }
        let recipients = (0 ..< SyncSealedEnvelope.maxRecipients).map { _ in
            (device: SyncDeviceID(), key: Curve25519.KeyAgreement.PrivateKey().publicKey)
        }
        let payload = try SyncControlEnvelope.membership(record).encoded
        let sealed = try SyncSealedEnvelope.seal(payload, from: a, to: recipients)
        #expect(sealed.count <= SyncSealedEnvelope.maxBytes)
    }

    @Test
    func `Inserting stays linear in the record's size`() throws {
        let a = makeIdentity()
        let founding = try founded(by: a)
        let anchor = founding.anchor
        let count = 1400
        let signed = try (0 ..< count).map { _ in
            try founding.forged(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [anchor])
        }
        var record = founding
        let clock = ContinuousClock()
        let first = clock.measure {
            for statement in signed[..<(count / 2)] {
                record.insert(statement)
            }
        }
        let second = clock.measure {
            for statement in signed[(count / 2)...] {
                record.insert(statement)
            }
        }
        #expect(record.statements.count == count + 1)
        // Quadratic work would make the second half about three times the first.
        #expect(second < first * 2)
    }

    @Test
    func `Decoding a chain of admissions stays linear whatever order its keys come in`() throws {
        let a = makeIdentity()
        let founding = try founded(by: a)
        let anchor = founding.anchor
        let count = 900
        // Each device admits the next, so every key but A's arrives in an admission sorted by id.
        // Each names only the anchor in `seen`, so only A's admission stands. Resolving keeps the
        // statement its device signed and drops the rest, signed by devices nothing admits, once
        // every one has been decoded and verified.
        let devices = [a] + (0 ..< count).map { _ in makeIdentity() }
        let chain = try (0 ..< count).map { index in
            try founding.forged(
                .admit, about: devices[index + 1].device, keys: devices[index + 1], signer: devices[index], seen: [anchor],
                person: owner,
            )
        }
        func decode(_ statements: ArraySlice<SignedSyncMembershipStatement>) throws -> (Duration, Int) {
            let all = founding.statements.merging(statements.map { ($0.id, $0) }) { first, _ in first }
            var record: SyncMembershipRecord?
            let time = try ContinuousClock().measure {
                record = try SyncMembershipRecord(journal: journal, anchor: anchor, statements: all)
            }
            return (time, record?.statements.count ?? 0)
        }
        let (half, halfCount) = try decode(chain[..<(count / 2)])
        let (full, fullCount) = try decode(chain[...])
        #expect(halfCount == 3)
        #expect(fullCount == 3)
        // Linear work doubles; quadratic work would quadruple.
        #expect(full < half * 3)
    }

    @Test
    func `A merge takes in a chain of admissions longer than the limits on unsettled statements`() throws {
        let a = makeIdentity()
        var record = try founded(by: a)
        let count = 300
        // Each device admits the next, having seen its own admission.
        let devices = [a] + (0 ..< count).map { _ in makeIdentity() }
        var chain: [SignedSyncMembershipStatement] = []
        for index in 0 ..< count {
            let seen = chain.last.map { [$0.id] } ?? [record.anchor]
            try chain.append(record.forged(
                .admit, about: devices[index + 1].device, keys: devices[index + 1], signer: devices[index], seen: seen,
                person: owner,
            ))
        }
        let other = try SyncMembershipRecord(
            journal: journal, anchor: record.anchor,
            statements: record.statements.merging(chain.map { ($0.id, $0) }) { first, _ in first },
        )
        // Each admission counts on arrival, since the one before it made its signer active.
        let changed = record.merge(other)
        #expect(changed)
        #expect(record.statements.count == count + 1)
        #expect(try record.resolve().active.count == count + 1)
    }

    @Test
    func `A record over the size limit is refused before any signature is checked, and held statements are capped`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        var held = record.statements
        for index in 0 ..< SyncMembershipRecord.maxUnsettledPerSigner + 10 {
            let statement = try record.forged(
                .admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor, "missing-\(index)"],
            )
            held[statement.id] = statement
        }
        let decoded = try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: held)
        #expect(decoded.statements.count == record.statements.count + SyncMembershipRecord.maxUnsettledPerSigner)
        var wide = record.statements
        while wide.values.reduce(0, { $0 + $1.size }) <= SyncMembershipRecord.maxRecordBytes {
            let statement = try record.forged(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [record.anchor])
            wide[statement.id] = statement
        }
        #expect(throws: SyncMembershipRecord.RecordError.tooLarge) {
            try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: wide)
        }
    }

    @Test
    func `A device signs with the key its standing admission names, on insert and on decode`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        // A later admission of B's id under another key, which saw B's, admits nothing.
        let other = makeIdentity()
        let second = try record.forge(.admit, about: b.device, keys: other, signer: a)
        #expect(second)
        #expect(try record.resolve().members[b.device]?.signingKey == b.signingKey.publicKey.rawRepresentation)
        let impostor = SyncIdentity(device: b.device, signingKey: other.signingKey, agreementKey: other.agreementKey)
        try record.forge(.remove, about: a.device, keys: nil, signer: impostor)
        #expect(try record.resolve().isActive(a.device))

        // A record naming many keys for B's id decodes the same way.
        let decoded = try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: record.statements)
        #expect(try decoded.resolve() == record.resolve())
        #expect(try decoded.resolve().isActive(b.device))
    }

    @Test
    func `A forged statement naming another key for a member decodes and leaves the honest key`() throws {
        let a = makeIdentity(), b = makeIdentity(), stranger = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let honestID = try #require(record.id(admitting: b.device))
        let honest = try #require(record.statements[honestID])

        // One signed by a key no admission names, one claiming A's signature over other bytes.
        var statements = record.statements
        let unsigned = try record.forged(.admit, about: b.device, keys: stranger, signer: stranger, seen: [record.anchor])
        let claimed = try record.forged(.admit, about: b.device, keys: stranger, signer: a, seen: [record.anchor])
        let tampered = SignedSyncMembershipStatement(payload: claimed.payload, signature: honest.signature)
        statements[unsigned.id] = unsigned
        statements[tampered.id] = tampered

        let decoded = try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: statements)
        let member = try #require(decoded.resolve().members[b.device])
        #expect(member.signingKey == b.signingKey.publicKey.rawRepresentation)
        #expect(!member.removed)
    }

    @Test
    func `Whatever insert accepts decodes again`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        for index in 0 ..< SyncMembershipRecord.maxUnsettledPerSigner + 5 {
            try record.forge(.admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor, "missing-\(index)"])
        }
        // Statements go in until the next would pass the record's size.
        let anchor = record.anchor
        while try record.forge(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [anchor]) {}
        #expect(record.statements.values.reduce(0) { $0 + $1.size } <= SyncMembershipRecord.maxRecordBytes)

        let decoded = try JSONDecoder().decode(SyncMembershipRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)
        #expect(try decoded.resolve() == record.resolve())
    }

    @Test
    func `An unsettled flood fills its own budget, and a member still admits and removes`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        let bSaw = try record.resolve().frontier
        try record.remove(b.device, by: a, now: 4)

        // A's statements, each on the last, fill the counted budget to within 4 KiB.
        var tip = try record.resolve().frontier
        var bytes = record.statements.values.reduce(0) { $0 + $1.size }
        let countedBudget = SyncMembershipRecord.maxRecordBytes - SyncMembershipRecord.maxHeldBytes
        while bytes < countedBudget - 4096 {
            let statement = try record.forged(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: tip)
            let inserted = record.insert(statement)
            try #require(inserted)
            tip = [statement.id]
            bytes += statement.size
        }

        // The removed B admits puppets with a backdated past, and each floods removals of
        // members, until the unsettled budget refuses more.
        var held = 0
        var refused = false
        for _ in 0 ..< SyncMembershipRecord.maxUnsettledPerSigner {
            let puppet = makeIdentity()
            let admission = try record.forged(.admit, about: puppet.device, keys: puppet, signer: b, seen: bSaw, person: owner)
            guard record.insert(admission) else { refused = true; break }
            held += admission.size
            var last = admission.id
            for _ in 1 ..< SyncMembershipRecord.maxUnsettledPerSigner {
                let removal = try record.forged(.remove, about: c.device, keys: nil, signer: puppet, seen: [last])
                guard record.insert(removal) else { refused = true; break }
                held += removal.size
                last = removal.id
            }
        }
        #expect(refused)
        #expect(held <= SyncMembershipRecord.maxHeldBytes)
        #expect(held > SyncMembershipRecord.maxHeldBytes - 2048, "held \(held)")
        #expect(record.statements.values.reduce(0) { $0 + $1.size } <= SyncMembershipRecord.maxRecordBytes)

        let d = makeIdentity()
        try record.admit(d, by: a, person: owner, now: 5)
        try record.remove(c.device, by: a, now: 6)
        let resolved = try record.resolve()
        #expect(resolved.active.map(\.device) == [a.device, d.device])
        // Resolving dropped the puppets' statements: no standing admission admits them.
        #expect(record.statements.values.compactMap(\.statement).allSatisfy { $0.signer != b.device || $0.kind != .admit })
    }

    @Test
    func `An unsettled statement cited only by unsettled ones gets no pass on the cap`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        // B, before it hears of its removal, signs a chain of removals of C, each citing the last.
        var onB = record
        var tip = try onB.resolve().frontier
        for _ in 0 ..< SyncMembershipRecord.maxUnsettledPerSigner * 3 {
            let statement = try onB.forged(.remove, about: c.device, keys: nil, signer: b, seen: tip)
            let inserted = onB.insert(statement)
            try #require(inserted)
            tip = [statement.id]
        }
        try record.remove(b.device, by: a, now: 4)
        let before = record.statements.count
        record.merge(onB)
        // Each cites the one before, but no citer counts here, so B's cap holds.
        #expect(record.statements.count == before + SyncMembershipRecord.maxUnsettledPerSigner)
        #expect(try record.resolve().isActive(c.device))
    }

    @Test
    func `A thief removed by one device and removing three takes only that one with it`() throws {
        let thief = makeIdentity(), o = makeIdentity(), h1 = makeIdentity(), h2 = makeIdentity()
        var record = try founded(by: thief)
        for (index, device) in [o, h1, h2].enumerated() {
            try record.admit(device, by: thief, person: owner, now: Int64(2 + index))
        }
        var stolen = record
        try record.remove(thief.device, by: o, now: 5)
        for victim in [o, h1, h2] {
            try stolen.remove(victim.device, by: thief, now: 6)
        }
        record.merge(stolen)
        stolen.merge(record)
        #expect(try record.resolve() == stolen.resolve())
        let resolved = try record.resolve()
        #expect(Set(resolved.members.values.filter(\.removed).map(\.device)) == [thief.device, o.device])
        #expect(resolved.active.map(\.device) == [h1.device, h2.device])
        #expect(record.isRemovedMutually(o.device))
        #expect(record.isRemovedMutually(thief.device))
        #expect(!record.isRemovedMutually(h1.device))
    }

    @Test
    func `A removal notice carries the removal's whole past and verifies on the removed device`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: b, person: owner, now: 3)
        try record.admit(d, by: c, person: owner, now: 4)
        try record.remove(b.device, by: d, now: 5)
        try record.admit(makeIdentity(), by: a, person: owner, now: 6)
        let notice = try #require(record.removalNotice(of: b.device, by: d.device))
        #expect(notice.statements.count == 5)
        // On B: its own record, which lacks D's admission, merges the notice and learns who.
        let admitD = try #require(record.id(admitting: d.device))
        var onB = try SyncMembershipRecord(
            journal: journal, anchor: record.anchor,
            statements: notice.statements.filter { $0.key != admitD && $0.value.statement?.kind == .admit || $0.key == record.anchor },
        )
        #expect(try !onB.resolve().isActive(d.device))
        onB.merge(notice)
        let resolved = try onB.resolve()
        #expect(resolved.members[b.device]?.removedBy == d.device)
    }

    @Test
    func `About 1,100 honest statements fit the counted budget, and decode and resolve`() throws {
        let a = makeIdentity()
        let founding = try founded(by: a)
        var statements = founding.statements
        var tip = [founding.anchor]
        // Admissions and removals in turn, each signed on the last, as a long-lived journal's are.
        for index in 0 ..< 1100 {
            let device = makeIdentity()
            let statement: SignedSyncMembershipStatement = if index.isMultiple(of: 2) {
                try founding.forged(.admit, about: device.device, keys: device, signer: a, seen: tip, person: owner)
            } else {
                try SignedSyncMembershipStatement.sign(SyncMembershipStatement(
                    kind: .remove, journal: journal, device: SyncDeviceID(), signer: a.device, at: 9, seen: tip,
                ), with: a.signingKey)
            }
            statements[statement.id] = statement
            tip = [statement.id]
        }
        let bytes = statements.values.reduce(0) { $0 + $1.size }
        #expect(bytes <= SyncMembershipRecord.maxRecordBytes - SyncMembershipRecord.maxHeldBytes)
        let record = try SyncMembershipRecord(journal: journal, anchor: founding.anchor, statements: statements)
        #expect(record.statements.count == 1101)
        let resolved = try record.resolve()
        #expect(resolved.verified.count == 1101)
        #expect(resolved.frontier == tip)
        #expect(resolved.active.count == 551)
    }
}

@Suite("Sync membership store")
struct SyncMembershipStoreTests {
    let journal = UUID()

    private func makeStore() throws -> (SyncMembershipStore, URL) {
        let state = FileManager.default.temporaryDirectory.appending(path: "piru-membership-\(UUID().uuidString)")
        let store = SyncMembershipStore(stateDirectory: state)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        return (store, store.directory.appending(path: "\(journal.uuidString).json"))
    }

    @Test
    func `No file is no record, and the link's devices stand`() throws {
        let (store, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory.deletingLastPathComponent()) }
        #expect(try store.record(for: journal) == nil)
        let link = SyncMembership(owner: UUID())
        #expect(try store.membership(for: journal, link: link) == link)
    }

    @Test
    func `A file that does not decode fails closed and is never founded over`() throws {
        let (store, file) = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory.deletingLastPathComponent()) }
        let garbage = Data("{\"journal\":".utf8)
        try garbage.write(to: file)
        #expect(throws: SyncMembershipStore.Unreadable.self) { try store.record(for: journal) }
        #expect(throws: SyncMembershipStore.Unreadable.self) {
            try store.membership(for: journal, link: SyncMembership(owner: UUID()))
        }
        #expect(throws: SyncMembershipStore.Unreadable.self) {
            try store.foundIfNeeded(journal: journal, owner: UUID(), identity: makeIdentity(), name: "", platform: "iOS", now: 1)
        }
        #expect(try Data(contentsOf: file) == garbage)
    }

    /// Sam's own record binds its anchor to Sam. A record from Alex under that anchor is refused,
    /// a record of the same journal under another anchor is kept apart, and a kept file that does
    /// not decode throws.
    @Test
    func `Followed records are kept by journal and anchor, bound to the person who brought them`() throws {
        let (store, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory.deletingLastPathComponent()) }
        let sam = UUID(), alex = UUID(), samOwner = UUID(), samPhone = makeIdentity(), squatter = makeIdentity()
        var sams = try SyncMembershipRecord.found(journal: journal, person: samOwner, identity: samPhone, name: "", platform: "iOS", now: 1)
        let squat = try SyncMembershipRecord.found(journal: journal, person: UUID(), identity: squatter, name: "", platform: "iOS", now: 1)
        let taken = try store.takeFollowed(sams, person: sam)
        #expect(taken)
        let tablet = makeIdentity()
        try sams.admit(
            tablet.device, person: samOwner, signingKey: tablet.signingKey.publicKey.rawRepresentation,
            agreementKey: tablet.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: samPhone, now: 2,
        )
        let fromAlex = try store.takeFollowed(sams, person: alex)
        #expect(!fromAlex)
        let squatted = try store.takeFollowed(squat, person: alex)
        #expect(squatted)
        #expect(store.followedRecords(of: sam).map(\.anchor) == [sams.anchor])
        #expect(store.followedRecords(of: sam).first?.statements.count == 1)
        #expect(store.followedRecords(of: alex).map(\.anchor) == [squat.anchor])
        let file = store.directory.appending(path: "followed/\(journal.uuidString).\(sams.anchor).record")
        try Data("{".utf8).write(to: file)
        #expect(throws: SyncMembershipStore.Unreadable.self) { try store.takeFollowed(sams, person: sam) }
    }
}

/// SplitMix64, so a failing shuffle replays from its seed.
private struct SeededRandom: RandomNumberGenerator {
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
