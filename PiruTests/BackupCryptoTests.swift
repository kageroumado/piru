import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("BackupCrypto — passphrase round-trip")
nonisolated struct BackupCryptoPassphraseTests {
    private static let fastTestRounds = 100_000
    let plaintext = Data("the quick brown fox logs a dose".utf8)

    @Test
    func `Encrypts and decrypts with the correct passphrase`() throws {
        let envelope = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: "correct horse battery staple",
            rounds: Self.fastTestRounds,
        )
        let recovered = try BackupCrypto.decrypt(envelope, passphrase: "correct horse battery staple")
        #expect(recovered == plaintext)
    }

    @Test
    func `Wrong passphrase fails with the opaque error`() throws {
        let envelope = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: "correct horse battery staple",
            rounds: Self.fastTestRounds,
        )
        #expect(throws: BackupCrypto.BackupError.decryptionFailed) {
            _ = try BackupCrypto.decrypt(envelope, passphrase: "Tr0ub4dor&3")
        }
    }

    @Test
    func `Empty passphrase is rejected on encrypt`() {
        #expect(throws: BackupCrypto.BackupError.emptyPassphrase) {
            _ = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "", rounds: Self.fastTestRounds)
        }
    }

    @Test
    func `Out-of-bounds PBKDF2 rounds are rejected on encrypt`() {
        for invalidRounds in [-1, 0, 99_999, 10_000_001, 5_000_000_000] {
            #expect(throws: BackupCrypto.BackupError.keyDerivationFailed) {
                _ = try BackupCrypto.encryptWithPassphrase(
                    plaintext,
                    passphrase: "correct horse battery staple",
                    rounds: invalidRounds,
                )
            }
        }
    }

    @Test
    func `Whitespace-only passphrase still encrypts (not trimmed to empty)`() throws {
        // We normalize (NFC) but do not trim — a passphrase of spaces is a valid
        // (if unwise) secret and must round-trip exactly.
        let envelope = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: "   ",
            rounds: Self.fastTestRounds,
        )
        let recovered = try BackupCrypto.decrypt(envelope, passphrase: "   ")
        #expect(recovered == plaintext)
    }

    @Test
    func `Missing passphrase on a passphrase backup fails`() throws {
        let envelope = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: "hunter2",
            rounds: Self.fastTestRounds,
        )
        #expect(throws: BackupCrypto.BackupError.emptyPassphrase) {
            _ = try BackupCrypto.decrypt(envelope, passphrase: nil)
        }
    }

    @Test
    func `Unicode-normalization equivalence: decomposed and precomposed match`() throws {
        // "café" precomposed (U+00E9) vs decomposed (e + U+0301) must derive the
        // same key after NFC normalization.
        let precomposed = "caf\u{00E9}"
        let decomposed = "cafe\u{0301}"
        let envelope = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: precomposed,
            rounds: Self.fastTestRounds,
        )
        let recovered = try BackupCrypto.decrypt(envelope, passphrase: decomposed)
        #expect(recovered == plaintext)
    }
}

@Suite("BackupCrypto — integrity & tamper")
nonisolated struct BackupCryptoIntegrityTests {
    private static let passphrase = "a-reasonably-long-passphrase"
    // Each test decodes its own copy before tampering with the envelope.
    private static let envelopeData = Result {
        try BackupCrypto.encryptWithPassphrase(
            Data("sensitive journal data".utf8),
            passphrase: passphrase,
            rounds: 100_000,
        )
    }

    /// Re-encode an envelope with the same coding strategy BackupCrypto uses, so
    /// a tampered re-encode is rejected by GCM (not by a date-format mismatch).
    private func reencode(_ env: BackupCrypto.Envelope) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.dataEncodingStrategy = .base64
        return try e.encode(env)
    }

    @Test
    func `Flipping a byte of the sealed ciphertext fails authentication`() throws {
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        var sealed = env.sealed
        // Flip a bit in the middle of the ciphertext (past the 12-byte nonce).
        let idx = sealed.startIndex + sealed.count / 2
        sealed[idx] ^= 0xFF
        env.sealed = sealed
        let tampered = try reencode(env)
        #expect(throws: BackupCrypto.BackupError.decryptionFailed) {
            _ = try BackupCrypto.decrypt(tampered, passphrase: Self.passphrase)
        }
    }

    @Test
    func `Garbage data is reported as malformed, not a crash`() {
        let garbage = Data("not even json".utf8)
        #expect(throws: BackupCrypto.BackupError.malformed) {
            _ = try BackupCrypto.inspect(garbage)
        }
    }

    @Test
    func `A future format version is rejected as unsupported`() throws {
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        env.format = 999
        let bumped = try reencode(env)
        #expect(throws: BackupCrypto.BackupError.unsupportedFormat(999)) {
            _ = try BackupCrypto.inspect(bumped)
        }
    }

    @Test
    func `An absurd PBKDF2 work factor is rejected before it can run`() throws {
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        env.kdf?.rounds = 100_000_000 // above the read ceiling
        let hostile = try reencode(env)
        // Rejected at the gate — never reaches CCKeyDerivationPBKDF.
        #expect(throws: BackupCrypto.BackupError.malformed) {
            _ = try BackupCrypto.decrypt(hostile, passphrase: Self.passphrase)
        }
    }

    @Test
    func `A rounds value beyond UInt32 is rejected, not trapped`() throws {
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        env.kdf?.rounds = 5_000_000_000 // would trap `UInt32(rounds)` if it got that far
        let hostile = try reencode(env)
        #expect(throws: BackupCrypto.BackupError.malformed) {
            _ = try BackupCrypto.inspect(hostile)
        }
    }

    @Test
    func `A wrong-length salt is rejected as malformed`() throws {
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        env.kdf?.salt = Data(repeating: 0, count: 8) // not the 16-byte salt we require
        let hostile = try reencode(env)
        #expect(throws: BackupCrypto.BackupError.malformed) {
            _ = try BackupCrypto.inspect(hostile)
        }
    }

    @Test
    func `Swapping in a different salt fails to decrypt`() throws {
        // The salt is bound into the header AAD and feeds key derivation, so
        // replacing it with another valid-length salt can't open the backup.
        var env = try BackupCrypto.inspect(Self.envelopeData.get())
        env.kdf?.salt = Data(repeating: 0xAB, count: 16)
        let tampered = try reencode(env)
        #expect(throws: BackupCrypto.BackupError.decryptionFailed) {
            _ = try BackupCrypto.decrypt(tampered, passphrase: Self.passphrase)
        }
    }
}

@Suite("BackupCrypto — envelope metadata")
nonisolated struct BackupCryptoEnvelopeTests {
    private static let fastTestRounds = 100_000
    let plaintext = Data("payload".utf8)

    @Test
    func `inspect() reveals kind and KDF params without the plaintext`() throws {
        let envelopeData = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "pw")
        let env = try BackupCrypto.inspect(envelopeData)
        #expect(env.kind == .passphrase)
        #expect(env.format == BackupCrypto.format)
        #expect(env.kdf?.algorithm == "pbkdf2-hmac-sha256")
        #expect(env.kdf?.rounds == BackupCrypto.pbkdf2Rounds)
        #expect(env.kdf?.salt.count == 16)
        #expect(!env.sealed.isEmpty)
        #expect(try BackupCrypto.decrypt(envelopeData, passphrase: "pw") == plaintext)
    }

    @Test
    func `Two encryptions of identical plaintext produce different salts and ciphertext`() throws {
        let a = try BackupCrypto.inspect(
            BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "pw", rounds: Self.fastTestRounds),
        )
        let b = try BackupCrypto.inspect(
            BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "pw", rounds: Self.fastTestRounds),
        )
        #expect(a.kdf?.salt != b.kdf?.salt)
        #expect(a.sealed != b.sealed)
    }

    @Test
    func `createdAt is recorded from the supplied clock`() throws {
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let envelopeData = try BackupCrypto.encryptWithPassphrase(
            plaintext,
            passphrase: "pw",
            rounds: Self.fastTestRounds,
            now: when,
        )
        let env = try BackupCrypto.inspect(envelopeData)
        #expect(abs(env.createdAt.timeIntervalSince(when)) < 1)
    }
}

/// A backup sealed with another device's key, restored where that key never
/// arrived (an Android phone, an iPhone without iCloud Keychain): the restore
/// asks for the key that device shows and opens the file with it.
@Suite("BackupCrypto — another device's key")
struct BackupCryptoForeignDeviceKeyTests {
    let plaintext = Data("a journal sealed on an iPhone".utf8)
    let foreignKey = SymmetricKey(size: .bits256)

    private var foreignKeyBytes: Data {
        foreignKey.withUnsafeBytes { Data($0) }
    }

    private func sealed() throws -> Data {
        try BackupCrypto.encrypt(plaintext, deviceKey: foreignKey)
    }

    private func locked() throws -> BackupFileImport.LockedBackup {
        try BackupFileImport.LockedBackup(envelope: sealed(), needsPassphrase: false)
    }

    @Test
    func `This device's key reports the backup as needing its own key`() {
        #expect(throws: BackupCrypto.BackupError.deviceKeyUnavailable) {
            try BackupCrypto.decrypt(sealed(), passphrase: nil)
        }
    }

    @Test
    func `The sealing key opens it without becoming this device's key`() throws {
        let before = BackupCrypto.automaticKeyIdentity()
        #expect(try BackupCrypto.decrypt(sealed(), deviceKey: foreignKeyBytes) == plaintext)
        #expect(BackupCrypto.automaticKeyIdentity() == before)
    }

    @Test
    func `Any other key fails with the opaque error`() {
        let other = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        #expect(throws: BackupCrypto.BackupError.decryptionFailed) {
            try BackupCrypto.decrypt(sealed(), deviceKey: other)
        }
    }

    @Test
    func `A passphrase backup is not opened with a key`() throws {
        let envelope = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "pw", rounds: 100_000)
        #expect(throws: BackupCrypto.BackupError.malformed) {
            try BackupCrypto.decrypt(envelope, deviceKey: foreignKeyBytes)
        }
    }

    @Test
    func `The key as that device shows it unlocks a picked file`() async throws {
        let text = BackupCrypto.keyText(foreignKeyBytes)
        #expect(try await BackupFileImport.unlock(locked(), keyText: text).plaintext == plaintext)
        #expect(try await BackupFileImport.unlock(locked(), keyText: text.lowercased()).plaintext == plaintext)
    }

    @Test
    func `A wrong key says it doesn't open this backup`() async {
        let other = BackupCrypto.keyText(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
        await #expect {
            try await BackupFileImport.unlock(locked(), keyText: other)
        } throws: { error in
            guard case .keyDoesNotOpenBackup = error as? BackupManager.ManagerError else { return false }
            return true
        }
    }

    @Test
    func `Text that spells no key is refused before decrypting`() async {
        await #expect {
            try await BackupFileImport.unlock(locked(), keyText: "not a key")
        } throws: { error in
            guard case .notABackupKey = error as? BackupManager.ManagerError else { return false }
            return true
        }
    }
}

/// Whose key sealed a backup decides whether its public links come back: only a key this
/// device holds says the owner sealed it. A passphrase or a key typed in could be anyone's.
@Suite("BackupCrypto — sealed with this device's own key")
struct BackupCryptoOwnKeyTests {
    let plaintext = Data("a journal and its links".utf8)

    @Test
    func `A backup the device key sealed is the device's own, and only under that key`() throws {
        let deviceKey = SymmetricKey(size: .bits256)
        let sealed = try BackupCrypto.encrypt(plaintext, deviceKey: deviceKey)
        #expect(BackupCrypto.opensWithOwnKey(sealed, storedKey: nil, deviceKey: deviceKey))
        #expect(!BackupCrypto.opensWithOwnKey(sealed, storedKey: nil, deviceKey: SymmetricKey(size: .bits256)))
        #expect(!BackupCrypto.opensWithOwnKey(sealed, storedKey: nil, deviceKey: nil))
    }

    @Test
    func `An automatic backup under the stored passphrase key is the device's own, and an export with the same passphrase is not`() throws {
        let stored = try BackupCrypto.makePassphraseKey("own words", rounds: 100_000)
        let automatic = try BackupCrypto.encrypt(plaintext, with: stored)
        #expect(BackupCrypto.opensWithOwnKey(automatic, storedKey: stored, deviceKey: nil))
        #expect(!BackupCrypto.opensWithOwnKey(automatic, storedKey: nil, deviceKey: SymmetricKey(size: .bits256)))

        let exported = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "own words", rounds: 100_000)
        #expect(!BackupCrypto.opensWithOwnKey(exported, storedKey: stored, deviceKey: nil))
    }

    @Test
    func `A backup that names the stored key's salt but was sealed under another key is not the device's own`() throws {
        let stored = try BackupCrypto.makePassphraseKey("own words", rounds: 100_000)
        let other = try BackupCrypto.makePassphraseKey("someone else's", rounds: 100_000)
        let forged = try BackupCrypto.encrypt(
            plaintext, with: BackupCrypto.StoredPassphraseKey(salt: stored.salt, rounds: stored.rounds, key: other.key),
        )
        #expect(!BackupCrypto.opensWithOwnKey(forged, storedKey: stored, deviceKey: nil))
    }

    @Test
    func `A backup opened with a typed passphrase or a typed key is not the device's own`() async throws {
        let exported = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "pw", rounds: 100_000)
        let byPassphrase = try await BackupFileImport.unlock(
            BackupFileImport.LockedBackup(envelope: exported, needsPassphrase: true), passphrase: "pw",
        )
        #expect(byPassphrase.plaintext == plaintext)
        #expect(!byPassphrase.sealedWithOwnKey)

        let key = SymmetricKey(size: .bits256)
        let sealed = try BackupCrypto.encrypt(plaintext, deviceKey: key)
        let byKey = try await BackupFileImport.unlock(
            BackupFileImport.LockedBackup(envelope: sealed, needsPassphrase: false),
            keyText: BackupCrypto.keyText(key.withUnsafeBytes { Data($0) }),
        )
        #expect(byKey.plaintext == plaintext)
        #expect(!byKey.sealedWithOwnKey)
    }
}

/// The decoy journal opens a backup as a device without its own keys would.
@Suite("Backups opened without this device's keys")
nonisolated struct BackupOpenWithoutOwnKeysTests {
    private let plaintext = Data("journal".utf8)

    @Test
    func `A device-key backup reads as sealed with a key this device lacks`() throws {
        let envelope = try BackupCrypto.encrypt(plaintext, deviceKey: SymmetricKey(size: .bits256))
        #expect(throws: BackupCrypto.BackupError.deviceKeyUnavailable) {
            try BackupCrypto.decryptWithoutOwnKeys(envelope, passphrase: "anything")
        }
    }

    @Test
    func `An automatic backup asks for its passphrase instead of opening with the kept key`() throws {
        let stored = try BackupCrypto.makePassphraseKey("correct horse", rounds: 100_000)
        let envelope = try BackupCrypto.encrypt(plaintext, with: stored)
        #expect(throws: BackupCrypto.BackupError.emptyPassphrase) {
            try BackupCrypto.decryptWithoutOwnKeys(envelope, passphrase: nil)
        }
        #expect(try BackupCrypto.decryptWithoutOwnKeys(envelope, passphrase: "correct horse") == plaintext)
    }
}
