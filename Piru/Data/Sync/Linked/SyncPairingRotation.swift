import CryptoKit
import Foundation

/// An owner device's word that the owner's pairing key under `identity` is now `key`: what the
/// people linked with the owner take in place of the key they paired with, once a device left the
/// owner's journal with the old one (``ShareIdentityStore/rotate(profileID:)``).
///
/// It is signed by the rotating device's Ed25519 key, and taken only when the owner's membership
/// record, as the person's device follows it, holds that device active: the departed device holds
/// the old pairing key, so nothing sealed with that key alone could prove a new one.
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
    /// big-endian bytes and the key.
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
        self.init(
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
    /// `record`: this one is signed there, and `held` is not, is of a lower epoch, or of the same
    /// epoch with lower key bytes. So two rotations arriving in either order leave the same one
    /// taken, and a rotation the departed device signed before its removal was known gives way to
    /// the next one signed by a device still active.
    func replaces(_ held: Self?, in record: SyncMembershipRecord.Resolved) -> Bool {
        guard isSigned(in: record), held != self else { return false }
        guard let held, held.identity == identity, held.isSigned(in: record) else { return true }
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

/// A person's device that proved it holds one of the owner's pairing keys: a link message it
/// sealed to that key opened (``SyncPersonLink/Message/holds(_:)`` or any other), a share file
/// it sealed to it opened, or it was added after the key was current.
nonisolated struct SyncPairingAcknowledgment: Codable, Hashable, Sendable {
    /// The person's id.
    let person: UUID
    /// The owner's X25519 public key they hold, raw.
    let key: Data
}

/// The acknowledgments the owner's devices know of, kept in the Keychain, this device only, and
/// exchanged among the owner's active devices (``SyncControlEnvelope`` `acknowledged`) as a union:
/// once a person holds the owner's current key, every owner device stops reading and sealing
/// under the keys it replaced.
nonisolated struct SyncPairingAcknowledgments: Sendable {
    static let shared = SyncPairingAcknowledgments(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-pairings", account: "acknowledged", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// The most acknowledgments kept: the earliest taken go first.
    static let maxCount = 1024

    /// Every acknowledgment kept, the earliest first. Empty while the Keychain cannot be read.
    var all: [SyncPairingAcknowledgment] {
        guard let data = try? storage.read() else { return [] }
        return (try? JSONDecoder().decode([SyncPairingAcknowledgment].self, from: data)) ?? []
    }

    /// What identifies a list of acknowledgments as sent: SHA-256 over its sorted-key JSON.
    static func digest(_ acknowledgments: [SyncPairingAcknowledgment]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try Data(SHA256.hash(data: encoder.encode(acknowledgments)))
    }

    /// Whether `person` holds the owner's key `key`.
    func holds(_ person: UUID, key: Data) -> Bool {
        all.contains(SyncPairingAcknowledgment(person: person, key: key))
    }

    /// Keeps that `person` holds `key`. Answers whether it was new.
    @discardableResult
    func record(_ person: UUID, key: Data) throws -> Bool {
        try take([SyncPairingAcknowledgment(person: person, key: key)])
    }

    /// Keeps every one of `acknowledgments` not kept yet, past ``maxCount`` none. Answers whether
    /// anything was new.
    @discardableResult
    func take(_ acknowledgments: [SyncPairingAcknowledgment]) throws -> Bool {
        guard acknowledgments.count <= Self.maxCount else { return false }
        let kept = all
        var seen = Set(kept)
        let new = acknowledgments.filter { $0.key.count == 32 && seen.insert($0).inserted }
        guard !new.isEmpty else { return false }
        try storage.write(JSONEncoder().encode(Array((kept + new).suffix(Self.maxCount))))
        return true
    }
}

nonisolated extension ShareIdentityStore {
    /// `profileID`'s identity under the key `person` holds: the current one once they acknowledged
    /// it (or when it was never rotated), else the oldest it was rotated out of. What the check code
    /// two paired phones compare is computed from.
    func identity(heldBy person: UUID, profileID: UUID, acknowledgments: SyncPairingAcknowledgments = .shared) -> ShareIdentity? {
        guard let current = existingIdentity(for: profileID) else { return nil }
        guard let oldest = retiredIdentities(for: profileID).first,
              !acknowledgments.holds(person, key: current.publicKey.rawRepresentation)
        else { return current }
        return oldest
    }
}

/// The rotations a person's device took of the owners it is paired with, kept in the Keychain, this
/// device only: each owner's statement in force, and the keys it replaced, so a pairing another of
/// the person's devices sent with a replaced key is read under the new one.
nonisolated struct SyncTakenRotations: Sendable {
    static let shared = SyncTakenRotations(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-pairings", account: "rotations", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// One owner's rotation in force here.
    struct Taken: Codable, Hashable, Sendable {
        let rotation: SyncPairingRotation
        /// The keys it replaced, raw.
        let replaced: [Data]
    }

    /// The most owners kept, and replaced keys per owner.
    static let maxCount = 256

    /// Every rotation taken, by the owner's person id. Empty while the Keychain cannot be read.
    var all: [UUID: Taken] {
        guard let data = try? storage.read() else { return [:] }
        return (try? JSONDecoder().decode([UUID: Taken].self, from: data)) ?? [:]
    }

    /// The rotation in force for `person`.
    func rotation(for person: UUID) -> SyncPairingRotation? {
        all[person]?.rotation
    }

    /// The key to use for `person` in place of `key`: the rotated one when a rotation replaced
    /// `key`, else `key`.
    func current(for person: UUID, key: Data) -> Data {
        guard let taken = all[person], taken.replaced.contains(key) else { return key }
        return taken.rotation.key
    }

    /// Keeps `rotation` in force for its owner, with `replaced` added to the keys rotations of
    /// theirs replaced.
    func take(_ rotation: SyncPairingRotation, replacing replaced: [Data]) throws {
        var kept = all
        guard kept[rotation.identity] != nil || kept.count < Self.maxCount else { return }
        var keys = kept[rotation.identity]?.replaced ?? []
        for key in replaced where !keys.contains(key) {
            keys.append(key)
        }
        keys.removeAll { $0 == rotation.key }
        kept[rotation.identity] = Taken(rotation: rotation, replaced: Array(keys.suffix(Self.maxCount)))
        try storage.write(JSONEncoder().encode(kept))
    }
}

/// What this device keeps of pairing key rotations beside the membership records: the removed
/// devices it rotated its key for (`pairings.rotated`), the rotation it last announced to each
/// device of a person linked with the owner (`rotation.sent`), and the acknowledgments it last
/// sent each of the owner's other devices (`acknowledged.sent`).
nonisolated extension SyncMembershipStore {
    private var rotatedFile: URL {
        directory.appending(path: "pairings.rotated")
    }

    private var rotationSentFile: URL {
        directory.appending(path: "rotation.sent")
    }

    private var acknowledgedSentFile: URL {
        directory.appending(path: "acknowledged.sent")
    }

    /// The removed devices this device rotated its pairing key for.
    var rotatedFor: Set<SyncDeviceID> {
        (try? Data(contentsOf: rotatedFile)).flatMap { try? JSONDecoder().decode(Set<SyncDeviceID>.self, from: $0) } ?? []
    }

    func setRotated(for devices: Set<SyncDeviceID>) throws {
        try write(rotatedFor.union(devices), to: rotatedFile)
    }

    /// A rotation as last announced to one device: its key and when, in milliseconds.
    struct RotationSent: Codable, Hashable, Sendable {
        let key: Data
        let at: Int64
    }

    /// Those of `devices` that were not sent the rotation to `key`, or were sent it at least
    /// `resend` milliseconds before `now`.
    func rotationOwed(_ key: Data, to devices: [SyncDeviceID], now: Int64, resend: Int64) -> [SyncDeviceID] {
        let sent = rotationsSent
        return devices.filter { device in sent[device].map { $0.key != key || now - $0.at >= resend } ?? true }
    }

    func rotationSent(_ key: Data, to devices: [SyncDeviceID], now: Int64) throws {
        var sent = rotationsSent
        for device in devices {
            sent[device] = RotationSent(key: key, at: now)
        }
        try write(sent, to: rotationSentFile)
    }

    private var rotationsSent: [SyncDeviceID: RotationSent] {
        (try? Data(contentsOf: rotationSentFile)).flatMap { try? JSONDecoder().decode([SyncDeviceID: RotationSent].self, from: $0) } ?? [:]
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
        (try? Data(contentsOf: acknowledgedSentFile)).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}
