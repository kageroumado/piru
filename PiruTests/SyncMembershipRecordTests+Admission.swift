import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncMembershipRecordTests {
    @Suite("Admission, removal and causal order")
    struct AdmissionTests: Founding {
        let owner = UUID()
        let journal = UUID()

        // MARK: Admission and removal

        @Test
        func `The founder is the first member, and admits others`() throws {
            let a = makeIdentity(), b = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
            let impostor = SyncIdentity(device: b.device, signingKey: Curve25519.Signing.PrivateKey(), agreementKey: b.agreementKey)
            let stored4 = try record.forge(.remove, about: a.device, keys: nil, signer: impostor)
            #expect(!stored4)
            #expect(try record.resolve().active.map(\.device) == [a.device, b.device])
            #expect(throws: SyncMembershipRecord.SignError.notAMember) {
                var copy = record
                try copy.admit(victim, by: stranger, now: 3)
            }
        }

        @Test
        func `A removed device cannot re-admit itself, under its id or a new one`() throws {
            let a = makeIdentity(), b = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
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
                try copy.admit(b, by: a, now: 4)
            }
        }

        @Test
        func `What a removed device admitted before its remover saw it stands; what it admitted after does not`() throws {
            let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: b, now: 3)
            let aSaw = record
            var bLater = record
            try bLater.admit(d, by: b, now: 4)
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
            try record.admit(b, by: a, now: 2)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            try record.remove(a.device, by: b, now: 3)
            let resolved = try record.resolve()
            #expect(!resolved.isActive(a.device))
            #expect(resolved.active.map(\.device) == [b.device])
        }

        @Test
        func `Two devices that remove each other concurrently are both removed`() throws {
            let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try full.admit(mac, by: thief, now: 2)
            try full.admit(pad, by: thief, now: 3)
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
            try record.admit(phone, by: thief, now: 2)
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
                try record.admit(device, by: a, now: Int64(2 + index))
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
            try record.admit(c, by: a, now: 2)
            try record.admit(thief, by: a, now: 3)
            let thiefSaw = record.statements.keys.sorted()
            try record.admit(b, by: a, now: 4)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            try record.remove(b.device, by: a, now: 3)
            try record.admit(c, by: a, now: 4)
            let notice = try #require(record.removalNotice(of: b.device, by: a.device))
            #expect(notice.statements.count == 3)
            #expect(notice.id(admitting: c.device) == nil)
            #expect(try !notice.resolve().isActive(b.device))
            #expect(record.removalNotice(of: c.device, by: a.device) == nil)
        }

        @Test
        func `Identical and look-alike device names are disambiguated deterministically while unique names stay untouched`() {
            func makeMember(_ name: String, platform: String = "iOS", addedAt: Int64) -> SyncMembershipRecord.Member {
                let id = SyncDeviceID()
                return SyncMembershipRecord.Member(
                    device: id, person: owner, signingKey: Data(), agreementKey: Data(),
                    name: name, platform: platform, addedBy: id, addedAt: addedAt, removed: false,
                )
            }

            let phone1 = makeMember("iPhone 17 Pro", addedAt: 100)
            let phone2 = makeMember("iPhone 17 Pro", addedAt: 200)
            let phone3 = makeMember("iphone 17 pro ", addedAt: 300)
            let mac = makeMember("Mac Studio", platform: "macOS", addedAt: 150)
            let unnamed = makeMember("   ", platform: "Android", addedAt: 250)

            let members = [phone3, mac, phone1, unnamed, phone2]
            let names = SyncMembershipRecord.Member.disambiguatedNames(in: members)
            #expect(names[phone1.device] == "iPhone 17 Pro (1)")
            #expect(names[phone2.device] == "iPhone 17 Pro (2)")
            #expect(names[phone3.device] == "iphone 17 pro (3)")
            #expect(names[mac.device] == "Mac Studio")
            #expect(names[unnamed.device] == "Android")

            // Order-independent: reversing input yields the exact same labels.
            #expect(SyncMembershipRecord.Member.disambiguatedNames(in: members.reversed()) == names)
            #expect(
                SyncMembershipRecord.Member.sharedNameDeviceIDs(in: members)
                    == Set([phone1.device, phone2.device, phone3.device]),
            )
        }

        @Test
        func `A removed device's backdated removals of others do not count`() throws {
            let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
            var record = try founded(by: a)
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
            try record.admit(d, by: a, now: 4)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
            var onA = record, onC = record
            try onA.remove(b.device, by: a, now: 4)
            try onC.admit(d, by: c, now: 4)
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
            try record.admit(pad.identity, by: mac.identity, now: 2)
            try record.admit(phone.identity, by: mac.identity, now: 3)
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
            try record.admit(b, by: a, now: 2)
            var onB = record
            try onB.admit(c, by: b, now: 3)
            try record.remove(b.device, by: a, now: 4)
            record.merge(onB)
            #expect(try record.resolve().members[c.device] == nil)
            try record.admit(d, by: a, now: 5)
            #expect(try record.resolve().isActive(d.device))
        }

        // MARK: Causal order

        @Test
        func `A statement waits until everything it saw has arrived`() throws {
            let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
            var full = try founded(by: a)
            try full.admit(b, by: a, now: 2)
            let admitB = try #require(full.id(admitting: b.device))
            try full.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            let admitB = try #require(record.id(admitting: b.device))
            try record.admit(c, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            var onB = record
            try onB.admit(c, by: b, now: 3)
            try record.admit(d, by: a, now: 3)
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
            try record.admit(b, by: a, now: 2)
            try record.admit(c, by: a, now: 3)
            // Concurrent branches: B admits D and E; B and C remove each other; A removes D, then B;
            // the removed B backdates an admission of F.
            var onB = record, onC = record, onA = record
            try onB.admit(d, by: b, now: 4)
            onA.merge(onB)
            let bBefore = onB.statements.keys.sorted()
            try onB.admit(e, by: b, now: 5)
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
