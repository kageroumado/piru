import Foundation
import Security

/// One secret kept outside the app's files. The Keychain on Apple platforms;
/// tests keep it in memory.
nonisolated protocol SecretStorage: Sendable {
    /// The secret, or `nil` when none is stored.
    func read() throws(SecretStorageError) -> Data?
    func write(_ data: Data) throws(SecretStorageError)
    func delete() throws(SecretStorageError)
}

nonisolated enum SecretStorageError: Error, Equatable {
    /// The device is locked, so the item cannot be read or written yet. The
    /// item still exists: retry after unlock, and never treat this as absence.
    case deviceLocked
    case failure(OSStatus)
}

/// A generic-password item in the data-protection keychain, kept out of every backup. This
/// device only and readable while unlocked unless `availability` and `synchronizable` say
/// otherwise.
nonisolated struct KeychainSecretStorage: SecretStorage {
    /// When the item can be read.
    enum Availability: Sendable {
        /// While this device is unlocked; never leaves it.
        case whenUnlockedThisDevice
        /// From the first unlock after boot, so a push can wake work on a locked phone; never
        /// leaves this device.
        case afterFirstUnlockThisDevice
        /// From the first unlock after boot, and carried by iCloud Keychain when synchronizable.
        case afterFirstUnlock

        var attribute: CFString {
            switch self {
            case .whenUnlockedThisDevice: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            case .afterFirstUnlockThisDevice: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            case .afterFirstUnlock: kSecAttrAccessibleAfterFirstUnlock
            }
        }
    }

    let service: String
    let account: String
    var availability = Availability.whenUnlockedThisDevice
    var synchronizable = false

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    func read() throws(SecretStorageError) -> Data? {
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound: return nil
        case errSecInteractionNotAllowed: throw .deviceLocked
        default: throw .failure(status)
        }
    }

    func write(_ data: Data) throws(SecretStorageError) {
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = availability.attribute
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(
                query as CFDictionary,
                [kSecValueData: data, kSecAttrAccessible: availability.attribute] as CFDictionary,
            )
        }
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed: throw .deviceLocked
        default: throw .failure(status)
        }
    }

    func delete() throws(SecretStorageError) {
        let status = SecItemDelete(query as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound: return
        case errSecInteractionNotAllowed: throw .deviceLocked
        default: throw .failure(status)
        }
    }
}

/// A generic-password item carried by iCloud Keychain to the user's other Apple devices on the
/// same account, readable after first unlock. Thin facade over ``KeychainSecretStorage``.
nonisolated struct SynchronizableKeychainStorage: SecretStorage {
    private let underlying: KeychainSecretStorage

    init(service: String, account: String) {
        underlying = KeychainSecretStorage(
            service: service,
            account: account,
            availability: .afterFirstUnlock,
            synchronizable: true,
        )
    }

    func read() throws(SecretStorageError) -> Data? {
        try underlying.read()
    }

    func write(_ data: Data) throws(SecretStorageError) {
        try underlying.write(data)
    }

    func delete() throws(SecretStorageError) {
        try underlying.delete()
    }
}
