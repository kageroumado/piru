import CryptoKit
import Foundation
import os

/// A journal's admission key: what lets a device signed into the same Apple Account admit itself
/// with no code. The founding statement names it, every removal retires it, and Turn On Automatic
/// Joining names a fresh one (``SyncMembershipRecord/resolve()``, rule 6). Its private half travels
/// only in iCloud Keychain (``SyncSameAccount``); its public half is in the membership record.
nonisolated struct SyncAdmissionKey: Sendable {
    /// Signs the admissions the key makes, under the membership context, and the requests its
    /// courier makes to the relay, under the relay's.
    let signingKey: Curve25519.Signing.PrivateKey
    /// Seals a joining device's admission to the journal's devices before they know its own keys.
    let agreementKey: Curve25519.KeyAgreement.PrivateKey

    /// The halves a statement names.
    struct Public: Hashable, Sendable {
        let signingKey: Data
        let agreementKey: Data

        var signer: SyncDeviceID {
            .admission(signingKey)
        }
    }

    static func random() -> Self {
        Self(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
    }

    var publicKeys: Public {
        Public(signingKey: signingKey.publicKey.rawRepresentation, agreementKey: agreementKey.publicKey.rawRepresentation)
    }

    /// The identity a joining device sends its admission under: the key's signer id and keys. To
    /// the relay it is one more mailbox; the journal's devices open what it seals because the
    /// record names its keys.
    var courier: SyncIdentity {
        SyncIdentity(device: publicKeys.signer, signingKey: signingKey, agreementKey: agreementKey)
    }

    /// The journal's devices' view of the courier: whom they accept a sealed admission from.
    static func courier(_ key: SyncMembershipRecord.AdmissionKey, owner: UUID) -> SyncMembership.Device {
        SyncMembership.Device(person: owner, signingKey: key.signingKey, agreementKey: key.agreementKey)
    }
}

extension SyncDeviceID {
    /// The id an admission key signs under: the first 16 bytes of
    /// `SHA-256("glass.kagerou.piru.sync.admission.v1\n" ‖ key)` as a version 8 UUID. A device
    /// makes its own id with `UUID()`, version 4, so the two never meet.
    nonisolated static func admission(_ signingKey: Data) -> Self {
        var bytes = Array(SHA256.hash(data: Data("glass.kagerou.piru.sync.admission.v1\n".utf8) + signingKey).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15],
        ))
        return Self(uuid)
    }

    /// Whether this id is an admission key's rather than a device's.
    nonisolated var isAdmissionKey: Bool {
        rawValue.uuid.6 >> 4 == 8
    }
}

extension SyncMembershipStatement {
    /// The signer ids this statement names a signing key for: the device it founds or admits,
    /// and the admission key a founding statement or rekey makes current.
    nonisolated var namedSigners: [SyncDeviceID] {
        var signers = [device]
        if kind == .found || kind == .rekey, let admissionKey {
            signers.append(.admission(admissionKey))
        }
        return signers
    }
}

/// What iCloud Keychain carries to the account's other Apple devices: the journal, its admission
/// key, and its membership record, which names the journal's devices and their public keys.
/// Nothing in it is secret beyond the key.
nonisolated struct SyncAccountJournal: Codable, Sendable {
    let journal: UUID
    let signingKey: Data
    let agreementKey: Data
    let record: SyncMembershipRecord
}

/// Joining on one Apple Account (relay protocol, "Joining", same account). The device that founds
/// a journal makes its admission key and leaves it in iCloud Keychain beside the record. A device
/// that turns sync on with no journal of its own and finds that item signs its own admission with
/// the key, sends the record to the journal's devices sealed from the key's courier, and waits:
/// each device that merges the admission sends it a welcome, and catch-up runs as after a code.
nonisolated enum SyncSameAccount {
    /// The item every device of the account on one server shares: synchronizable, readable after
    /// first unlock. Each server has its own item, named by the server's address, and a device
    /// reads only the item of the server it uses: a journal on one server is never offered to,
    /// joined from or written over by a device on another. Piru's server keeps the name
    /// `journal`.
    static var storage: any SecretStorage {
        #if os(Android)
            // Android's stand-in Keychain keeps items on the device; Block Store is not wired up.
            NoSecretStorage()
        #else
            switch SyncServerChoice.inUse {
            case .piru: SynchronizableKeychainStorage(service: service, account: "journal")
            case let .own(host): SynchronizableKeychainStorage(service: service, account: host.name)
            case nil: NoSecretStorage()
            }
        #endif
    }

    private static let service = "glass.kagerou.piru.sync-account"

    /// The account's journal when its key still admits: the item decodes, its record resolves,
    /// and the key is one of the record's current admission keys.
    struct Usable: Sendable {
        let account: SyncAccountJournal
        let key: SyncAdmissionKey
        let resolved: SyncMembershipRecord.Resolved

        /// The journal's active devices that are other devices: `own` are the ids this device
        /// has signed under (``SyncIdentity/formerDevices(in:)``). A device that holds no record
        /// of the journal and finds only its own earlier ids here is the journal's last device
        /// after a reinstall or a reset, and nobody holds the journal.
        func others(than own: some Collection<SyncDeviceID>) -> [SyncMembershipRecord.Member] {
            let own = Set(own)
            return resolved.active.filter { !own.contains($0.device) }
        }
    }

    enum ReadError: Error {
        /// The Keychain is locked: the item may be there. Neither join nor found until it opens.
        case locked
    }

    /// This device has no account-wide Keychain, so it can leave no admission key for the account.
    struct NoAccountKeychain: Error {}

    /// Whether this platform has an account-wide Keychain to leave the key in.
    static var isAvailable: Bool {
        !(storage is NoSecretStorage)
    }

    /// The usable item, or `nil` when there is none, it does not decode, or its key no longer
    /// admits. Any Keychain failure other than a lock reads as no item, so sync falls back to codes.
    static func usable(in storage: any SecretStorage = storage) throws(ReadError) -> Usable? {
        let data: Data?
        do {
            data = try storage.read()
        } catch .deviceLocked {
            throw .locked
        } catch {
            return nil
        }
        guard let data, let account = try? JSONDecoder().decode(SyncAccountJournal.self, from: data),
              account.record.journal == account.journal,
              let signingKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: account.signingKey),
              let agreementKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: account.agreementKey),
              let resolved = try? account.record.resolve()
        else { return nil }
        let key = SyncAdmissionKey(signingKey: signingKey, agreementKey: agreementKey)
        let current = key.publicKeys
        guard let named = resolved.admissionKeys[current.signer], named.signingKey == current.signingKey,
              named.agreementKey == current.agreementKey
        else { return nil }
        return Usable(account: account, key: key, resolved: resolved)
    }

    /// How many active devices the account's journal has besides `devices`: what turning the switch on
    /// joins. Zero when there is no usable item.
    static func otherDevices(in storage: any SecretStorage = storage, except devices: Set<SyncDeviceID>) -> Int {
        guard let usable = try? usable(in: storage) else { return 0 }
        return usable.others(than: devices).count
    }

    /// Whether the account's devices join another journal than `journal`: the account's item
    /// names another journal whose key still admits. A Keychain that cannot be read answers no.
    static func joinsAnotherJournal(than journal: UUID, in storage: any SecretStorage = storage) -> Bool {
        guard let usable = try? usable(in: storage) else { return false }
        return usable.account.journal != journal
    }

    /// Leaves `key` and `record` for the account's other devices: after founding a journal, and
    /// after turning automatic joining back on. Writes over an item for the same journal, an
    /// unusable one, or none; when `replacingOtherJournal` is false, an item naming another
    /// journal whose key still admits stays, since that is the journal the account's devices join.
    static func publish(
        _ record: SyncMembershipRecord, key: SyncAdmissionKey, to storage: any SecretStorage = storage,
        replacingOtherJournal: Bool = false,
    ) {
        do {
            if let existing = try usable(in: storage), !replacingOtherJournal, existing.account.journal != record.journal {
                return
            }
        } catch {
            return
        }
        write(SyncAccountJournal(
            journal: record.journal, signingKey: key.signingKey.rawRepresentation,
            agreementKey: key.agreementKey.rawRepresentation, record: record,
        ), to: storage)
    }

    /// Merges `record` into the item when it names the same journal, so a device joining later
    /// starts from the devices as they stand. The key in the item stays.
    static func refresh(_ record: SyncMembershipRecord, in storage: any SecretStorage = storage) {
        guard let data = try? storage.read(), let account = try? JSONDecoder().decode(SyncAccountJournal.self, from: data),
              account.journal == record.journal
        else { return }
        var merged = account.record
        guard merged.merge(record) else { return }
        write(SyncAccountJournal(
            journal: account.journal, signingKey: account.signingKey, agreementKey: account.agreementKey, record: merged,
        ), to: storage)
    }

    /// Remove This Device: the journal this device leaves stops being the account's, so the next one it
    /// founds is. With `founding`, only the item whose record starts from that anchor goes.
    static func forget(_ journal: UUID, founding: String? = nil, in storage: any SecretStorage = storage) {
        guard let data = try? storage.read(), let account = try? JSONDecoder().decode(SyncAccountJournal.self, from: data),
              account.journal == journal, founding == nil || account.record.anchor == founding
        else { return }
        try? storage.delete()
    }

    /// The journal's record, founded by `identity` with a fresh admission key when there is none
    /// yet, and the key left for the account's other devices.
    static func foundIfNeeded(
        in members: SyncMembershipStore, journal: UUID, owner: UUID, identity: SyncIdentity, name: String,
        platform: String, now: Int64, storage: any SecretStorage = storage,
    ) throws -> SyncMembershipRecord {
        let key = SyncAdmissionKey.random()
        let (record, founded) = try members.foundIfNeeded(
            journal: journal, owner: owner, identity: identity, name: name, platform: platform,
            admission: key.publicKeys, now: now,
        )
        if founded {
            publish(record, key: key, to: storage)
        }
        return record
    }

    /// Removes `device` and pauses automatic joining: the removal retires every admission key
    /// before it and names none, and the item takes the record with its key now retired. A
    /// removed device still signed into the account finds no key that admits, until someone
    /// turns automatic joining on again (``resumeJoining(journal:in:by:now:storage:)``).
    ///
    /// An Android device that joined by code has no iCloud Keychain and so never held the key:
    /// after its removal joining goes on, with a fresh key, when it was on before. The platform
    /// is the device's own word, so a device the key itself admitted pauses joining whatever
    /// platform it named. The fresh key is signed only where `storage` can carry its private
    /// half to the account: removed from an Android device, joining pauses until an Apple
    /// device turns it on again.
    static func remove(
        _ device: SyncDeviceID, journal: UUID, in members: SyncMembershipStore, by identity: SyncIdentity, now: Int64,
        storage: any SecretStorage = storage,
    ) throws {
        let before = try members.record(for: journal)
        let record = try members.remove(device, journal: journal, by: identity, now: now)
        refresh(record, in: storage)
        guard !(storage is NoSecretStorage), let before, admission(of: device, in: before) == nil,
              let resolved = try? before.resolve(),
              !resolved.admissionKeys.isEmpty, resolved.members[device]?.platform == platformOutsideTheAccount
        else { return }
        try resumeJoining(journal: journal, in: members, by: identity, now: now + 1, storage: storage)
    }

    /// Removes those of `devices` that are still active in the journal on `identity`'s
    /// signature: this device's own earlier ids (``SyncIdentity/formerDevices(in:)``), which a
    /// reinstall or a reset left behind as a device that never acknowledges a batch. Automatic
    /// joining stays as it was: a removal retires the journal's admission keys, so when one was
    /// current a rekey names a fresh one and leaves it for the account's devices. While a key
    /// is current and `storage` cannot carry a fresh one (no account Keychain, or another
    /// journal's key holds the account's item), nothing is removed, since joining would pause.
    /// Answers the ids removed. Throws ``ReadError/locked`` before signing anything while the
    /// Keychain is locked.
    @discardableResult
    static func removeFormer(
        _ devices: [SyncDeviceID], journal: UUID, in members: SyncMembershipStore, by identity: SyncIdentity,
        now: Int64, storage: any SecretStorage = storage,
    ) throws -> [SyncDeviceID] {
        guard let before = try members.record(for: journal) else { return [] }
        let resolved = try before.resolve()
        let former = devices.filter { $0 != identity.device && resolved.isActive($0) }
        guard !former.isEmpty, resolved.isActive(identity.device) else { return [] }
        let joining = !resolved.admissionKeys.isEmpty
        if joining {
            guard !(storage is NoSecretStorage) else { return [] }
            if let existing = try usable(in: storage), existing.account.journal != journal { return [] }
        }
        var at = now
        var record = before
        for device in former {
            record = try members.remove(device, journal: journal, by: identity, now: at, owingNotice: false)
            at += 1
        }
        if joining {
            try resumeJoining(journal: journal, in: members, by: identity, now: at, storage: storage)
        } else {
            refresh(record, in: storage)
        }
        return former
    }

    /// The platform name (``SyncDeviceInfo/platform``) of devices that cannot hold the account's item.
    static let platformOutsideTheAccount = "Android"

    /// Turn On Automatic Joining: names a fresh admission key on `identity`'s signature and
    /// leaves it, with the record, for the account's other devices. Checks Keychain availability
    /// before signing the rekey so a locked Keychain or (when `replacingOtherJournal` is false)
    /// another active account journal never leaves behind a signed key whose private half was
    /// dropped.
    static func resumeJoining(
        journal: UUID, in members: SyncMembershipStore, by identity: SyncIdentity, now: Int64,
        storage: any SecretStorage = storage, replacingOtherJournal: Bool = false,
    ) throws {
        // A key named in the record and kept nowhere would read as joining on, with no device able to join.
        guard !(storage is NoSecretStorage) else { throw NoAccountKeychain() }
        let existing = try usable(in: storage)
        if !replacingOtherJournal, let existing, existing.account.journal != journal {
            return
        }
        let key = SyncAdmissionKey.random()
        let record = try members.rekey(journal: journal, to: key.publicKeys, by: identity, now: now)
        publish(record, key: key, to: storage, replacingOtherJournal: replacingOtherJournal)
    }

    /// Whether automatic joining is paused in `resolved`: a removal retired the journal's
    /// admission key and no key is current.
    static func isPaused(_ resolved: SyncMembershipRecord.Resolved) -> Bool {
        resolved.admissionKeys.isEmpty && !resolved.retiredKeys.isEmpty
    }

    /// Signs `identity` into the account's journal with its key: the record this device joins with.
    static func admit(
        _ identity: SyncIdentity, into usable: Usable, name: String, platform: String, now: Int64,
    ) throws -> SyncMembershipRecord {
        var record = usable.account.record
        try record.admit(identity, name: name, platform: platform, with: usable.key, now: now)
        return record
    }

    /// The id of the statement that admitted `device` on an admission key's signature: what that
    /// device's welcome is bound to. Deterministic order, preferring a standing admission.
    static func admission(of device: SyncDeviceID, in record: SyncMembershipRecord) -> String? {
        let matching = record.statements.keys.sorted().filter { id in
            guard let statement = record.statements[id]?.statement else { return false }
            return statement.kind == .admit && statement.device == device && statement.signer.isAdmissionKey
        }
        if let resolved = try? record.resolve(),
           let standing = matching.first(where: { resolved.standing.contains($0) }) {
            return standing
        }
        return matching.first
    }

    private static let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    private static func write(_ account: SyncAccountJournal, to storage: any SecretStorage) {
        guard let data = try? JSONEncoder().encode(account) else { return }
        do {
            try storage.write(data)
        } catch {
            log.error("Account journal not saved to Keychain (\(data.count, privacy: .public) B): \(String(describing: error), privacy: .public)")
        }
    }
}

/// Stores nothing: where no account-wide Keychain exists, every read finds no item.
nonisolated struct NoSecretStorage: SecretStorage {
    func read() throws(SecretStorageError) -> Data? {
        nil
    }

    func write(_: Data) throws(SecretStorageError) {}

    func delete() throws(SecretStorageError) {}
}
