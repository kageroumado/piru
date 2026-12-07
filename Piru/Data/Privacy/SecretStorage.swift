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

/// A generic-password item readable only while this device is unlocked, kept
/// out of iCloud Keychain and out of every backup.
nonisolated struct KeychainSecretStorage: SecretStorage {
    let service: String
    let account: String

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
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
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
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

/// A generic-password item that iCloud Keychain carries to the user's other Apple devices on the
/// same account, end to end encrypted, readable after the first unlock since boot. It lives in the
/// data protection keychain under the app's default access group, the one every build of the
/// app on the account shares.
nonisolated struct SynchronizableKeychainStorage: SecretStorage {
    let service: String
    let account: String

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: true,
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
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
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
