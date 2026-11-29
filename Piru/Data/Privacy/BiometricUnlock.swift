import Foundation
#if canImport(LocalAuthentication)
    import LocalAuthentication
#endif
import Security

/// Which sensor the device unlocks with.
nonisolated enum BiometryKind: Sendable {
    case faceID
    case touchID
    case opticID
    /// Android's fingerprint or face unlock, whichever the phone has.
    case deviceBiometrics
}

nonisolated enum BiometricOutcome: Sendable {
    case unlocked
    /// The person canceled, or the sensor did not match.
    case declined
    /// The enrolled faces or fingers changed since the key was made, so it is
    /// gone: the passcode is needed, and biometrics are set up again after it.
    case invalidated
}

/// Opens Piru with the device's biometrics, never with the device passcode:
/// the person most likely to pick up the phone often knows that one.
nonisolated protocol BiometricUnlocking: Sendable {
    /// The sensor that can be used now; `nil` when the device has none or
    /// nothing is enrolled.
    func available() -> BiometryKind?
    /// Make the key the current faces or fingers open.
    func enroll() throws
    func unenroll()
    func authenticate(reason: String) async -> BiometricOutcome
}

#if canImport(LocalAuthentication)
    /// A Keychain item that only the currently enrolled biometrics release
    /// (`.biometryCurrentSet`). Reading it is the authentication: the Secure
    /// Enclave checks the face or finger, and adding a face or finger with
    /// the device passcode invalidates the item instead of opening Piru.
    nonisolated struct KeychainBiometricUnlock: BiometricUnlocking {
        static let shared = KeychainBiometricUnlock(service: "\(AppIdentity.bundleID).applock", account: "biometric.v1")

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

        func available() -> BiometryKind? {
            let context = LAContext()
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
            switch context.biometryType {
            case .faceID: return .faceID
            case .touchID: return .touchID
            case .opticID: return .opticID
            default: return nil
            }
        }

        func enroll() throws {
            var failure: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, &failure,
            ) else {
                throw failure?.takeRetainedValue() ?? SecretStorageError.failure(errSecParam)
            }
            // An item behind biometric access control cannot be updated
            // without the biometrics, so a stale one is replaced.
            SecItemDelete(query as CFDictionary)
            var token = Data(count: 32)
            let random = token.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
            guard random == errSecSuccess else { throw SecretStorageError.failure(random) }
            var item = query
            item[kSecValueData] = token
            item[kSecAttrAccessControl] = access
            let status = SecItemAdd(item as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw status == errSecInteractionNotAllowed ? SecretStorageError.deviceLocked : .failure(status)
            }
        }

        func unenroll() {
            SecItemDelete(query as CFDictionary)
        }

        @concurrent
        func authenticate(reason: String) async -> BiometricOutcome {
            let context = LAContext()
            context.localizedReason = reason
            // An empty title removes the button that falls back to the
            // device passcode.
            context.localizedFallbackTitle = ""
            var query = query
            query[kSecReturnData] = true
            query[kSecMatchLimit] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext] = context
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess: return .unlocked
            case errSecItemNotFound: return .invalidated
            default: return .declined
            }
        }
    }
#endif
