import CryptoKit
import Foundation

/// An owner device's word that the owner's pairing key under `identity` is now `key`: what the
/// people linked with the owner take in place of the key they paired with, once a device left the
/// owner's journal with the old one (``ShareIdentityStore/rotate(profileID:now:)``).
///
/// It is signed by the rotating device's Ed25519 key, and taken only while the owner's membership
/// record, as the person's device follows it, holds that device active: the departed device holds
/// the old pairing key, so nothing sealed with that key alone could prove a new one. A statement
/// taken from a device the record later shows removed stops standing
/// (``SyncTakenRotations/standing(_:record:)``), and the next one an active device signs replaces it.
nonisolated struct SyncPairingRotation: Codable, Hashable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.pairing-rotation.v1\n".utf8)

    /// The person id the owner is paired as.
    let identity: UUID
    /// The owner's journal, whose record holds the signing device.
    let journal: UUID
    /// How many times the key under `identity` was rotated.
    let epoch: Int
    /// The new X25519 public key, raw.
    let key: Data
    /// The rotating device.
    let device: SyncDeviceID
    /// Its Ed25519 signature over ``signingContext``, the identity, the journal, the epoch as 8
    /// big-endian bytes and the key. Ed25519 signatures from CryptoKit are randomized, so two
    /// signings of one statement differ here alone (``sameStatement(as:)``).
    let signature: Data

    private static func signed(identity: UUID, journal: UUID, epoch: Int, key: Data) -> Data {
        var data = signingContext
        withUnsafeBytes(of: identity.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: journal.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(max(epoch, 0)).bigEndian) { data.append(contentsOf: $0) }
        data.append(key)
        return data
    }

    /// `pairing`'s current key, announced by `device` for the journal `journal`.
    init(pairing: ShareIdentity, epoch: Int, journal: UUID, device: SyncIdentity) throws {
        let key = pairing.publicKey.rawRepresentation
        try self.init(
            identity: pairing.personID, journal: journal, epoch: epoch, key: key, device: device.device,
            signature: device.signingKey.signature(for: Self.signed(identity: pairing.personID, journal: journal, epoch: epoch, key: key)),
        )
    }

    init(identity: UUID, journal: UUID, epoch: Int, key: Data, device: SyncDeviceID, signature: Data) {
        self.identity = identity
        self.journal = journal
        self.epoch = epoch
        self.key = key
        self.device = device
        self.signature = signature
    }

    /// Whether `other` states the same: the same identity, epoch and key, whoever signed it and
    /// however.
    func sameStatement(as other: Self) -> Bool {
        identity == other.identity && epoch == other.epoch && key == other.key
    }

    /// Whether `record`, the owner's journal's, holds the signing device as an active device of
    /// its owner, and the device signed this with the key the record holds for it.
    func isSigned(in record: SyncMembershipRecord.Resolved) -> Bool {
        guard record.journal == journal, epoch > 0, (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key)) != nil,
              let member = record.members[device], !member.removed, member.person == record.owner,
              let signing = try? Curve25519.Signing.PublicKey(rawRepresentation: member.signingKey)
        else { return false }
        return signing.isValidSignature(signature, for: Self.signed(identity: identity, journal: journal, epoch: epoch, key: key))
    }

    /// Whether a device that took `held` takes this one in its place, both checked against
    /// `record`: this one is signed there and states something else, and `held` is not signed
    /// there, is of a lower epoch, or of the same epoch with lower key bytes. So two rotations
    /// arriving in either order leave the same one taken, and a rotation the departed device signed
    /// before its removal was known gives way to the next one signed by a device still active.
    func replaces(_ held: Self?, in record: SyncMembershipRecord.Resolved) -> Bool {
        guard isSigned(in: record) else { return false }
        guard let held, held.identity == identity, held.isSigned(in: record) else { return true }
        if sameStatement(as: held) { return false }
        if epoch != held.epoch { return epoch > held.epoch }
        return held.key.lexicographicallyPrecedes(key)
    }

    /// What an owner device sends the devices of a person linked with the owner: the rotation,
    /// and the owner's journal's record, which the receiving device merges into the copy it
    /// follows before it checks the signature, so a removal the rotation answers is known there.
    struct Announcement: Codable, Hashable, Sendable {
        let rotation: SyncPairingRotation
        let record: SyncMembershipRecord
    }
}

nonisolated extension SyncPersonLink.Message {
    /// Whether this message, opened under a key the owner's identity was rotated out of, is taken.
    /// The departed device holds that key, and HPKE's authenticated mode lets a holder of the
    /// recipient's private key seal in any sender's name, so only what refreshes a link that
    /// already stands is: an invite for a journal `person` already shares with the owner (`linked`,
    /// this device's link for the invite's journal), and an accept whose record is the one the
    /// owner's share with them already follows (`follows`), from a device active in it
    /// (`followed`). A `holds`, `card` or `hello` is refused there.
    func isTakenOnRetiredKey(
        from person: UUID, linked: SyncLinkedJournal?, follows: String?, followed: SyncMembershipRecord.Resolved?,
    ) -> Bool {
        switch self {
        case .holds, .card, .hello:
            false
        case .invite:
            linked?.sharer == person
        case let .accept(accept):
            follows == accept.record.anchor && followed?.isActive(accept.device) == true
        }
    }
}

/// That a paired person holds one of the owner's pairing keys.
nonisolated struct SyncPairingAcknowledgment: Codable, Hashable, Sendable {
    /// The person's id.
    let person: UUID
    /// The owner's X25519 public key they hold, raw.
    let key: Data
}

/// Which pairing key each paired person holds, kept in the Keychain, this device only. A proved
/// entry is one the person's device showed (a link message or a share it sealed to the key opened
/// under it), and the owner's active devices exchange those (``SyncControlEnvelope``
/// `acknowledged`) as a union. An unproved one is what this device knows unasked: the key that was
/// current when the person was added, or when the identity was rotated and they had shown none.
nonisolated struct SyncPairingAcknowledgments: Sendable {
    static let shared = SyncPairingAcknowledgments(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-pairings", account: "acknowledged", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// The most entries kept: the earliest taken go first.
    static let maxCount = 1024

    /// The kept entries do not decode: nothing is written over them.
    struct Unreadable: Error {}

    struct Entry: Codable, Hashable, Sendable {
        let person: UUID
        let key: Data
        var proved: Bool

        var acknowledgment: SyncPairingAcknowledgment {
            SyncPairingAcknowledgment(person: person, key: key)
        }
    }

    /// Every entry kept, the earliest first. Throws when the Keychain cannot be read or what it
    /// holds does not decode.
    func entries() throws -> [Entry] {
        guard let data = try storage.read() else { return [] }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { throw Unreadable() }
        return entries
    }

    /// Every entry kept, proved or not.
    func held() throws -> Set<SyncPairingAcknowledgment> {
        try Set(entries().map(\.acknowledgment))
    }

    /// The proved entries: what the owner's other devices are told.
    func proved() throws -> [SyncPairingAcknowledgment] {
        try entries().filter(\.proved).map(\.acknowledgment)
    }

    /// What identifies a list of acknowledgments as sent: SHA-256 over its sorted-key JSON.
    static func digest(_ acknowledgments: [SyncPairingAcknowledgment]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try Data(SHA256.hash(data: encoder.encode(acknowledgments)))
    }

    /// Keeps that `person` holds `key`, proved or not. Answers whether it was new, or newly proved.
    @discardableResult
    func record(_ person: UUID, key: Data, proved: Bool = true) throws -> Bool {
        try merge([Entry(person: person, key: key, proved: proved)])
    }

    /// Keeps every one of `acknowledgments`, proved by another of the owner's devices, past
    /// ``maxCount`` none. Answers whether anything was new.
    @discardableResult
    func take(_ acknowledgments: [SyncPairingAcknowledgment]) throws -> Bool {
        guard acknowledgments.count <= Self.maxCount else { return false }
        return try merge(acknowledgments.map { Entry(person: $0.person, key: $0.key, proved: true) })
    }

    private func merge(_ incoming: [Entry]) throws -> Bool {
        var kept = try entries()
        var index = Dictionary(kept.enumerated().map { ($1.acknowledgment, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for entry in incoming where entry.key.count == 32 {
            if let at = index[entry.acknowledgment] {
                guard entry.proved, !kept[at].proved else { continue }
                kept[at].proved = true
            } else {
                index[entry.acknowledgment] = kept.count
                kept.append(entry)
            }
            changed = true
        }
        guard changed else { return false }
        try storage.write(JSONEncoder().encode(Array(kept.suffix(Self.maxCount))))
        return true
    }
}

/// One pairing identity's keys as the owner's devices use them with each paired person after a
/// rotation: the current key, and the key each person who has not acknowledged it holds while
/// ``retiredUseMillis`` has not passed since that key was rotated out.
nonisolated struct SyncPairingKeyring: Sendable {
    /// How long after a key is rotated out it is still used with people who hold it: after that
    /// they are asked to scan the invite again.
    static let retiredUseMillis: Int64 = 30 * 24 * 3600 * 1000

    let current: ShareIdentity
    /// Every key kept that the identity was rotated out of, oldest first.
    let retired: [ShareIdentityStore.Retired]
    let held: Set<SyncPairingAcknowledgment>
    /// The time the keyring is read at, in milliseconds.
    let now: Int64

    /// `profileID`'s keyring, `nil` when it has no identity. Throws when the acknowledgments cannot
    /// be read.
    init?(profileID: UUID, identities: ShareIdentityStore, acknowledgments: SyncPairingAcknowledgments, now: Int64) throws {
        guard let current = identities.existingIdentity(for: profileID) else { return nil }
        try self.init(current: current, retired: identities.retired(for: profileID), held: acknowledgments.held(), now: now)
    }

    init(current: ShareIdentity, retired: [ShareIdentityStore.Retired], held: Set<SyncPairingAcknowledgment>, now: Int64) {
        self.current = current
        self.retired = retired
        self.held = held
        self.now = now
    }

    /// Whether ``retiredUseMillis`` passed since `key` was rotated out.
    func expired(_ key: ShareIdentityStore.Retired) -> Bool {
        now - key.at >= Self.retiredUseMillis
    }

    /// The key `person` holds: the newest key of the identity they are known to hold, else the
    /// oldest kept, and the current one when that key expired or the identity was never rotated.
    func key(heldBy person: UUID) -> ShareIdentity {
        func holds(_ key: ShareIdentity) -> Bool {
            held.contains(SyncPairingAcknowledgment(person: person, key: key.publicKey.rawRepresentation))
        }
        if holds(current) { return current }
        guard let key = retired.last(where: { holds($0.identity) }) ?? retired.first, !expired(key) else { return current }
        return key.identity
    }
}

nonisolated extension ShareIdentityStore {
    /// `profileID`'s identity under the key `person` holds (``SyncPairingKeyring/key(heldBy:)``):
    /// what the check code two paired phones compare is computed from. The current key while the
    /// acknowledgments cannot be read.
    func identity(
        heldBy person: UUID, profileID: UUID, acknowledgments: SyncPairingAcknowledgments = .shared,
        now: Int64 = HybridClock.millis(Date()),
    ) -> ShareIdentity? {
        do {
            return try SyncPairingKeyring(profileID: profileID, identities: self, acknowledgments: acknowledgments, now: now)?
                .key(heldBy: person)
        } catch {
            return existingIdentity(for: profileID)
        }
    }
}

/// The rotations a person's device took of the owners it is paired with, kept in the Keychain,
/// this device only: for each owner, the statements taken in order, each with the keys it
/// replaced, so one whose signer the owner's record later shows removed stops counting as taken
/// and the next statement from an active device replaces it.
nonisolated struct SyncTakenRotations: Sendable {
    static let shared = SyncTakenRotations(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-pairings", account: "rotations", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// One rotation taken.
    struct Step: Codable, Hashable, Sendable {
        let rotation: SyncPairingRotation
        /// Every key of the owner's it replaced here, raw.
        let replaced: [Data]
        /// The anchor of the owner's record it was checked against.
        let anchor: String
    }

    /// ``maxCount`` owners are kept already: a rotation of another is not taken.
    struct Full: Error {}

    /// The most owners kept, and steps per owner.
    static let maxCount = 256
    static let maxSteps = 16

    /// Every owner's steps, oldest first. Throws when the Keychain cannot be read or what it holds
    /// does not decode.
    func steps() throws -> [UUID: [Step]] {
        guard let data = try storage.read() else { return [:] }
        guard let steps = try? JSONDecoder().decode([UUID: [Step]].self, from: data) else {
            throw SyncPairingAcknowledgments.Unreadable()
        }
        return steps
    }

    /// The rotation in force for `person`.
    func rotation(for person: UUID) throws -> SyncPairingRotation? {
        try steps()[person]?.last?.rotation
    }

    /// The key to use for `person` in place of `key`: the one in force when a rotation replaced
    /// `key`, else `key`.
    func current(for person: UUID, key: Data) throws -> Data {
        guard let steps = try steps()[person], let last = steps.last, steps.contains(where: { $0.replaced.contains(key) })
        else { return key }
        return last.rotation.key
    }

    /// Keeps `rotation` in force for its owner, after the steps taken before. Throws ``Full`` for a
    /// new owner past ``maxCount``.
    func take(_ rotation: SyncPairingRotation, replacing replaced: [Data], anchor: String) throws {
        var kept = try steps()
        guard kept[rotation.identity] != nil || kept.count < Self.maxCount else { throw Full() }
        let step = Step(rotation: rotation, replaced: replaced, anchor: anchor)
        kept[rotation.identity] = Array(((kept[rotation.identity] ?? []) + [step]).suffix(Self.maxSteps))
        try storage.write(JSONEncoder().encode(kept))
    }

    /// Keeps `steps` for `person` in place of what was kept.
    func set(_ next: [Step], for person: UUID) throws {
        var kept = try steps()
        kept[person] = next.isEmpty ? nil : next
        try storage.write(JSONEncoder().encode(kept))
    }

    /// The steps of `steps` that stand once each is checked against the owner's record as `record`
    /// finds it (`nil`: not known here, so it stands): those whose signer is still active.
    ///
    /// The key a fallen step took stays in use: the key before it is never put back, since the
    /// removed device may hold that one too. The next rotation an active device signs replaces it
    /// (``SyncPairingRotation/replaces(_:in:)``).
    static func standing(_ steps: [Step], record: (Step) -> SyncMembershipRecord.Resolved?) -> [Step] {
        steps.filter { step in record(step).map { step.rotation.isSigned(in: $0) } ?? true }
    }
}

/// What this device keeps of pairing key rotations beside the membership records: the removed
/// devices it rotated its key for (`pairings.rotated`), the rotation it signed last
/// (`rotation.signed`), what it announced to each device of a person linked with the owner and
/// when (`rotation.sent`), the acknowledgments it last sent each of the owner's other devices
/// (`acknowledged.sent`), and the link mailboxes under rotated-out keys it deleted
/// (`inboxes.deleted`).
nonisolated extension SyncMembershipStore {
    private var rotatedFile: URL {
        directory.appending(path: "pairings.rotated")
    }

    private var signedRotationFile: URL {
        directory.appending(path: "rotation.signed")
    }

    private var rotationSentFile: URL {
        directory.appending(path: "rotation.sent")
    }

    private var acknowledgedSentFile: URL {
        directory.appending(path: "acknowledged.sent")
    }

    private var deletedInboxesFile: URL {
        directory.appending(path: "inboxes.deleted")
    }

    /// The removed devices this device rotated its pairing key for.
    var rotatedFor: Set<SyncDeviceID> {
        read(Set<SyncDeviceID>.self, from: rotatedFile) ?? []
    }

    func setRotated(for devices: Set<SyncDeviceID>) throws {
        try write(rotatedFor.union(devices), to: rotatedFile)
    }

    /// The rotation this device signed last: sent again as it is, so every copy of one
    /// announcement is the same statement under the same signature.
    var signedRotation: SyncPairingRotation? {
        read(SyncPairingRotation.self, from: signedRotationFile)
    }

    func setSignedRotation(_ rotation: SyncPairingRotation) throws {
        try write(rotation, to: signedRotationFile)
    }

    /// A rotation as announced to one device of `person`'s: its key, when it first went out and
    /// when last, in milliseconds.
    struct RotationSent: Codable, Hashable, Sendable {
        let key: Data
        let person: UUID
        let first: Int64
        let at: Int64
    }

    /// How often an announcement goes out again: every 6 hours for a week, then daily, and weekly
    /// from a month after the first, until the person's device is heard from
    /// (``restartRotation(for:now:)``).
    static func rotationDue(_ sent: RotationSent, now: Int64) -> Bool {
        let hour: Int64 = 3600 * 1000
        let age = now - sent.first
        let interval = if age < 7 * 24 * hour {
            6 * hour
        } else if age < SyncPairingKeyring.retiredUseMillis {
            24 * hour
        } else {
            7 * 24 * hour
        }
        return now - sent.at >= interval
    }

    /// Those of `devices`, each a device of the person it maps to, that are owed the rotation to
    /// `key` at `now`.
    func rotationOwed(_ key: Data, to devices: [SyncDeviceID: UUID], now: Int64) -> [SyncDeviceID] {
        let sent = rotationsSent
        return devices.keys.sorted().filter { device in
            guard let last = sent[device], last.key == key else { return true }
            return Self.rotationDue(last, now: now)
        }
    }

    func rotationSent(_ key: Data, to devices: [SyncDeviceID: UUID], now: Int64) throws {
        var sent = rotationsSent
        for (device, person) in devices {
            let first = sent[device].flatMap { $0.key == key ? $0.first : nil } ?? now
            sent[device] = RotationSent(key: key, person: person, first: first, at: now)
        }
        try write(sent, to: rotationSentFile)
    }

    /// Lets announcements to `person`'s devices that went weekly (``rotationDue(_:now:)``) start
    /// over: one of their devices was heard from. Answers whether any did.
    @discardableResult
    func restartRotation(for person: UUID, now: Int64) throws -> Bool {
        var sent = rotationsSent
        let stopped = sent.filter { $0.value.person == person && now - $0.value.first >= SyncPairingKeyring.retiredUseMillis }
        guard !stopped.isEmpty else { return false }
        for device in stopped.keys {
            sent[device] = nil
        }
        try write(sent, to: rotationSentFile)
        return true
    }

    private var rotationsSent: [SyncDeviceID: RotationSent] {
        read([SyncDeviceID: RotationSent].self, from: rotationSentFile) ?? [:]
    }

    /// Those of `devices` that were last sent acknowledgments other than those `digest` identifies.
    func acknowledgedOwed(_ digest: Data, to devices: [SyncDeviceID]) -> [SyncDeviceID] {
        let sent = acknowledgedSent
        return devices.filter { sent[$0] != digest }
    }

    func acknowledgedSent(_ digest: Data, to devices: [SyncDeviceID]) throws {
        var sent = acknowledgedSent
        for device in devices {
            sent[device] = digest
        }
        try write(sent, to: acknowledgedSentFile)
    }

    private var acknowledgedSent: [SyncDeviceID: Data] {
        read([SyncDeviceID: Data].self, from: acknowledgedSentFile) ?? [:]
    }

    /// The link mailboxes under rotated-out keys this device deleted, each named by the person and
    /// the owner's key (``deletedInbox(_:key:)``).
    var deletedInboxes: Set<String> {
        read(Set<String>.self, from: deletedInboxesFile) ?? []
    }

    func setDeletedInboxes(_ inboxes: Set<String>) throws {
        try write(inboxes, to: deletedInboxesFile)
    }

    static func deletedInbox(_ person: UUID, key: Data) -> String {
        person.uuidString + "/" + key.base64EncodedString()
    }

    private func read<Value: Decodable>(_: Value.Type, from file: URL) -> Value? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}
