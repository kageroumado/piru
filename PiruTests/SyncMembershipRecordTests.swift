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
