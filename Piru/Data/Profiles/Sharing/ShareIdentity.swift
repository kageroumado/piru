import CryptoKit
import Foundation
import Security
import Synchronization

/// Who a profile is to people on other devices: a random person id and a
/// Curve25519 key pair, one per local profile. A friend's phone files what this
/// profile shares under the person id, and seals what it sends back to the
/// public key.
///
/// The private key lives in the Keychain, readable after first unlock and never
/// synced by iCloud, and no backup carries it, so a restore on a new phone mints
/// a new identity and friends pair again. The owner's own devices send each
/// other their pairings whole (``SyncPairing``), and a device that leaves the
/// journal takes them along: each device then rotates its own identity's key
/// (``ShareIdentityStore/rotate(profileID:now:)``), keeping the person id.
nonisolated struct ShareIdentity: Sendable {
    let personID: UUID
    let privateKey: Curve25519.KeyAgreement.PrivateKey

    var publicKey: Curve25519.KeyAgreement.PublicKey {
        privateKey.publicKey
    }

    static func make() -> ShareIdentity {
        ShareIdentity(personID: UUID(), privateKey: Curve25519.KeyAgreement.PrivateKey())
    }
}

/// Where identities are kept, by local profile id.
nonisolated protocol ShareIdentityStorage: Sendable {
    func read(profileID: UUID) -> Data?
    func write(_ data: Data, profileID: UUID) throws
    func delete(profileID: UUID)
}

/// Each local profile's ``ShareIdentity``, minted on first use.
nonisolated struct ShareIdentityStore: Sendable {
    static let shared = ShareIdentityStore(storage: KeychainShareIdentityStorage())

    let storage: any ShareIdentityStorage

    private struct Stored: Codable {
        let personID: UUID
        let privateKey: Data
        /// The keys rotated out that someone paired under the identity may still hold, oldest
        /// first (``SyncPairingKeyring``).
        var retired: [StoredRetired]?
        /// How many times the key was rotated.
        var epoch: Int?
    }

    private struct StoredRetired: Codable {
        let privateKey: Data
        let at: Int64
    }

    /// A key an identity was rotated out of, and when, in milliseconds.
    struct Retired: Sendable {
        let identity: ShareIdentity
        let at: Int64
    }

    /// `profileID`'s identity, minting and saving one the first time.
    func identity(for profileID: UUID) throws -> ShareIdentity {
        if let existing = existingIdentity(for: profileID) { return existing }
        let identity = ShareIdentity.make()
        let stored = Stored(personID: identity.personID, privateKey: identity.privateKey.rawRepresentation)
        try storage.write(JSONEncoder().encode(stored), profileID: profileID)
        return identity
    }

    /// `profileID`'s identity when one was ever minted.
    func existingIdentity(for profileID: UUID) -> ShareIdentity? {
        guard let stored = stored(profileID),
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: stored.privateKey)
        else { return nil }
        return ShareIdentity(personID: stored.personID, privateKey: key)
    }

    /// The keys `profileID`'s identity was rotated out of and still keeps, oldest first, under its
    /// person id, each with when it was rotated out.
    func retired(for profileID: UUID) -> [Retired] {
        guard let stored = stored(profileID) else { return [] }
        return (stored.retired ?? []).compactMap { retired in
            (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: retired.privateKey)).map {
                Retired(identity: ShareIdentity(personID: stored.personID, privateKey: $0), at: retired.at)
            }
        }
    }

    /// The keys `profileID`'s identity was rotated out of and still keeps, oldest first.
    func retiredIdentities(for profileID: UUID) -> [ShareIdentity] {
        retired(for: profileID).map(\.identity)
    }

    /// How many times `profileID`'s key was rotated: the epoch of its current key.
    func epoch(for profileID: UUID) -> Int {
        stored(profileID)?.epoch ?? 0
    }

    /// Gives `profileID`'s identity a new key under the same person id at `now`, keeping the
    /// current one as rotated out at `now`, and answers the identity as it now is. `nil` when no
    /// identity was minted.
    @discardableResult
    func rotate(profileID: UUID, now: Int64) throws -> ShareIdentity? {
        guard var stored = stored(profileID) else { return nil }
        let key = Curve25519.KeyAgreement.PrivateKey()
        stored = Stored(
            personID: stored.personID, privateKey: key.rawRepresentation,
            retired: (stored.retired ?? []) + [StoredRetired(privateKey: stored.privateKey, at: now)], epoch: (stored.epoch ?? 0) + 1,
        )
        try storage.write(JSONEncoder().encode(stored), profileID: profileID)
        return ShareIdentity(personID: stored.personID, privateKey: key)
    }

    /// Forgets the keys `profileID`'s identity was rotated out of but those whose public key is in
    /// `keeping`: nobody paired under it holds the others.
    func forgetRetired(profileID: UUID, keeping: Set<Data> = []) throws {
        guard var stored = stored(profileID), let retired = stored.retired else { return }
        let kept = retired.filter { retired in
            (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: retired.privateKey))
                .map { keeping.contains($0.publicKey.rawRepresentation) } ?? false
        }
        guard kept.count != retired.count else { return }
        stored.retired = kept.isEmpty ? nil : kept
        try storage.write(JSONEncoder().encode(stored), profileID: profileID)
    }

    private func stored(_ profileID: UUID) -> Stored? {
        storage.read(profileID: profileID).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }

    func forget(profileID: UUID) {
        storage.delete(profileID: profileID)
    }
}

/// Generic-password Keychain items, one per profile, in the data-protection
/// keychain on both platforms.
nonisolated struct KeychainShareIdentityStorage: ShareIdentityStorage {
    private static let service = "glass.kagerou.piru.share-identity"

    private func query(_ profileID: UUID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: profileID.uuidString.lowercased(),
            kSecUseDataProtectionKeychain: true,
        ]
    }

    func read(profileID: UUID) -> Data? {
        var query = query(profileID)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data, profileID: UUID) throws {
        delete(profileID: profileID)
        var item = query(profileID)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func delete(profileID: UUID) {
        SecItemDelete(query(profileID) as CFDictionary)
    }
}

/// Identities held in memory, for tests.
final nonisolated class InMemoryShareIdentityStorage: ShareIdentityStorage {
    private let items = Mutex<[UUID: Data]>([:])

    func read(profileID: UUID) -> Data? {
        items.withLock { $0[profileID] }
    }

    func write(_ data: Data, profileID: UUID) throws {
        items.withLock { $0[profileID] = data }
    }

    func delete(profileID: UUID) {
        _ = items.withLock { $0.removeValue(forKey: profileID) }
    }
}
