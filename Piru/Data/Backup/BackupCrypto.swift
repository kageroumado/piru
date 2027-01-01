import CommonCrypto
import CryptoKit
import Foundation
import os

/// The cryptographic core of Piru's encrypted backups.
///
/// All backups are sealed with **AES-256-GCM** (authenticated encryption — any
/// tampering is detected on open). Two key sources are supported, expressed in
/// a single versioned envelope so a file is self-describing:
///
/// - **Device key** (`.deviceKey`): a random 256-bit key kept as a
///   synchronizable Keychain item. iCloud Keychain carries it end-to-end
///   encrypted between the user's own devices, so a backup sealed with it is
///   readable by them alone: neither Apple nor we hold the key. The app reads
///   the key into memory to seal and open, and can show it to the user
///   (``exportDeviceKey()``).
/// - **Passphrase** (`.passphrase`): a key derived from a user passphrase with
///   PBKDF2-HMAC-SHA256 (600 000 iterations, fresh 16-byte salt per file). The
///   passphrase is never stored or transmitted; a forgotten passphrase means
///   the file is unrecoverable, by design.
///
/// The header (format, kind, KDF parameters, key id) is bound as AES-GCM
/// *associated data*, so those fields can't be tampered with — a forged
/// `rounds` or `salt` makes the open fail rather than steering key derivation.
/// Device-key backups also carry a `keyID` so a device holding a different
/// iCloud-Keychain key reports an accurate "key unavailable" rather than an
/// opaque decrypt failure.
///
/// On any decryption failure the same opaque ``BackupError/decryptionFailed`` is
/// thrown whether the key was wrong or the ciphertext was tampered with — the
/// caller (and an attacker) learns nothing more than "this didn't open".
///
/// Every entry point is `nonisolated` so the caller can — and should — run key
/// derivation, keychain IO, and sealing **off the main actor** (PBKDF2 at
/// 600 000 rounds is a multi-hundred-millisecond CPU burst). See ``BackupManager``.
nonisolated enum BackupCrypto {
    /// On-disk envelope format version. Bump only for breaking changes.
    static let format = 1

    /// PBKDF2 iteration count we write. 600 000 matches the OWASP 2023 floor for
    /// PBKDF2-HMAC-SHA256; recorded per-file in the envelope so it can be raised
    /// later without breaking old backups.
    static let pbkdf2Rounds = 600_000

    /// Accepted PBKDF2 work-factor band when reading or writing a passphrase
    /// backup. The lower bound stops a file from weakening derivation; the upper
    /// bound stops a hostile file from pinning the CPU — and, just as important,
    /// keeps `rounds` inside `UInt32` so `UInt32(rounds)` can't trap. Callers
    /// default to ``pbkdf2Rounds`` and may override within this band.
    private static let minRounds = 100_000
    private static let maxRounds = 10_000_000

    /// Hard ceiling on an envelope we'll parse, so a hostile file can't OOM the
    /// app on decode. A real journal export is a few MB; 256 MB is generous.
    static let maxEnvelopeBytes = 256 * 1_024 * 1_024

    private static let keyByteCount = 32 // AES-256
    private static let saltByteCount = 16

    private static let keychainService = "\(AppIdentity.bundleID).backup"
    private static let keychainAccount = "backupKey.v1"

    // MARK: - Errors

    enum BackupError: Error, LocalizedError, Equatable {
        /// Wrong key/passphrase, corruption, or tampering — deliberately not
        /// distinguished so neither users nor attackers can tell which.
        case decryptionFailed
        case emptyPassphrase
        case keyDerivationFailed
        case unsupportedFormat(Int)
        case malformed
        /// The device backup key isn't on this device (e.g. iCloud Keychain
        /// hasn't synced it yet, the backup was made on a device that is gone,
        /// or a different key won an iCloud-Keychain sync race).
        case deviceKeyUnavailable
        case keychainFailure(OSStatus)

        var errorDescription: String? {
            switch self {
            case .decryptionFailed:
                String(localized: "Couldn't decrypt this backup. The passphrase may be wrong, or the file may be damaged.")
            case .emptyPassphrase:
                String(localized: "A passphrase is required.")
            case .keyDerivationFailed:
                String(localized: "Couldn't process the passphrase.")
            case let .unsupportedFormat(v):
                String(localized: "This backup uses a newer format (v\(v)) that this version of Piru can't read. Update Piru to restore it.")
            case .malformed:
                String(localized: "This file isn't a valid Piru backup.")
            case .deviceKeyUnavailable:
                BackupError.deviceKeyUnavailableMessage
            case .keychainFailure:
                String(localized: "Couldn't access Keychain.")
            }
        }

        /// On Android the key comes from the device that made the backup,
        /// the only place that shows it.
        private static var deviceKeyUnavailableMessage: String {
            #if os(Android)
                String(localized: "Enter the 64-character backup key shown under Show Backup Key on the device that created this backup.")
            #else
                String(localized: "This device doesn't have the key for this backup yet. iCloud Keychain syncs it from your other devices, or you can enter it in Settings ▸ Devices & Backup ▸ Backup ▸ Backup Key.")
            #endif
        }
    }

    // MARK: - Envelope

    /// Self-describing container persisted to disk (encoded as JSON).
    struct Envelope: Codable {
        enum Kind: String, Codable {
            case deviceKey
            case passphrase
        }

        struct KDF: Codable {
            var algorithm: String // "pbkdf2-hmac-sha256"
            var salt: Data
            var rounds: Int
        }

        var format: Int
        var kind: Kind
        /// Present only for ``Kind/passphrase``.
        var kdf: KDF?
        /// Identifies which device key sealed this (``Kind/deviceKey`` only).
        /// A short hash of the key bytes; reveals nothing about the key itself
        /// but lets a device tell whether the synced key is the right one.
        var keyID: String?
        /// `AES.GCM.SealedBox.combined`: nonce ‖ ciphertext ‖ tag.
        var sealed: Data
        var createdAt: Date
        var appVersion: String
    }

    /// Read a backup's metadata (kind, creation date, app version) **without
    /// decrypting** — used by the UI to decide whether to prompt for a
    /// passphrase. Also the single validation gate: rejects oversized input, an
    /// unsupported format, and out-of-band KDF parameters before any of those
    /// values can reach key derivation.
    static func inspect(_ envelopeData: Data) throws -> Envelope {
        guard envelopeData.count <= maxEnvelopeBytes else { throw BackupError.malformed }
        guard let env = try? decoder.decode(Envelope.self, from: envelopeData) else {
            throw BackupError.malformed
        }
        guard env.format == format else {
            throw BackupError.unsupportedFormat(env.format)
        }
        if env.kind == .passphrase {
            // Validate the attacker-controllable KDF header before it can steer
            // derivation: a hostile `rounds` would otherwise hang the CPU (or
            // trap `UInt32(rounds)`), and a wrong-length salt is nonsense.
            guard let kdf = env.kdf,
                  kdf.algorithm == "pbkdf2-hmac-sha256",
                  kdf.salt.count == saltByteCount,
                  (minRounds ... maxRounds).contains(kdf.rounds)
            else { throw BackupError.malformed }
        }
        return env
    }

    // MARK: - Encrypt

    /// Encrypt `plaintext` with the device's iCloud-Keychain backup key,
    /// creating the key on first use. Used for automatic iCloud backups.
    static func encryptWithDeviceKey(_ plaintext: Data, now: Date = Date()) throws -> Data {
        try encrypt(plaintext, deviceKey: loadOrCreateDeviceKey(), now: now)
    }

    /// ``encryptWithDeviceKey(_:now:)`` with the key passed in.
    static func encrypt(_ plaintext: Data, deviceKey key: SymmetricKey, now: Date = Date()) throws -> Data {
        let id = keyID(of: key)
        let aad = headerAAD(format: format, kind: .deviceKey, kdf: nil, keyID: id)
        let sealed = try seal(plaintext, using: key, aad: aad)
        let env = Envelope(
            format: format,
            kind: .deviceKey,
            kdf: nil,
            keyID: id,
            sealed: sealed,
            createdAt: now,
            appVersion: appVersion,
        )
        return try encoder.encode(env)
    }

    /// Encrypt `plaintext` with a key derived from `passphrase`. Each call uses a
    /// fresh random salt. Used for manual, portable backups the user can restore
    /// on any device with the passphrase.
    static func encryptWithPassphrase(
        _ plaintext: Data,
        passphrase: String,
        rounds: Int = pbkdf2Rounds,
        now: Date = Date(),
    ) throws -> Data {
        let normalized = normalize(passphrase)
        guard !normalized.isEmpty else { throw BackupError.emptyPassphrase }
        guard (minRounds ... maxRounds).contains(rounds) else { throw BackupError.keyDerivationFailed }
        let salt = try randomBytes(saltByteCount)
        let key = try deriveKey(passphrase: normalized, salt: salt, rounds: rounds)
        let kdf = Envelope.KDF(algorithm: "pbkdf2-hmac-sha256", salt: salt, rounds: rounds)
        let aad = headerAAD(format: format, kind: .passphrase, kdf: kdf, keyID: nil)
        let sealed = try seal(plaintext, using: key, aad: aad)
        let env = Envelope(
            format: format,
            kind: .passphrase,
            kdf: kdf,
            keyID: nil,
            sealed: sealed,
            createdAt: now,
            appVersion: appVersion,
        )
        return try encoder.encode(env)
    }

    // MARK: - Automatic backups

    /// Which key seals the automatic backup.
    enum AutomaticKey: Equatable, Sendable {
        /// The random key that travels in iCloud Keychain.
        case deviceKey
        /// A key derived from a passphrase only the user knows. The derived
        /// key stays in this device's Keychain so backups can be sealed
        /// without asking; another device needs the passphrase typed.
        case passphrase
    }

    private static let passphraseKeyAccount = "backupPassphraseKey.v1"

    /// A passphrase-derived key with what derived it, as kept in this
    /// device's Keychain.
    struct StoredPassphraseKey: Codable, Equatable {
        var salt: Data
        var rounds: Int
        var key: Data
    }

    /// Derive the key `passphrase` gives under a fresh salt.
    static func makePassphraseKey(_ passphrase: String, rounds: Int = pbkdf2Rounds) throws -> StoredPassphraseKey {
        let normalized = normalize(passphrase)
        guard !normalized.isEmpty else { throw BackupError.emptyPassphrase }
        let salt = try randomBytes(saltByteCount)
        let key = try deriveKey(passphrase: normalized, salt: salt, rounds: rounds)
        return StoredPassphraseKey(salt: salt, rounds: rounds, key: key.withUnsafeBytes { Data($0) })
    }

    static var automaticKey: AutomaticKey {
        loadPassphraseKey() == nil ? .deviceKey : .passphrase
    }

    /// A name for the key automatic backups are sealed with now, which tells
    /// one key from another and is safe to keep in preferences: for the
    /// device key, the id every file it sealed carries; for a passphrase key,
    /// its salt, which those files carry too. `nil` while this device holds
    /// no such key: it never makes one, since a key made while iCloud
    /// Keychain is still bringing the real one would contend with it.
    static func automaticKeyIdentity() -> String? {
        if let stored = loadPassphraseKey() {
            return identity(of: stored)
        }
        return (try? readDeviceKey()).map { "device:" + keyID(of: $0) }
    }

    /// ``automaticKeyIdentity()`` for a passphrase key.
    static func identity(of stored: StoredPassphraseKey) -> String {
        "passphrase:" + stored.salt.base64EncodedString()
    }

    /// Seal automatic backups with a key derived from `passphrase` from now on.
    static func setAutomaticPassphrase(_ passphrase: String) throws {
        let data = try encoder.encode(makePassphraseKey(passphrase))
        var status = SecItemAdd(passphraseKeyQuery.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(passphraseKeyQuery as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw BackupError.keychainFailure(status) }
    }

    /// Go back to sealing automatic backups with the device key.
    static func clearAutomaticPassphrase() throws {
        let status = SecItemDelete(passphraseKeyQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BackupError.keychainFailure(status) }
    }

    /// Encrypt `plaintext` with the automatic key (``automaticKey``).
    static func encryptAutomatic(_ plaintext: Data, now: Date = Date()) throws -> Data {
        guard let stored = loadPassphraseKey() else { return try encryptWithDeviceKey(plaintext, now: now) }
        return try encrypt(plaintext, with: stored, now: now)
    }

    /// Encrypt `plaintext` as a passphrase backup under an already derived
    /// key. Any device opens it with the passphrase; this one with the key.
    static func encrypt(_ plaintext: Data, with stored: StoredPassphraseKey, now: Date = Date()) throws -> Data {
        let kdf = Envelope.KDF(algorithm: "pbkdf2-hmac-sha256", salt: stored.salt, rounds: stored.rounds)
        let aad = headerAAD(format: format, kind: .passphrase, kdf: kdf, keyID: nil)
        let sealed = try seal(plaintext, using: SymmetricKey(data: stored.key), aad: aad)
        let env = Envelope(
            format: format, kind: .passphrase, kdf: kdf, keyID: nil, sealed: sealed, createdAt: now, appVersion: appVersion,
        )
        return try encoder.encode(env)
    }

    private static var passphraseKeyQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: passphraseKeyAccount,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    private static func loadPassphraseKey() -> StoredPassphraseKey? {
        var query = passphraseKeyQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? decoder.decode(StoredPassphraseKey.self, from: data)
    }

    // MARK: - The backup key, by hand

    /// A key as text someone can copy, keep and type back: 64 hex digits in
    /// groups of four.
    static func keyText(_ key: Data) -> String {
        let hex = key.map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return String(hex[start ..< hex.index(start, offsetBy: min(4, hex.count - offset))])
        }.joined(separator: " ")
    }

    /// The key `text` spells, or `nil` when it is no 256-bit key. Spaces,
    /// dashes, line breaks and letter case are ignored.
    static func parseKeyText(_ text: String) -> Data? {
        let hex = text.filter(\.isHexDigit)
        guard hex.count == keyByteCount * 2, hex.count == text.filter({ !$0.isWhitespace && $0 != "-" }).count else {
            return nil
        }
        var bytes = Data(capacity: keyByteCount)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    /// The device backup key as text, made on first use: for keeping
    /// somewhere of the user's own, so a backup opens on a device iCloud
    /// Keychain never reaches.
    static func exportDeviceKey() throws -> String {
        try keyText(loadOrCreateDeviceKey().withUnsafeBytes { Data($0) })
    }

    /// Make `text` this device's backup key: the key another device
    /// exported. A sealed backup the previous key opened is sealed again
    /// under the new one by the caller (``BackupManager/enterDeviceKey(_:context:)``).
    static func installDeviceKey(_ text: String) throws {
        guard let key = parseKeyText(text) else { throw BackupError.malformed }
        var status = SecItemUpdate(deviceKeyQuery as CFDictionary, [kSecValueData: key] as CFDictionary)
        if status == errSecItemNotFound {
            status = addDeviceKey(key)
        }
        guard status == errSecSuccess else { throw BackupError.keychainFailure(status) }
    }

    /// Whether `key` is the device key that sealed `envelopeData`: the
    /// backup is opened with it, so a yes is certain.
    static func deviceKey(_ key: Data, opens envelopeData: Data) -> Bool {
        (try? decrypt(envelopeData, deviceKey: key)) != nil
    }

    /// Opens a backup sealed with a device key using `key`, the key as
    /// another device exported it, leaving this device's own key as it is.
    /// Throws ``BackupError/decryptionFailed`` when `key` is not the one that
    /// sealed it, and ``BackupError/malformed`` for a passphrase backup.
    static func decrypt(_ envelopeData: Data, deviceKey key: Data) throws -> Data {
        let env = try inspect(envelopeData)
        guard env.kind == .deviceKey else { throw BackupError.malformed }
        guard key.count == keyByteCount else { throw BackupError.decryptionFailed }
        let aad = headerAAD(format: env.format, kind: .deviceKey, kdf: nil, keyID: env.keyID)
        return try open(env.sealed, using: SymmetricKey(data: key), aad: aad)
    }

    /// Whether a key this device holds opens `envelopeData`: the device key,
    /// which iCloud Keychain carries between the owner's own devices, for a
    /// device-key backup; the automatic passphrase's derived key kept here for
    /// a passphrase backup. A backup that opens only with a typed passphrase
    /// or a typed key answers `false`: anyone who knows that passphrase or key
    /// could have sealed it. The backup is opened to answer, so a yes is
    /// certain; it costs one AES-GCM open and no key derivation.
    static func opensWithOwnKey(_ envelopeData: Data) -> Bool {
        opensWithOwnKey(envelopeData, storedKey: loadPassphraseKey(), deviceKey: try? readDeviceKey())
    }

    /// ``opensWithOwnKey(_:)`` with this device's keys passed in; `deviceKey` is read only
    /// for a device-key backup.
    static func opensWithOwnKey(
        _ envelopeData: Data, storedKey: StoredPassphraseKey?, deviceKey: @autoclosure () -> SymmetricKey?,
    ) -> Bool {
        guard let env = try? inspect(envelopeData) else { return false }
        let key: SymmetricKey
        let aad: Data
        switch env.kind {
        case .deviceKey:
            guard let loaded = deviceKey(), env.keyID.map({ $0 == keyID(of: loaded) }) ?? true else { return false }
            key = loaded
            aad = headerAAD(format: env.format, kind: .deviceKey, kdf: nil, keyID: env.keyID)
        case .passphrase:
            guard let kdf = env.kdf, let stored = storedKey, stored.salt == kdf.salt, stored.rounds == kdf.rounds
            else { return false }
            key = SymmetricKey(data: stored.key)
            aad = headerAAD(format: env.format, kind: .passphrase, kdf: kdf, keyID: nil)
        }
        return (try? open(env.sealed, using: key, aad: aad)) != nil
    }

    // MARK: - Decrypt

    /// Decrypt a backup envelope. For ``Envelope/Kind/passphrase`` files a
    /// non-empty `passphrase` is required; for ``Envelope/Kind/deviceKey`` files
    /// the device's keychain key is used and `passphrase` is ignored.
    static func decrypt(_ envelopeData: Data, passphrase: String?) throws -> Data {
        try decrypt(envelopeData, passphrase: passphrase, storedKey: loadPassphraseKey())
    }

    /// ``decrypt(_:passphrase:)`` off the caller's actor: a passphrase runs
    /// ``pbkdf2Rounds`` rounds of PBKDF2, and the device key is a Keychain read.
    @concurrent
    static func decryptOffMain(_ envelopeData: Data, passphrase: String?) async throws -> Data {
        try decrypt(envelopeData, passphrase: passphrase)
    }

    /// ``decrypt(_:passphrase:)`` off the caller's actor, with whether a key
    /// this device holds sealed the envelope (``opensWithOwnKey(_:)``): only
    /// then does a restore take the public links it carries.
    @concurrent
    static func openOffMain(
        _ envelopeData: Data, passphrase: String?,
    ) async throws -> (plaintext: Data, sealedWithOwnKey: Bool) {
        try (decrypt(envelopeData, passphrase: passphrase), opensWithOwnKey(envelopeData))
    }

    /// ``openOffMain(_:passphrase:)`` as on a device that holds none of its
    /// own keys, the way the decoy journal opens a backup: a backup sealed
    /// with a device key throws ``BackupError/deviceKeyUnavailable``, and a
    /// passphrase backup opens only with `passphrase` typed.
    @concurrent
    static func openWithoutOwnKeysOffMain(
        _ envelopeData: Data, passphrase: String?,
    ) async throws -> (plaintext: Data, sealedWithOwnKey: Bool) {
        try (decryptWithoutOwnKeys(envelopeData, passphrase: passphrase), false)
    }

    /// ``decrypt(_:passphrase:)`` without the device key or the stored
    /// passphrase key (``openWithoutOwnKeysOffMain(_:passphrase:)``).
    static func decryptWithoutOwnKeys(_ envelopeData: Data, passphrase: String?) throws -> Data {
        guard try inspect(envelopeData).kind == .passphrase else { throw BackupError.deviceKeyUnavailable }
        return try decrypt(envelopeData, passphrase: passphrase, storedKey: nil)
    }

    /// ``decrypt(_:deviceKey:)`` off the caller's actor.
    @concurrent
    static func decryptOffMain(_ envelopeData: Data, deviceKey key: Data) async throws -> Data {
        try decrypt(envelopeData, deviceKey: key)
    }

    /// ``decrypt(_:passphrase:)`` with the device's stored passphrase key
    /// passed in: a passphrase backup that key sealed opens with no
    /// passphrase typed.
    static func decrypt(_ envelopeData: Data, passphrase: String?, storedKey: StoredPassphraseKey?) throws -> Data {
        let env = try inspect(envelopeData)
        let key: SymmetricKey
        let aad: Data
        switch env.kind {
        case .deviceKey:
            let loaded: SymmetricKey
            do {
                loaded = try loadDeviceKey()
            } catch {
                throw BackupError.deviceKeyUnavailable
            }
            // The key the file names must be *this* device's key; a mismatch
            // means a different key synced in (cross-device race) and the backup
            // can't be read here.
            if let fileID = env.keyID, keyID(of: loaded) != fileID {
                throw BackupError.deviceKeyUnavailable
            }
            key = loaded
            aad = headerAAD(format: env.format, kind: .deviceKey, kdf: nil, keyID: env.keyID)
        case .passphrase:
            guard let kdf = env.kdf else { throw BackupError.malformed }
            let normalized = normalize(passphrase ?? "")
            if normalized.isEmpty, let stored = storedKey, stored.salt == kdf.salt, stored.rounds == kdf.rounds {
                // An automatic backup this device sealed: its derived key is
                // still in the Keychain, so nothing has to be typed.
                key = SymmetricKey(data: stored.key)
            } else {
                guard !normalized.isEmpty else { throw BackupError.emptyPassphrase }
                key = try deriveKey(passphrase: normalized, salt: kdf.salt, rounds: kdf.rounds)
            }
            aad = headerAAD(format: env.format, kind: .passphrase, kdf: kdf, keyID: nil)
        }
        return try open(env.sealed, using: key, aad: aad)
    }

    // MARK: - Device key (iCloud Keychain)

    /// Finds the device key whether the item is local or synchronized. On a
    /// Mac it names the data protection keychain, the one iCloud Keychain
    /// items live in, so a query never reaches the file-based keychain.
    private static var deviceKeyQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    /// Stores `keyData` as the device key when the Keychain holds none.
    private static func addDeviceKey(_ keyData: Data) -> OSStatus {
        var attributes = deviceKeyQuery
        // Sync end-to-end across the user's devices via iCloud Keychain.
        attributes[kSecAttrSynchronizable] = true
        // Readable after first unlock so an auto-backup triggered while the
        // app is backgrounding can reach the key, but never before the device
        // has been unlocked once since boot.
        attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        attributes[kSecValueData] = keyData
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func loadOrCreateDeviceKey() throws -> SymmetricKey {
        if let existing = try readDeviceKey() { return existing }

        let key = SymmetricKey(size: .bits256)
        let status = addDeviceKey(key.withUnsafeBytes { Data($0) })
        if status == errSecDuplicateItem {
            // Lost a race with another thread or a just-synced item — read it.
            // Never overwrite: the existing key is the only thing that can open
            // backups already written with it.
            return try loadDeviceKey()
        }
        guard status == errSecSuccess else {
            Logger.backupCrypto.error("Keychain add failed: \(status, privacy: .public)")
            throw BackupError.keychainFailure(status)
        }
        return key
    }

    private static func loadDeviceKey() throws -> SymmetricKey {
        guard let key = try readDeviceKey() else { throw BackupError.keychainFailure(errSecItemNotFound) }
        return key
    }

    /// The device key, or `nil` when the Keychain holds none. A Keychain
    /// that could not answer (a locked device, a missing entitlement) throws:
    /// only a plain "not found" may lead to a new key being made, since a
    /// second key would shut every backup the first one sealed.
    private static func readDeviceKey() throws -> SymmetricKey? {
        var query = deviceKeyQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, data.count == keyByteCount else { throw BackupError.malformed }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return nil
        default:
            throw BackupError.keychainFailure(status)
        }
    }

    // MARK: - Primitives

    private static func seal(_ plaintext: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = box.combined else { throw BackupError.malformed }
        return combined
    }

    private static func open(_ combined: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            // Opaque on purpose: wrong key vs. tamper are indistinguishable here.
            throw BackupError.decryptionFailed
        }
    }

    /// Canonical, deterministic serialization of the header fields that must be
    /// authenticated. Bound as AES-GCM associated data so tampering any of them
    /// (notably a hostile `rounds`/`salt`) makes the open fail. Built by hand —
    /// not via `JSONEncoder` — so the exact bytes are reproducible on decrypt.
    private static func headerAAD(format: Int, kind: Envelope.Kind, kdf: Envelope.KDF?, keyID: String?) -> Data {
        var parts = ["piru.backup.header.v\(format)", "kind=\(kind.rawValue)"]
        if let kdf {
            parts.append("kdf=\(kdf.algorithm)")
            parts.append("rounds=\(kdf.rounds)")
            parts.append("salt=\(kdf.salt.base64EncodedString())")
        }
        if let keyID {
            parts.append("keyID=\(keyID)")
        }
        return Data(parts.joined(separator: "\n").utf8)
    }

    /// A short, non-reversible fingerprint of a key (first 8 bytes of its
    /// SHA-256). Distinct keys get distinct ids; the value leaks nothing usable
    /// about the 256-bit key itself.
    private static func keyID(of key: SymmetricKey) -> String {
        let digest = key.withUnsafeBytes { SHA256.hash(data: Data($0)) }
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// PBKDF2-HMAC-SHA256. `passphrase` must already be NFC-normalized; `rounds`
    /// must already be validated in range (see ``inspect(_:)``) so the
    /// `UInt32` conversion is safe.
    private static func deriveKey(passphrase: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        var passwordData = Data(passphrase.utf8)
        defer { passwordData.resetBytes(in: 0 ..< passwordData.count) }

        var derived = Data(count: keyByteCount)
        let status: Int32 = derived.withUnsafeMutableBytes { derivedBuf in
            salt.withUnsafeBytes { saltBuf in
                passwordData.withUnsafeBytes { passBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passBuf.baseAddress?.assumingMemoryBound(to: CChar.self),
                        passwordData.count,
                        saltBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(rounds),
                        derivedBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        keyByteCount,
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw BackupError.keyDerivationFailed }
        let key = SymmetricKey(data: derived) // copies the bytes into protected storage
        derived.resetBytes(in: 0 ..< derived.count) // scrub our transient copy
        return key
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buf in
            SecRandomCopyBytes(kSecRandomDefault, count, buf.baseAddress!)
        }
        guard status == errSecSuccess else { throw BackupError.keyDerivationFailed }
        return bytes
    }

    /// NFC-normalize so a passphrase typed with different input methods (e.g.
    /// decomposed vs. precomposed accents) derives the same key.
    private static func normalize(_ passphrase: String) -> String {
        passphrase.precomposedStringWithCanonicalMapping
    }

    // MARK: - Coding

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.dataEncodingStrategy = .base64
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.dataDecodingStrategy = .base64
        return d
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
