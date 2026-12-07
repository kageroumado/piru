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
        #expect(try onB.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `Accepted limit: a removed device's backdated removal of another device counts`() throws {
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
        #expect(resolved.members[c.device]?.removed == true)
        #expect(resolved.members[d.device]?.removed == true, "C's own removal of D still counts")
        #expect(resolved.active.map(\.device) == [a.device])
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
    func `A statement whose past leaves out what its predecessors saw never takes effect`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let admitB = try #require(record.id(admitting: b.device))
        try record.admit(c, by: a, person: owner, now: 3)
        let gapped = record.statements.keys.filter { $0 != admitB }.sorted()
        try record.forge(.admit, about: d.device, keys: d, signer: a, seen: gapped)
        #expect(try record.resolve().members[d.device] == nil)
    }

    @Test(arguments: 0 ..< 40)
    func `Every arrival order of the same records resolves the same members`(seed: UInt64) throws {
        let devices = (0 ..< 6).map { _ in makeIdentity() }
        let (a, b, c, d, e, f) = (devices[0], devices[1], devices[2], devices[3], devices[4], devices[5])
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        // Concurrent branches: B admits D and E while C removes B; A removes D; B and C remove
        // each other; the removed B backdates an admission of F.
        var onB = record, onC = record, onA = record
        try onB.admit(d, by: b, person: owner, now: 4)
        onA.merge(onB)
        let bBefore = onB.statements.keys.sorted()
        try onB.admit(e, by: b, person: owner, now: 5)
        try onB.remove(c.device, by: b, now: 6)
        try onC.remove(b.device, by: c, now: 6)
        try onA.remove(d.device, by: a, now: 7)
        var full = record
        for branch in [onA, onB, onC] {
            full.merge(branch)
        }
        try full.forge(.admit, about: f.device, keys: f, signer: b, seen: bBefore, person: owner)
        let expected = try full.resolve()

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
        #expect(try gathered.resolve() == expected)
        #expect(try reversed.resolve() == expected)
        #expect(expected.members[f.device] == nil)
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
        for index in 0 ..< SyncMembershipRecord.maxHeldPerSigner + 20 {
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
        #expect(stored == SyncMembershipRecord.maxHeldPerSigner)
        let stored9 = try record.forge(.admit, about: SyncDeviceID(), keys: stranger, signer: stranger)
        #expect(!stored9)
        #expect(record.statements[admitY.id] != nil)

        let stored10 = record.insert(admitX)
        #expect(stored10)
        #expect(try record.resolve().isActive(y.device))
    }

    @Test
    func `A flood to the unsettled cap never stops an active member`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        try record.admit(c, by: a, person: owner, now: 3)
        try record.remove(b.device, by: a, now: 4)

        // Removed B's key is still known, so its statements go in, unsettled, up to the cap.
        var stored = 0
        for _ in 0 ..< SyncMembershipRecord.maxUnsettled + 10 {
            if try record.forge(.admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor]) {
                stored += 1
            }
        }
        #expect(stored == SyncMembershipRecord.maxUnsettled)

        try record.remove(c.device, by: a, now: 5)
        let resolved = try record.resolve()
        #expect(resolved.members[c.device]?.removed == true)
        #expect(resolved.isActive(a.device))
        let refused = try record.forge(.admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor])
        #expect(!refused)
    }

    @Test
    func `Signing into a record at its ceiling throws`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        let anchor = record.anchor
        var stored = 1
        while stored < SyncMembershipRecord.maxStored {
            let taken = try record.forge(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [anchor])
            #expect(taken)
            stored += 1
        }
        #expect(throws: SyncMembershipRecord.SignError.refused) {
            try record.admit(b, by: a, person: owner, now: 2)
        }
    }

    @Test
    func `Inserting stays linear in the record's size`() throws {
        let a = makeIdentity()
        let founding = try founded(by: a)
        let anchor = founding.anchor
        let count = 10000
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
        let count = 10000
        // Each device admits the next, so every key but A's arrives in an admission sorted by id.
        let devices = [a] + (0 ..< count).map { _ in makeIdentity() }
        let chain = try (0 ..< count).map { index in
            try founding.forged(.admit, about: devices[index + 1].device, keys: devices[index + 1], signer: devices[index], seen: [anchor])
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
        #expect(halfCount == count / 2 + 1)
        #expect(fullCount == count + 1)
        // Linear work doubles; quadratic work would quadruple.
        #expect(full < half * 3)
    }

    @Test
    func `A record over a size limit is refused before any signature is checked`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        var held = record.statements
        for index in 0 ... SyncMembershipRecord.maxHeldPerSigner {
            let statement = try record.forged(
                .admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor, "missing-\(index)"],
            )
            held[statement.id] = statement
        }
        #expect(throws: SyncMembershipRecord.RecordError.tooLarge) {
            try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: held)
        }
        let longSeen = Array(repeating: record.anchor, count: SyncMembershipRecord.maxSeen / 2 + 1)
        var wide = record.statements
        for target in [a.device, b.device] {
            let statement = try record.forged(.remove, about: target, keys: nil, signer: a, seen: longSeen)
            wide[statement.id] = statement
        }
        #expect(throws: SyncMembershipRecord.RecordError.tooLarge) {
            try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: wide)
        }
    }

    @Test
    func `A device id takes one signing key, on insert and on decode`() throws {
        let a = makeIdentity(), b = makeIdentity()
        var record = try founded(by: a)
        try record.admit(b, by: a, person: owner, now: 2)
        let second = try record.forge(.admit, about: b.device, keys: makeIdentity(), signer: a)
        #expect(!second)

        // A record naming many keys for B's id decodes, and B still holds one key.
        var hostile = record.statements
        for _ in 0 ..< 20 {
            let statement = try record.forged(.admit, about: b.device, keys: makeIdentity(), signer: a, seen: [record.anchor])
            hostile[statement.id] = statement
        }
        let decoded = try SyncMembershipRecord(journal: journal, anchor: record.anchor, statements: hostile)
        let keys = decoded.statements.values.compactMap(\.statement).filter { $0.kind == .admit && $0.device == b.device }
        #expect(Set(keys.compactMap(\.signingKey)).count == 1)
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
        for index in 0 ..< SyncMembershipRecord.maxHeldPerSigner + 5 {
            try record.forge(.admit, about: SyncDeviceID(), keys: makeIdentity(), signer: b, seen: [record.anchor, "missing-\(index)"])
        }
        // Wide statements go in until the next would pass the record's seen total.
        let longSeen = Array(repeating: record.anchor, count: SyncMembershipRecord.maxSeen / 4 - 1)
        var wide = 0
        while try record.forge(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: longSeen) {
            wide += 1
        }
        #expect(wide == 3)

        let decoded = try JSONDecoder().decode(SyncMembershipRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)
        #expect(try decoded.resolve() == record.resolve())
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
