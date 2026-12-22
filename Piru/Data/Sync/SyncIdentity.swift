import CryptoKit
import Foundation

/// This install's sync identity: the device id, the Ed25519 key it signs with, and the X25519 key
/// changes are sealed to. Kept in the Keychain on this device only and out of every backup, so a
/// restored or copied phone makes an identity of its own.
nonisolated struct SyncIdentity: Sendable {
    let device: SyncDeviceID
    let signingKey: Curve25519.Signing.PrivateKey
    let agreementKey: Curve25519.KeyAgreement.PrivateKey

    /// A fresh identity whose device id is its key's (``SyncDeviceID/derived(from:)``).
    init(signingKey: Curve25519.Signing.PrivateKey, agreementKey: Curve25519.KeyAgreement.PrivateKey) {
        self.init(
            device: .derived(from: signingKey.publicKey.rawRepresentation), signingKey: signingKey, agreementKey: agreementKey,
        )
    }

    init(device: SyncDeviceID, signingKey: Curve25519.Signing.PrivateKey, agreementKey: Curve25519.KeyAgreement.PrivateKey) {
        self.device = device
        self.signingKey = signingKey
        self.agreementKey = agreementKey
    }

    /// The membership entry another device needs to admit this one.
    func member(person: UUID) -> SyncMembership.Device {
        SyncMembership.Device(
            person: person, signingKey: signingKey.publicKey.rawRepresentation,
            agreementKey: agreementKey.publicKey.rawRepresentation,
        )
    }

    var codec: SignedSyncCodec {
        SignedSyncCodec(device: device, signingKey: signingKey)
    }

    private struct Stored: Codable {
        /// How many earlier ids are kept.
        static let retiredLimit = 16

        let device: SyncDeviceID
        let signing: Data
        let agreement: Data
        /// The ids renewed away on this device, the oldest first.
        var retired: [SyncDeviceID]?
    }

    /// Readable from the first unlock after boot: a push that wakes a locked phone runs a pass.
    static let storage = KeychainSecretStorage(
        service: "glass.kagerou.piru.sync-device", account: "device", availability: .afterFirstUnlockThisDevice,
    )

    /// The saved identity, made and saved on first use, or made anew when `renew` is set. Throws
    /// ``SecretStorageError/deviceLocked`` before the first unlock: sync waits for it.
    ///
    /// Renew whenever the sync state starts empty. A Keychain item outlives the app's deletion, so
    /// a reinstalled app would otherwise number its batches from 1 again under an id every other
    /// device has seen, and they would take the new batches for ones already applied.
    static func load(from storage: some SecretStorage = storage, renew: Bool = false) throws -> Self {
        if !renew, let saved = try saved(in: storage) { return saved }
        let identity = Self(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
        try storage.write(JSONEncoder().encode(Stored(
            device: identity.device, signing: identity.signingKey.rawRepresentation,
            agreement: identity.agreementKey.rawRepresentation,
            retired: Array(formerDevices(in: storage).suffix(Stored.retiredLimit)),
        )))
        return identity
    }

    /// Every id this device has signed under, the saved one last: what tells a journal's member
    /// that is this device before a reinstall or a reset from another device of the account.
    /// Empty on a device that never made an identity or while the Keychain is locked.
    static func formerDevices(in storage: some SecretStorage = storage) -> [SyncDeviceID] {
        guard let data = try? storage.read(), let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return [] }
        return (stored.retired ?? []) + [stored.device]
    }

    /// The saved identity, or `nil` on a device that never made one. Makes and saves nothing:
    /// what a read of this device's sync state uses while sync is off.
    static func saved(in storage: some SecretStorage = storage) throws -> Self? {
        guard let data = try storage.read() else { return nil }
        let stored = try JSONDecoder().decode(Stored.self, from: data)
        return try Self(
            device: stored.device,
            signingKey: Curve25519.Signing.PrivateKey(rawRepresentation: stored.signing),
            agreementKey: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: stored.agreement),
        )
    }
}
