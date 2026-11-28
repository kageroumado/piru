import Foundation
import Synchronization
import Testing
@testable import Piru

/// A secret kept in memory, which can be made to read as a locked device.
final class InMemorySecretStorage: SecretStorage {
    private struct State {
        var data: Data?
        var locked = false
    }

    private let state = Mutex(State())

    var stored: Data? {
        state.withLock { $0.data }
    }

    func setDeviceLocked(_ locked: Bool) {
        state.withLock { $0.locked = locked }
    }

    func read() throws(SecretStorageError) -> Data? {
        let (data, locked) = state.withLock { ($0.data, $0.locked) }
        if locked { throw .deviceLocked }
        return data
    }

    func write(_ data: Data) throws(SecretStorageError) {
        let locked = state.withLock { state in
            if !state.locked { state.data = data }
            return state.locked
        }
        if locked { throw .deviceLocked }
    }

    func delete() throws(SecretStorageError) {
        let locked = state.withLock { state in
            if !state.locked { state.data = nil }
            return state.locked
        }
        if locked { throw .deviceLocked }
    }
}

@Suite("Privacy — passcode vault")
struct PasscodeVaultTests {
    private func makeVault() -> (PasscodeVault, InMemorySecretStorage) {
        let storage = InMemorySecretStorage()
        return (PasscodeVault(storage: storage, rounds: 1_000), storage)
    }

    /// The stored secret's JSON, as key paths to value kinds: its shape with
    /// the salts and hashes taken out.
    private func shape(_ data: Data?) throws -> String {
        let object = try JSONSerialization.jsonObject(with: #require(data))
        func describe(_ value: Any) -> String {
            switch value {
            case let dictionary as [String: Any]:
                "{" + dictionary.keys.sorted().map { "\($0):\(describe(dictionary[$0]!))" }.joined(separator: ",") + "}"
            case let array as [Any]:
                "[" + array.map(describe).joined(separator: ",") + "]"
            case let string as String:
                "s\(string.count)"
            default:
                "n"
            }
        }
        return describe(object)
    }

    @Test
    func `A passcode matches itself and nothing else`() async throws {
        let (vault, _) = makeVault()
        #expect(await vault.presence() == .absent)
        try await vault.setPasscode("111111")
        #expect(await vault.presence() == .present)
        #expect(await vault.match("111111") == .passcode)
        #expect(await vault.match("111112") == .none)
        #expect(await vault.match("") == .none)
    }

    @Test
    func `Only six digits make a passcode`() async {
        let (vault, _) = makeVault()
        for code in ["12345", "1234567", "12345a", "１２３４５６", ""] {
            await #expect(throws: PasscodeVault.VaultError.invalidCode) { try await vault.setPasscode(code) }
        }
        #expect(await vault.presence() == .absent)
    }

    @Test
    func `The decoy passcode opens the decoy and the passcode keeps working`() async throws {
        let (vault, _) = makeVault()
        try await vault.setPasscode("111111")
        try await vault.setDecoyPasscode("000000")
        #expect(await vault.match("000000") == .decoy)
        #expect(await vault.match("111111") == .passcode)
        #expect(await vault.match("222222") == .none)

        try await vault.setDecoyPasscode(nil)
        #expect(await vault.match("000000") == .none)
        #expect(await vault.match("111111") == .passcode)
    }

    @Test
    func `Changing the passcode keeps the decoy passcode`() async throws {
        let (vault, _) = makeVault()
        try await vault.setPasscode("111111")
        try await vault.setDecoyPasscode("000000")
        try await vault.setPasscode("333333")
        #expect(await vault.match("111111") == .none)
        #expect(await vault.match("333333") == .passcode)
        #expect(await vault.match("000000") == .decoy)
    }

    @Test
    func `The two codes must differ, except where refusing would tell`() async throws {
        let (vault, _) = makeVault()
        try await vault.setPasscode("111111")
        await #expect(throws: PasscodeVault.VaultError.codeInUse) { try await vault.setDecoyPasscode("111111") }
        try await vault.setDecoyPasscode("000000")
        await #expect(throws: PasscodeVault.VaultError.codeInUse) { try await vault.setPasscode("000000") }

        // From the decoy's own Change Passcode the collision is stored: the
        // passcode still opens the real journal, and nothing was confirmed.
        try await vault.setDecoyPasscode("111111", allowingPasscode: true)
        #expect(await vault.match("111111") == .passcode)
    }

    @Test
    func `The stored secret has the same shape with and without a decoy passcode`() async throws {
        let (vault, storage) = makeVault()
        try await vault.setPasscode("111111")
        let without = try shape(storage.stored)
        try await vault.setDecoyPasscode("000000")
        let with = try shape(storage.stored)
        try await vault.setDecoyPasscode(nil)
        let after = try shape(storage.stored)
        #expect(without == with)
        #expect(with == after)
    }

    @Test
    func `A decoy passcode needs a passcode first`() async {
        let (vault, _) = makeVault()
        await #expect(throws: PasscodeVault.VaultError.noPasscode) { try await vault.setDecoyPasscode("000000") }
    }

    @Test
    func `A locked device reads as unreadable, never as absent`() async throws {
        let (vault, storage) = makeVault()
        try await vault.setPasscode("111111")
        storage.setDeviceLocked(true)
        #expect(await vault.presence() == .unreadable)
        #expect(await vault.match("111111") == .none)
        await #expect(throws: PasscodeVault.VaultError.storage(.deviceLocked)) { try await vault.setPasscode("222222") }
        storage.setDeviceLocked(false)
        #expect(await vault.match("111111") == .passcode)
    }

    @Test
    func `Removing forgets both codes`() async throws {
        let (vault, storage) = makeVault()
        try await vault.setPasscode("111111")
        try await vault.setDecoyPasscode("000000")
        try await vault.remove()
        #expect(storage.stored == nil)
        #expect(await vault.match("111111") == .none)
        #expect(await vault.match("000000") == .none)
    }
}
