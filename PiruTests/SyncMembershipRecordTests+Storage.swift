import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncMembershipRecordTests {
    @Suite("Storage")
    struct StorageTests: Founding {
        let owner = UUID()
        let journal = UUID()

        // MARK: Storage

        @Test
        func `A record travels as JSON and resolves the same on arrival`() throws {
            let a = makeIdentity(), b = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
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
            try other.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
            // A's admission of Y arrives before the admission of X it saw: held.
            var ahead = record
            try ahead.admit(x, by: a, now: 3)
            try ahead.admit(y, by: a, now: 4)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)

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
            try record.admit(makeIdentity(), by: a, now: 5)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
            // C takes in B's admission of D, and signs on top of it, before it hears of B's removal.
            var onC = record
            try onC.admit(d, by: b, now: 4)
            try onC.admit(makeIdentity(), by: c, now: 5)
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
                c.device, signingKey: c.signingKey.publicKey.rawRepresentation,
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
                try record.admit(b, by: a, now: 2)
            }
            let recipients = (0 ..< SyncSealedEnvelope.maxRecipients).map { _ in
                (device: SyncDeviceID(), key: Curve25519.KeyAgreement.PrivateKey().publicKey)
            }
            let payload = try SyncControlEnvelope.membership(record).encoded
            let sealed = try SyncSealedEnvelope.seal(payload, from: a, to: recipients)
            #expect(sealed.count <= SyncSealedEnvelope.maxBytes)
        }

        @Test
        func `Inserting 1,400 statements keeps every one`() throws {
            let a = makeIdentity()
            let founding = try founded(by: a)
            let anchor = founding.anchor
            let count = 1400
            let signed = try (0 ..< count).map { _ in
                try founding.forged(.remove, about: SyncDeviceID(), keys: nil, signer: a, seen: [anchor])
            }
            var record = founding
            for statement in signed {
                record.insert(statement)
            }
            #expect(record.statements.count == count + 1)
        }

        @Test
        func `Decoding a chain of admissions keeps only the one its founder signed, whatever order its keys come in`() throws {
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
            func decode(_ statements: ArraySlice<SignedSyncMembershipStatement>) throws -> Int {
                let all = founding.statements.merging(statements.map { ($0.id, $0) }) { first, _ in first }
                return try SyncMembershipRecord(journal: journal, anchor: anchor, statements: all).statements.count
            }
            #expect(try decode(chain[..<(count / 2)]) == 3)
            #expect(try decode(chain[...]) == 3)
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
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try record.admit(d, by: a, now: 5)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
                try record.admit(device, by: thief, now: Int64(2 + index))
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: b, now: 3)
            try record.admit(d, by: c, now: 4)
            try record.remove(b.device, by: d, now: 5)
            try record.admit(makeIdentity(), by: a, now: 6)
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
    struct StoreTests {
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

        /// Followed records are kept by journal and anchor: a record of the same journal under
        /// another anchor is kept apart, a later copy merges into the one kept, and a kept file that
        /// does not decode throws.
        @Test
        func `Followed records are kept by journal and anchor`() throws {
            let (store, _) = try makeStore()
            defer { try? FileManager.default.removeItem(at: store.directory.deletingLastPathComponent()) }
            let samOwner = UUID(), samPhone = makeIdentity(), squatter = makeIdentity()
            var sams = try SyncMembershipRecord.found(journal: journal, person: samOwner, identity: samPhone, name: "", platform: "iOS", now: 1)
            let squat = try SyncMembershipRecord.found(journal: journal, person: UUID(), identity: squatter, name: "", platform: "iOS", now: 1)
            let taken = try store.takeFollowed(sams)
            #expect(taken)
            let tablet = makeIdentity()
            try sams.admit(
                tablet.device, signingKey: tablet.signingKey.publicKey.rawRepresentation,
                agreementKey: tablet.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: samPhone, now: 2,
            )
            let later = try store.takeFollowed(sams)
            #expect(later)
            let again = try store.takeFollowed(sams)
            #expect(!again)
            let squatted = try store.takeFollowed(squat)
            #expect(squatted)
            #expect(store.followedRecord(anchor: sams.anchor)?.statements.count == 2)
            #expect(store.followedRecord(anchor: squat.anchor)?.statements.count == 1)
            let file = store.directory.appending(path: "followed/\(journal.uuidString).\(sams.anchor).record")
            try Data("{".utf8).write(to: file)
            #expect(throws: SyncMembershipStore.Unreadable.self) { try store.takeFollowed(sams) }
        }
    }
}
