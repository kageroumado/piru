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
    mutating func admit(_ identity: SyncIdentity, by admitter: SyncIdentity, now: Int64) throws {
        try admit(
            identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
            by: admitter, now: now,
        )
    }

    /// An admission signed by `key` directly, past the app's checks, with `seen` as given.
    @discardableResult
    mutating func forgeAdmission(
        of identity: SyncIdentity, with key: SyncAdmissionKey, person: UUID, seen: [String]? = nil,
    ) throws -> Bool {
        try insert(SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: identity.device, signer: key.publicKeys.signer, person: person,
            signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", at: 9,
            seen: seen ?? statements.keys.sorted(),
        ), with: key.signingKey))
    }
}

@Suite("Sync admission key")
struct SyncAdmissionKeyTests {
    let owner = UUID()
    let journal = UUID()

    private func founded(by founder: SyncIdentity, key: SyncAdmissionKey?) throws -> SyncMembershipRecord {
        try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: founder, name: "Mac", platform: "macOS",
            admission: key?.publicKeys, now: 1,
        )
    }

    @Test
    func `An admission signed by the key the founding statement names counts`() throws {
        let a = makeIdentity(), b = makeIdentity(), key = SyncAdmissionKey.random()
        var record = try founded(by: a, key: key)
        #expect(try record.resolve().admissionKeys.keys.sorted() == [key.publicKeys.signer])
        try record.admit(b, name: "Phone", platform: "iOS", with: key, now: 2)
        let resolved = try record.resolve()
        #expect(resolved.active.map(\.device) == [a.device, b.device])
        #expect(resolved.members[b.device]?.addedBy == key.publicKeys.signer)
        #expect(resolved.membership.devices[b.device]?.person == owner)
        #expect(resolved.membership.devices[key.publicKeys.signer] == nil)

        // Every arrival order resolves the same, and so does the record after travelling.
        let decoded = try JSONDecoder().decode(SyncMembershipRecord.self, from: JSONEncoder().encode(record))
        #expect(try decoded.resolve() == resolved)
    }

    @Test
    func `A key no statement names, or one for another person, admits nothing`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        let key = SyncAdmissionKey.random(), stranger = SyncAdmissionKey.random()
        let unkeyed = try founded(by: a, key: nil)
        #expect(throws: SyncMembershipRecord.SignError.notAMember) {
            var copy = unkeyed
            try copy.admit(b, name: "", platform: "iOS", with: key, now: 2)
        }
        var record = try founded(by: a, key: key)
        let storedStranger = try record.forgeAdmission(of: b, with: stranger, person: owner)
        #expect(!storedStranger)
        try record.forgeAdmission(of: c, with: key, person: UUID())
        #expect(try record.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `An admission key signs admissions only`() throws {
        let a = makeIdentity(), b = makeIdentity(), key = SyncAdmissionKey.random()
        var record = try founded(by: a, key: key)
        try record.admit(b, name: "", platform: "iOS", with: key, now: 2)
        let removal = try SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: a.device, signer: key.publicKeys.signer, at: 3,
            seen: record.statements.keys.sorted(),
        ), with: key.signingKey)
        let stored = record.insert(removal)
        #expect(!stored)
        // An id shaped like an admission key's is never a device.
        let shaped = SyncIdentity(
            device: SyncAdmissionKey.random().publicKeys.signer, signingKey: b.signingKey, agreementKey: b.agreementKey,
        )
        #expect(shaped.device.isAdmissionKey && !a.device.isAdmissionKey)
        try? record.admit(shaped, by: a, now: 4)
        #expect(try record.resolve().active.map(\.device) == [a.device, b.device])
    }

    @Test
    func `After a removal and a rekey, the old key's later admissions do not count, the new key's do`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity(), e = makeIdentity()
        let old = SyncAdmissionKey.random(), new = SyncAdmissionKey.random()
        var record = try founded(by: a, key: old)
        try record.admit(b, name: "", platform: "iOS", with: old, now: 2)
        let beforeRemoval = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)
        try record.rekey(to: new.publicKeys, by: a, now: 3)
        #expect(try record.resolve().admissionKeys.keys.sorted() == [new.publicKeys.signer])

        #expect(throws: SyncMembershipRecord.SignError.notAMember) {
            var copy = record
            try copy.admit(c, name: "", platform: "iOS", with: old, now: 4)
        }
        // The old key after the removal, and backdated to before it.
        try record.forgeAdmission(of: c, with: old, person: owner)
        try record.forgeAdmission(of: d, with: old, person: owner, seen: beforeRemoval)
        try record.admit(e, name: "", platform: "iOS", with: new, now: 5)

        let resolved = try record.resolve()
        #expect(resolved.members[c.device] == nil)
        #expect(resolved.members[d.device] == nil)
        #expect(resolved.active.map(\.device).sorted() == [a.device, e.device].sorted())
        #expect(resolved.members[b.device]?.removed == true)

        let decoded = try JSONDecoder().decode(SyncMembershipRecord.self, from: JSONEncoder().encode(record))
        #expect(try decoded.resolve() == resolved)
    }

    @Test
    func `A removal that names no new key revokes the old one`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), key = SyncAdmissionKey.random()
        var record = try founded(by: a, key: key)
        try record.admit(b, by: a, now: 2)
        try record.remove(b.device, by: a, now: 3)
        #expect(try record.resolve().admissionKeys.isEmpty)
        try record.forgeAdmission(of: c, with: key, person: owner)
        #expect(try record.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `What the key admitted before the removal saw it stands`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity()
        let old = SyncAdmissionKey.random()
        var record = try founded(by: a, key: old)
        try record.admit(b, name: "", platform: "iOS", with: old, now: 2)
        try record.admit(c, by: a, now: 3)
        try record.remove(c.device, by: a, now: 4)
        #expect(try record.resolve().active.map(\.device) == [a.device, b.device])
    }

    @Test
    func `A device that admitted itself with the key is removed like any other`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), key = SyncAdmissionKey.random()
        var record = try founded(by: a, key: key)
        try record.admit(b, name: "", platform: "iOS", with: key, now: 2)
        // It is a member: it admits by its own signature, and removes.
        try record.admit(c, by: b, now: 3)
        #expect(try record.resolve().members[c.device]?.addedBy == b.device)

        let new = SyncAdmissionKey.random()
        try record.remove(b.device, by: a, now: 4)
        try record.rekey(to: new.publicKeys, by: a, now: 4)
        let resolved = try record.resolve()
        #expect(resolved.members[b.device]?.removed == true)
        #expect(resolved.isActive(c.device))
        #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            var copy = record
            try copy.admit(b, name: "", platform: "iOS", with: new, now: 5)
        }
    }

    @Test
    func `A removed device that kept the key cannot readmit itself under a new id`() throws {
        let a = makeIdentity(), b = makeIdentity(), key = SyncAdmissionKey.random()
        var record = try founded(by: a, key: key)
        try record.admit(b, name: "", platform: "iOS", with: key, now: 2)
        let bSaw = record.statements.keys.sorted()
        try record.remove(b.device, by: a, now: 3)

        let bAgain = makeIdentity()
        // With the key, as though it had not heard of the removal and as though it had...
        try record.forgeAdmission(of: bAgain, with: key, person: owner, seen: bSaw)
        let bOnceMore = makeIdentity()
        try record.forgeAdmission(of: bOnceMore, with: key, person: owner)
        // ...and by its own signature.
        try record.insert(SignedSyncMembershipStatement.sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: SyncDeviceID(), signer: b.device, person: owner,
            signingKey: makeIdentity().signingKey.publicKey.rawRepresentation,
            agreementKey: makeIdentity().agreementKey.publicKey.rawRepresentation, at: 4, seen: bSaw,
        ), with: b.signingKey))
        #expect(try record.resolve().active.map(\.device) == [a.device])
    }

    @Test
    func `Concurrent rekeys after concurrent removals leave both new keys current`() throws {
        let a = makeIdentity(), b = makeIdentity(), c = makeIdentity(), d = makeIdentity()
        let k0 = SyncAdmissionKey.random(), k1 = SyncAdmissionKey.random(), k2 = SyncAdmissionKey.random()
        var record = try founded(by: a, key: k0)
        try record.admit(b, by: a, now: 2)
        try record.admit(c, by: a, now: 3)
        var other = record
        try record.remove(c.device, by: a, now: 4)
        try record.rekey(to: k1.publicKeys, by: a, now: 4)
        try other.remove(c.device, by: b, now: 4)
        try other.rekey(to: k2.publicKeys, by: b, now: 4)
        record.merge(other)
        let keys = try record.resolve().admissionKeys.keys
        #expect(Set(keys) == [k1.publicKeys.signer, k2.publicKeys.signer])
        try record.admit(d, name: "", platform: "iOS", with: k2, now: 5)
        #expect(try record.resolve().isActive(d.device))
    }
}

@Suite("Sync same account")
struct SyncSameAccountTests {
    let owner = UUID()
    let journal = UUID()

    private func store() -> SyncMembershipStore {
        SyncMembershipStore(stateDirectory: FileManager.default.temporaryDirectory.appending(path: "same-account-\(UUID().uuidString)"))
    }

    @Test
    func `A journal that lists only this device's earlier ids has no other device`() throws {
        let account = InMemorySecretStorage(), keychain = InMemorySecretStorage()
        let members = store()
        defer { try? FileManager.default.removeItem(at: members.directory.deletingLastPathComponent()) }
        // The phone founds the account's journal, then loses its sync state: a reinstall keeps
        // the Keychain, and the next start renews the identity.
        let before = try SyncIdentity.load(from: keychain)
        _ = try SyncSameAccount.foundIfNeeded(
            in: members, journal: journal, owner: owner, identity: before, name: "iPhone", platform: "iOS", now: 1,
            storage: account,
        )
        #expect(SyncIdentity.formerDevices(in: keychain) == [before.device])
        let renewed = try SyncIdentity.load(from: keychain, renew: true)
        #expect(SyncIdentity.formerDevices(in: keychain) == [before.device, renewed.device])
        #expect(try SyncIdentity.load(from: keychain).device == renewed.device)

        let usable = try #require(try SyncSameAccount.usable(in: account))
        #expect(usable.others(than: SyncIdentity.formerDevices(in: keychain)).isEmpty)
        #expect(SyncSameAccount.otherDevices(in: account, except: Set(SyncIdentity.formerDevices(in: keychain))) == 0)
        // To a device that never was that phone, it is another device.
        #expect(usable.others(than: [makeIdentity().device]).map(\.name) == ["iPhone"])

        // With a second device on the journal, that one is still another device.
        let mac = makeIdentity()
        try SyncSameAccount.refresh(SyncSameAccount.admit(mac, into: usable, name: "Mac", platform: "macOS", now: 2), in: account)
        let both = try #require(try SyncSameAccount.usable(in: account))
        #expect(both.others(than: SyncIdentity.formerDevices(in: keychain)).map(\.name) == ["Mac"])
    }

    @Test
    func `Founding leaves the key for the account, and a second device finds the journal`() throws {
        let account = InMemorySecretStorage()
        let mac = makeIdentity(), phone = makeIdentity()
        let members = store()
        defer { try? FileManager.default.removeItem(at: members.directory.deletingLastPathComponent()) }
        #expect(try SyncSameAccount.usable(in: account) == nil)
        _ = try SyncSameAccount.foundIfNeeded(
            in: members, journal: journal, owner: owner, identity: mac, name: "Mac", platform: "macOS", now: 1,
            storage: account,
        )
        let usable = try #require(try SyncSameAccount.usable(in: account))
        #expect(usable.account.journal == journal)
        #expect(SyncSameAccount.otherDevices(in: account, except: [phone.device]) == 1)
        #expect(SyncSameAccount.otherDevices(in: account, except: [mac.device]) == 0)

        let record = try SyncSameAccount.admit(phone, into: usable, name: "Phone", platform: "iOS", now: 2)
        #expect(try record.resolve().isActive(phone.device))
        #expect(SyncSameAccount.admission(of: phone.device, in: record) != nil)
        #expect(SyncSameAccount.admission(of: mac.device, in: record) == nil)
    }

    @Test
    func `Another journal's item stays, and Remove This Device takes only its own off the account`() throws {
        let account = InMemorySecretStorage()
        let first = store(), second = store()
        defer {
            for members in [first, second] {
                try? FileManager.default.removeItem(at: members.directory.deletingLastPathComponent())
            }
        }
        _ = try SyncSameAccount.foundIfNeeded(
            in: first, journal: journal, owner: owner, identity: makeIdentity(), name: "", platform: "iOS", now: 1,
            storage: account,
        )
        let other = UUID()
        _ = try SyncSameAccount.foundIfNeeded(
            in: second, journal: other, owner: owner, identity: makeIdentity(), name: "", platform: "iOS", now: 1,
            storage: account,
        )
        #expect(try SyncSameAccount.usable(in: account)?.account.journal == journal)
        SyncSameAccount.forget(other, in: account)
        #expect(try SyncSameAccount.usable(in: account)?.account.journal == journal)
        SyncSameAccount.forget(journal, in: account)
        #expect(account.stored == nil)
    }

    @Test
    func `A locked Keychain neither joins nor founds over the account's journal`() throws {
        let account = InMemorySecretStorage()
        let members = store()
        defer { try? FileManager.default.removeItem(at: members.directory.deletingLastPathComponent()) }
        _ = try SyncSameAccount.foundIfNeeded(
            in: members, journal: journal, owner: owner, identity: makeIdentity(), name: "", platform: "iOS", now: 1,
            storage: account,
        )
        let before = account.stored
        account.setDeviceLocked(true)
        #expect(throws: SyncSameAccount.ReadError.self) { try SyncSameAccount.usable(in: account) }
        #expect(SyncSameAccount.otherDevices(in: account, except: []) == 0)
        let record = try #require(try members.record(for: journal))
        SyncSameAccount.publish(record, key: .random(), to: account)
        account.setDeviceLocked(false)
        #expect(account.stored == before)
    }

    @Test
    func `A merged record reaches the account's item, keeping its key`() throws {
        let account = InMemorySecretStorage()
        let mac = makeIdentity(), phone = makeIdentity()
        let members = store()
        defer { try? FileManager.default.removeItem(at: members.directory.deletingLastPathComponent()) }
        var record = try SyncSameAccount.foundIfNeeded(
            in: members, journal: journal, owner: owner, identity: mac, name: "", platform: "iOS", now: 1, storage: account,
        )
        let key = try #require(try SyncSameAccount.usable(in: account)).key.publicKeys
        try record.admit(
            phone.device, signingKey: phone.signingKey.publicKey.rawRepresentation,
            agreementKey: phone.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: mac, now: 2,
        )
        SyncSameAccount.refresh(record, in: account)
        let usable = try #require(try SyncSameAccount.usable(in: account))
        #expect(usable.key.publicKeys == key)
        #expect(usable.resolved.active.count == 2)
    }

    /// A simulator has no second device to carry the item to, so this proves only that the real
    /// synchronizable item writes and reads back here, or that a refusal reads as no item.
    @Test
    func `The real synchronizable Keychain item round-trips or fails over to codes`() throws {
        let storage = SynchronizableKeychainStorage(
            service: "glass.kagerou.piru.sync-account.test", account: UUID().uuidString,
        )
        let data = Data("probe".utf8)
        do {
            try storage.write(data)
            #expect(try storage.read() == data)
            try storage.delete()
            #expect(try storage.read() == nil)
        } catch let SecretStorageError.failure(status) {
            // A missing entitlement or no iCloud Keychain: a status, never a crash.
            #expect(status != errSecSuccess)
            #expect(try SyncSameAccount.usable(in: storage) == nil)
        }
    }
}
