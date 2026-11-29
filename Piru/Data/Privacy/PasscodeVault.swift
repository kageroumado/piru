import CommonCrypto
import Foundation
import Security

/// The Piru passcode and the decoy passcode, as one stored secret holding
/// exactly two salted PBKDF2-HMAC-SHA256 hashes.
///
/// The second hash is the decoy passcode's, or random filler no code matches
/// when there is none. The secret has the same shape either way, so reading it
/// never says whether a decoy passcode exists.
///
/// An actor because every call is Keychain IO and a key derivation: neither
/// belongs on the main actor.
actor PasscodeVault {
    static let shared = PasscodeVault(storage: KeychainSecretStorage(
        service: "\(AppIdentity.bundleID).applock", account: "passcodes.v1",
    ))

    /// How many digits a passcode has.
    nonisolated static let codeLength = 6

    enum Match: Equatable, Sendable {
        case passcode
        case decoy
        case none
    }

    enum Presence: Equatable, Sendable {
        case absent
        case present
        /// The secret could not be read: the device is locked, or the Keychain
        /// failed. It may well exist, so App Lock stays as it is.
        case unreadable
    }

    enum VaultError: Error, Equatable {
        case invalidCode
        /// The code is the other slot's.
        case codeInUse
        case noPasscode
        case storage(SecretStorageError)
    }

    private struct Record: Codable {
        struct Slot: Codable {
            var salt: Data
            var hash: Data
        }

        var rounds: Int
        /// The passcode's hash, then the decoy passcode's or filler.
        var slots: [Slot]
    }

    private static let saltByteCount = 16
    private static let hashByteCount = 32

    private let storage: any SecretStorage
    private let rounds: Int

    /// 600 000 rounds is the OWASP floor for PBKDF2-HMAC-SHA256. Tests pass a
    /// small count.
    init(storage: any SecretStorage, rounds: Int = 600_000) {
        self.storage = storage
        self.rounds = rounds
    }

    // MARK: - Reading

    func presence() -> Presence {
        do {
            return try storage.read() == nil ? .absent : .present
        } catch {
            // Only a clean "no such item" reads as absent.
            return .unreadable
        }
    }

    /// Which stored code `code` is. Both hashes are always derived and
    /// compared, so a decoy passcode, the passcode and a wrong code take the
    /// same time.
    func match(_ code: String) -> Match {
        guard let record = try? load(), record.slots.count == 2 else { return .none }
        let isPasscode = Self.matches(code, record.slots[0], rounds: record.rounds)
        let isDecoy = Self.matches(code, record.slots[1], rounds: record.rounds)
        if isPasscode { return .passcode }
        return isDecoy ? .decoy : .none
    }

    // MARK: - Writing

    /// Set or change the passcode. The decoy slot is kept; a first passcode
    /// gets filler beside it.
    func setPasscode(_ code: String) throws(VaultError) {
        try validate(code)
        var record = try load() ?? Record(rounds: rounds, slots: [])
        if record.slots.count == 2 {
            guard !Self.matches(code, record.slots[1], rounds: record.rounds) else { throw .codeInUse }
            record = try rehashed(record, replacing: 0, with: code)
        } else {
            record = try Record(rounds: rounds, slots: [Self.slot(for: code, rounds: rounds), Self.filler()])
        }
        try save(record)
    }

    /// Set the decoy passcode, or replace it with filler for `nil`.
    ///
    /// `allowingPasscode` stores a code equal to the passcode without
    /// complaint. The decoy's own Change Passcode uses it: refusing there
    /// would tell whoever is typing that they just guessed the real one.
    func setDecoyPasscode(_ code: String?, allowingPasscode: Bool = false) throws(VaultError) {
        guard var record = try load(), record.slots.count == 2 else { throw .noPasscode }
        if let code {
            try validate(code)
            if !allowingPasscode, Self.matches(code, record.slots[0], rounds: record.rounds) { throw .codeInUse }
            record = try rehashed(record, replacing: 1, with: code)
        } else {
            record.slots[1] = try Self.filler()
        }
        try save(record)
    }

    /// Forget both codes.
    func remove() throws(VaultError) {
        do {
            try storage.delete()
        } catch {
            throw .storage(error)
        }
    }

    // MARK: - Record

    private func validate(_ code: String) throws(VaultError) {
        guard code.count == Self.codeLength, code.allSatisfy(\.isASCII), code.allSatisfy(\.isNumber) else {
            throw .invalidCode
        }
    }

    /// `record` with slot `index` holding `code`. The other slot's hash was
    /// derived with `record.rounds`, which it keeps.
    private func rehashed(_ record: Record, replacing index: Int, with code: String) throws(VaultError) -> Record {
        var record = record
        record.slots[index] = try Self.slot(for: code, rounds: record.rounds)
        return record
    }

    private func load() throws(VaultError) -> Record? {
        let data: Data?
        do {
            data = try storage.read()
        } catch {
            throw .storage(error)
        }
        guard let data else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private func save(_ record: Record) throws(VaultError) {
        guard let data = try? JSONEncoder().encode(record) else { throw .invalidCode }
        do {
            try storage.write(data)
        } catch {
            throw .storage(error)
        }
    }

    // MARK: - Hashing

    private static func slot(for code: String, rounds: Int) throws(VaultError) -> Record.Slot {
        let salt = try randomBytes(saltByteCount)
        guard let hash = derive(code, salt: salt, rounds: rounds) else { throw .invalidCode }
        return Record.Slot(salt: salt, hash: hash)
    }

    /// A slot no code matches: its hash is random, never derived.
    private static func filler() throws(VaultError) -> Record.Slot {
        try Record.Slot(salt: randomBytes(saltByteCount), hash: randomBytes(hashByteCount))
    }

    private static func matches(_ code: String, _ slot: Record.Slot, rounds: Int) -> Bool {
        guard let derived = derive(code, salt: slot.salt, rounds: rounds), derived.count == slot.hash.count else {
            return false
        }
        // Constant time: every byte is compared whatever the earlier ones were.
        var difference: UInt8 = 0
        for (a, b) in zip(derived, slot.hash) {
            difference |= a ^ b
        }
        return difference == 0
    }

    private static func derive(_ code: String, salt: Data, rounds: Int) -> Data? {
        let password = Data(code.utf8)
        var derived = Data(count: hashByteCount)
        let status: Int32 = derived.withUnsafeMutableBytes { derivedBuffer in
            salt.withUnsafeBytes { saltBuffer in
                password.withUnsafeBytes { passwordBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress?.assumingMemoryBound(to: CChar.self),
                        password.count,
                        saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(rounds),
                        derivedBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        hashByteCount,
                    )
                }
            }
        }
        return status == kCCSuccess ? derived : nil
    }

    private static func randomBytes(_ count: Int) throws(VaultError) -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw .invalidCode }
        return bytes
    }
}
