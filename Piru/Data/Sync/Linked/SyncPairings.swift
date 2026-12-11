import CryptoKit
import Foundation

/// One pairing with a person, whole: who they are, their pairing key, and the identity the owner
/// paired as, private key included. With it any of the owner's devices names and reads the link
/// mailboxes of that pairing (``SyncPersonLink``), so a device other than the one that paired can
/// take an invite, send one, or become the person's steward.
nonisolated struct SyncPairing: Codable, Hashable, Sendable {
    /// Their person id.
    let person: UUID
    var name: String
    /// Their X25519 pairing key, raw.
    var key: Data
    /// The person id the pairing named the owner by: the identity's (``ShareIdentity/personID``).
    let identity: UUID
    /// The identity's X25519 private key that they hold, raw: what a build that reads no ``keys``
    /// pairs under.
    let privateKey: Data
    /// The key they hold, then the identity's current key, while they hold an earlier one within
    /// ``SyncPairingKeyring/retiredUseMillis`` of the rotation; `nil` while one key is all the
    /// owner's devices use with them.
    var keys: [Data]?

    /// The most pairings one device sends or keeps from one other device.
    static let maxCount = 256

    /// The pairing under `identity`, the current key. With `held`, an earlier key of the identity
    /// they hold, the pairing names that one too, and `privateKey` is it.
    init(person: UUID, name: String, key: Data, identity: ShareIdentity, held: ShareIdentity? = nil) {
        self.person = person
        self.name = name
        self.key = key
        self.identity = identity.personID
        let earlier = held.flatMap {
            $0.personID == identity.personID && $0.publicKey.rawRepresentation != identity.publicKey.rawRepresentation ? $0 : nil
        }
        privateKey = (earlier ?? identity).privateKey.rawRepresentation
        keys = earlier.map { [$0.privateKey.rawRepresentation, identity.privateKey.rawRepresentation] }
    }

    /// The identity the owner is paired as now, when the private key reads.
    var shareIdentity: ShareIdentity? {
        Self.identity(identity, keys?.last ?? privateKey)
    }

    /// The identity's earlier key the owner's devices still use with them, when there is one.
    var earlierIdentities: [ShareIdentity] {
        (keys ?? []).dropLast().compactMap { Self.identity(identity, $0) }
    }

    private static func identity(_ person: UUID, _ raw: Data) -> ShareIdentity? {
        (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)).map { ShareIdentity(personID: person, privateKey: $0) }
    }

    /// The paired person as linking reaches them through this pairing.
    var peer: SyncPairedPeer? {
        shareIdentity.map { SyncPairedPeer(person: person, key: key, name: name, identity: $0, earlier: earlierIdentities) }
    }

    /// The pairing as this device keeps it from another: its name cleaned as pairing cleans one
    /// (``PairingCode/cleanName(_:)``), or `nil` when a key does not read, it names more than one
    /// earlier key, the name is empty, or it pairs the owner with themselves.
    var cleaned: Self? {
        var copy = self
        copy.name = PairingCode.cleanName(name)
        guard person != identity, Self.identity(identity, privateKey) != nil, !copy.name.isEmpty,
              (keys ?? []).count <= 2,
              (keys ?? []).allSatisfy({ Self.identity(identity, $0) != nil }),
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key)) != nil
        else { return nil }
        return copy
    }
}

/// The pairings the owner's other devices made, as each last sent them (``SyncControlEnvelope``
/// `pairings`): kept in the Keychain, this device only and readable from the first unlock, and
/// never in a file or a backup, since each holds a private key.
///
/// Each device sends all the pairings it made itself, so what one device sent replaces everything
/// kept from it: a person it unpaired since drops out here too. A pairing is taken only from an
/// active device of the owner's own journal, as the relay authenticated the sender, and kept only
/// while that device stays one (``prune(own:)``).
nonisolated struct SyncAdoptedPairings: Sendable {
    static let shared = SyncAdoptedPairings(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-pairings", account: "adopted", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// A pairing and the owner device that made it.
    struct Adopted: Codable, Hashable, Sendable {
        let source: SyncDeviceID
        let pairing: SyncPairing
    }

    /// Every pairing kept, ordered by source device, then person. Empty while the Keychain cannot
    /// be read.
    var all: [Adopted] {
        guard let data = try? storage.read(), let kept = try? JSONDecoder().decode([Adopted].self, from: data) else { return [] }
        return kept
    }

    /// The pairing kept for `person`: the one from the first source device by id.
    func pairing(for person: UUID) -> SyncPairing? {
        all.first { $0.pairing.person == person }?.pairing
    }

    /// Takes `pairings`, all those `sender` made, when `sender` is an active device of `own`'s
    /// owner: they replace every pairing kept from it. A pairing whose keys do not read is left
    /// out (``SyncPairing/cleaned``), and so is the whole list past ``SyncPairing/maxCount``.
    /// Answers whether what is kept changed.
    @discardableResult
    func take(_ pairings: [SyncPairing], from sender: SyncDeviceID?, own: SyncMembershipRecord.Resolved) throws -> Bool {
        guard let sender, own.members[sender]?.person == own.owner, own.isActive(sender),
              pairings.count <= SyncPairing.maxCount
        else { return false }
        var seen = Set<UUID>()
        let incoming = pairings.compactMap(\.cleaned).filter { seen.insert($0.person).inserted }
            .map { Adopted(source: sender, pairing: $0) }
        let kept = try storage.read().flatMap { try? JSONDecoder().decode([Adopted].self, from: $0) } ?? []
        let next = Self.ordered(kept.filter { $0.source != sender } + incoming)
        guard next != kept else { return false }
        try save(next)
        return true
    }

    /// Drops every pairing kept from a device that is no longer an active device of `own`'s
    /// owner: a device removed from the journal sends no list again, so nothing else would end
    /// what it sent. Answers whether what is kept changed.
    @discardableResult
    func prune(own: SyncMembershipRecord.Resolved) throws -> Bool {
        guard let kept = try storage.read().flatMap({ try? JSONDecoder().decode([Adopted].self, from: $0) }) else { return false }
        let next = kept.filter { own.members[$0.source]?.person == own.owner && own.isActive($0.source) }
        guard next != kept else { return false }
        try save(next)
        return true
    }

    /// Forgets every pairing kept for `person`: the owner unpaired them on this device.
    func forget(person: UUID) throws {
        let kept = all
        let next = kept.filter { $0.pairing.person != person }
        guard next != kept else { return }
        try save(next)
    }

    /// Gives every pairing kept for `person` whose key is one of `replaced` the key `key`: the
    /// person's owner rotated it (``SyncPairingRotation``). Answers whether what is kept changed.
    @discardableResult
    func rekey(_ person: UUID, from replaced: Set<Data>, to key: Data) throws -> Bool {
        let kept = all
        let next = kept.map { adopted in
            guard adopted.pairing.person == person, replaced.contains(adopted.pairing.key) else { return adopted }
            var pairing = adopted.pairing
            pairing.key = key
            return Adopted(source: adopted.source, pairing: pairing)
        }
        guard next != kept else { return false }
        try save(next)
        return true
    }

    /// Forgets every pairing kept: sync starts over on this device.
    func forgetAll() {
        try? storage.delete()
    }

    private func save(_ adopted: [Adopted]) throws {
        if adopted.isEmpty {
            try storage.delete()
        } else {
            try storage.write(JSONEncoder().encode(adopted))
        }
    }

    private static func ordered(_ adopted: [Adopted]) -> [Adopted] {
        adopted.sorted { ($0.source, $0.pairing.person.uuidString) < ($1.source, $1.pairing.person.uuidString) }
    }
}

/// The digest of the pairings last sent to each of the owner's other devices, kept beside the
/// membership records (`pairings.sent`): a device that joins, or whose copy is out of date, is
/// sent them on the next pass.
nonisolated extension SyncMembershipStore {
    private var pairingsSentFile: URL {
        directory.appending(path: "pairings.sent")
    }

    /// What identifies a list of pairings as sent: SHA-256 over its sorted-key JSON.
    static func pairingsDigest(_ pairings: [SyncPairing]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try Data(SHA256.hash(data: encoder.encode(pairings)))
    }

    /// Those of `devices` that were last sent pairings other than those `digest` identifies.
    func pairingsOwed(_ digest: Data, to devices: [SyncDeviceID]) -> [SyncDeviceID] {
        let sent = (try? Data(contentsOf: pairingsSentFile)).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
        return devices.filter { sent[$0] != digest }
    }

    private var pairingsReceiversFile: URL {
        directory.appending(path: "pairings.receivers")
    }

    /// Every device this one sent its pairings to, or set out to, and so its pairing key: a device
    /// the journal removes from among them is answered by a rotation (``rotatedFor``). A send that
    /// failed counts, since part of it may have arrived; it costs one rotation more at most.
    var pairingsReceivers: Set<SyncDeviceID> {
        let sent = (try? Data(contentsOf: pairingsSentFile)).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) }
        let intended = (try? Data(contentsOf: pairingsReceiversFile)).flatMap { try? JSONDecoder().decode(Set<SyncDeviceID>.self, from: $0) }
        return Set((sent ?? [:]).keys).union(intended ?? [])
    }

    /// Keeps that this device is about to send its pairings to `devices`.
    func pairingsSending(to devices: [SyncDeviceID]) throws {
        let next = pairingsReceivers.union(devices)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: pairingsReceiversFile, options: .atomic)
    }

    func pairingsSent(_ digest: Data, to devices: [SyncDeviceID]) throws {
        var sent = (try? Data(contentsOf: pairingsSentFile)).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
        for device in devices {
            sent[device] = digest
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(sent).write(to: pairingsSentFile, options: .atomic)
    }
}
