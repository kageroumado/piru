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

    /// Signs a statement directly, as a device that ignores the app's checks would.
    mutating func forge(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, keys: SyncIdentity?, signer: SyncIdentity,
        seen: [String]? = nil, person: UUID = UUID(),
    ) throws {
        let statement = SyncMembershipStatement(
            kind: kind, journal: journal, device: device, signer: signer.device,
            person: keys == nil ? nil : person, signingKey: keys?.signingKey.publicKey.rawRepresentation,
            agreementKey: keys?.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", at: 9,
            seen: seen ?? statements.keys.sorted(),
        )
        try insert(SignedSyncMembershipStatement.sign(statement, with: signer.signingKey))
    }
}

@Suite("Sync membership record")
struct SyncMembershipRecordTests {
    let owner = UUID()
    let journal = UUID()

    private func founded(by founder: SyncIdentity) throws -> SyncMembershipRecord {
        try SyncMembershipRecord.found(journal: journal, person: owner, identity: founder, name: "Mac", platform: "macOS", now: 1)
    }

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
    func `An admission signed by a device that is not a member has no effect`() throws {
        let a = makeIdentity(), stranger = makeIdentity(), victim = makeIdentity()
        var record = try founded(by: a)
        try record.forge(.admit, about: stranger.device, keys: stranger, signer: stranger)
        try record.forge(.admit, about: victim.device, keys: victim, signer: stranger)
        // A second founding statement for the journal is not the anchor and changes nothing.
        try record.forge(.found, about: stranger.device, keys: stranger, signer: stranger, seen: [])
        let resolved = try record.resolve()
        #expect(resolved.active.map(\.device) == [a.device])
        #expect(throws: SyncMembershipRecord.SignError.notAMember) {
            var copy = record
            try copy.admit(victim, by: stranger, person: owner, now: 3)
        }
    }

    @Test
    func `A signature by a member's id under another key is refused`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let impostor = SyncIdentity(device: b.device, signingKey: Curve25519.Signing.PrivateKey(), agreementKey: b.agreementKey)
        try record.forge(.admit, about: c.device, keys: c, signer: impostor)
        try record.forge(.remove, about: a.device, keys: nil, signer: impostor)
        #expect(try record.resolve().active.map(\.device) == [a.device, b.device])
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
    func `What a removed device signed before its remover saw it stands; what it signed after does not`() throws {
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

    @Test(arguments: 0 ..< 40)
    func `Every arrival order of the same statements resolves the same members`(seed: UInt64) throws {
        let devices = (0 ..< 6).map { _ in makeIdentity() }
        let (a, b, c, d, e, f) = (devices[0], devices[1], devices[2], devices[3], devices[4], devices[5])
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        // Concurrent branches: B admits D and E while C removes B; A removes D; B and C remove
        // each other; a stranger and the removed B try their luck.
        var onB = record, onC = record, onA = record
        try onB.admit(d, by: b, person: owner, now: 4)
        onA.merge(onB)
        try onB.admit(e, by: b, person: owner, now: 5)
        try onB.remove(c.device, by: b, now: 6)
        try onC.remove(b.device, by: c, now: 6)
        try onA.remove(d.device, by: a, now: 7)
        try onC.forge(.admit, about: f.device, keys: f, signer: f)
        var full = record
        for branch in [onA, onB, onC] {
            full.merge(branch)
        }
        try full.forge(.admit, about: b.device, keys: f, signer: b)
        let expected = try full.resolve()

        var random = SeededRandom(seed: seed)
        let shuffled = full.statements.values.shuffled(using: &random)
        var rebuilt = try founded(by: a)
        #expect(rebuilt.anchor == full.anchor)
        for statement in shuffled {
            rebuilt.insert(statement)
            _ = try rebuilt.resolve()
        }
        #expect(try rebuilt.resolve() == expected)

        // Merging two halves either way round ends the same.
        let half = shuffled.count / 2
        var left = try founded(by: a), right = try founded(by: a)
        for statement in shuffled[..<half] {
            left.insert(statement)
        }
        for statement in shuffled[half...] {
            right.insert(statement)
        }
        var leftFirst = left, rightFirst = right
        leftFirst.merge(right)
        rightFirst.merge(left)
        #expect(try leftFirst.resolve() == expected)
        #expect(try rightFirst.resolve() == expected)
        #expect(expected.members[f.device] == nil)
    }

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
        let swapped = SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: other.statements)
        #expect(throws: SyncMembershipRecord.ResolveError.noAnchor) { try swapped.resolve() }
        var merged = record
        let changed = merged.merge(other)
        #expect(!changed)
    }

    // MARK: Causal order

    @Test
    func `A statement waits until everything it saw has arrived`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var full = try founded(by: a)
        try full.admit(b, by: a, person: owner, now: 2)
        let admitB = try #require(full.statements.keys.first { $0 != full.anchor })
        try full.admit(c, by: b, person: owner, now: 3)
        let admitC = try #require(full.statements.keys.first { $0 != full.anchor && $0 != admitB })

        var partial = try founded(by: a)
        try partial.insert(#require(full.statements[admitC]))
        #expect(try partial.resolve().active.map(\.device) == [a.device])
        try partial.insert(#require(full.statements[admitB]))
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
    func `A statement whose past leaves out what its predecessors saw never takes effect`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let admitB = try #require(record.statements.keys.first { $0 != record.anchor })
        try record.admit(c, by: a, person: owner, now: 3)
        let gapped = record.statements.keys.filter { $0 != admitB }.sorted()
        try record.forge(.admit, about: d.device, keys: d, signer: a, seen: gapped)
        #expect(try record.resolve().members[d.device] == nil)
    }

    @Test
    func `A removed device's backdated statements have no effect wherever they sort`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let before = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)
        let newcomers = (0 ..< 12).map { _ in makeIdentity() }
        for newcomer in newcomers {
            try record.forge(.admit, about: newcomer.device, keys: newcomer, signer: b, seen: before, person: owner)
        }
        let resolved = try record.resolve()
        #expect(resolved.active.map(\.device) == [a.device])
        #expect(newcomers.allSatisfy { resolved.members[$0.device] == nil })
    }

    @Test
    func `A removed device's backdated counter-removal keeps it removed and gains it nothing`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        let e = makeIdentity(), f = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        try record.admit(d, by: a, person: owner, now: 4)
        let bSaw = record
        try record.remove(b.device, by: a, now: 5)
        try record.admit(e, by: a, person: owner, now: 6)

        var onB = bSaw
        try onB.remove(a.device, by: b, now: 7)
        try onB.forge(.admit, about: f.device, keys: f, signer: b, person: owner)
        record.merge(onB)

        let resolved = try record.resolve()
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.members[f.device] == nil)
        #expect(resolved.isActive(c.device))
        #expect(resolved.isActive(d.device))
        // Fail closed: the pair is removed, and what the remover signed unseen by the counter-removal waits on re-admission.
        #expect(resolved.members[a.device]?.removed == true)
        #expect(resolved.members[e.device] == nil)
        var recovered = record
        try recovered.admit(e, by: c, person: owner, now: 8)
        #expect(try recovered.resolve().isActive(e.device))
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
        #expect(try onB.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `The founder is removed by another device only while a third device of the owner stays`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        var alone = record
        try alone.remove(a.device, by: b, now: 3)
        #expect(try alone.resolve().isActive(a.device))

        try record.admit(c, by: a, person: owner, now: 4)
        try record.remove(a.device, by: b, now: 5)
        let resolved = try record.resolve()
        #expect(!resolved.isActive(a.device))
        #expect(Set(resolved.active.map(\.device)) == [b.device, c.device])
    }

    @Test
    func `A removed device's backdated removal of a third device leaves that device's own removals standing`() throws {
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
        record.merge(onB)

        let resolved = try record.resolve()
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.members[d.device]?.removed == true)
        #expect(resolved.isActive(c.device))
        #expect(Set(resolved.active.map(\.device)) == [a.device, c.device])
    }

    @Test
    func `A removed device cannot re-admit through a proxy it backdates`() throws {
        let a = makeIdentity(), b = makeIdentity(), x = makeIdentity(), y = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let bSaw = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)
        try record.forge(.admit, about: x.device, keys: x, signer: b, seen: bSaw, person: owner)
        let admitX = try #require(record.statements.first { $0.value.statement?.device == x.device }?.key)
        try record.forge(.admit, about: y.device, keys: y, signer: x, seen: bSaw + [admitX], person: owner)
        let resolved = try record.resolve()
        #expect(resolved.members[x.device] == nil)
        #expect(resolved.members[y.device] == nil)
        #expect(resolved.active.map(\.device) == [a.device])
    }

    @Test
    func `The founder stays when the remover concurrently removes the last other device`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        let before = record.statements.keys.sorted()
        try record.forge(.remove, about: a.device, keys: nil, signer: b, seen: before)
        try record.forge(.remove, about: c.device, keys: nil, signer: b, seen: before)
        let resolved = try record.resolve()
        #expect(resolved.isActive(a.device))
        #expect(!resolved.isActive(c.device))
    }

    @Test
    func `Statements that could never count are refused, and junk never fills the record`() throws {
        let a = makeIdentity(), b = makeIdentity(), stranger = makeIdentity()
        var record = try founded(by: a)
        var other = try SyncMembershipRecord.found(
            journal: UUID(), person: owner, identity: a, name: "", platform: "", now: 1,
        )
        try other.admit(b, by: a, person: owner, now: 2)
        for statement in other.statements.values {
            let taken = record.insert(statement)
            #expect(!taken)
        }
        let detached = SyncMembershipStatement(
            kind: .admit, journal: journal, device: b.device, signer: a.device, person: owner,
            signingKey: b.signingKey.publicKey.rawRepresentation,
            agreementKey: b.agreementKey.publicKey.rawRepresentation, at: 2, seen: [],
        )
        let detachedTaken = try record.insert(SignedSyncMembershipStatement.sign(detached, with: a.signingKey))
        #expect(!detachedTaken)

        for index in 0 ..< SyncMembershipRecord.maxStatements - 1 {
            try record.forge(
                .admit, about: SyncDeviceID(), keys: stranger, signer: stranger, seen: [record.anchor, "missing-\(index)"],
            )
        }
        #expect(record.statements.count == SyncMembershipRecord.maxStatements)
        try record.admit(b, by: a, person: owner, now: 3)
        #expect(try record.resolve().isActive(b.device))
        #expect(record.statements.count == 2)
    }

    @Test
    func `A record with more statements than the cap is refused`() throws {
        let record = try founded(by: makeIdentity())
        let anchor = try #require(record.statements[record.anchor])
        var padded = record.statements
        for index in 0 ..< SyncMembershipRecord.maxStatements {
            padded["padding-\(index)"] = anchor
        }
        let oversized = SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: padded)
        #expect(throws: SyncMembershipRecord.ResolveError.tooLarge) { try oversized.resolve() }
    }

    @Test
    func `Devices the remover brought in do not count toward removing the founder`() throws {
        let a = makeIdentity(), b = makeIdentity(), puppet = makeIdentity(), puppetsPuppet = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(puppet, by: b, person: owner, now: 3)
        try record.admit(puppetsPuppet, by: puppet, person: owner, now: 4)
        var byB = record
        try byB.remove(a.device, by: b, now: 5)
        #expect(try byB.resolve().isActive(a.device))
        // B came in from the founder, so to the puppet it is a third device.
        var byPuppet = record
        try byPuppet.remove(a.device, by: puppet, now: 5)
        #expect(try !byPuppet.resolve().isActive(a.device))
    }

    @Test
    func `A statement that saw one later set aside still takes effect`() throws {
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
