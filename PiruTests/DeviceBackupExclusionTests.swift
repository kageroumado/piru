import Foundation
import Testing
@testable import Piru

@Suite("Privacy — device backups")
struct DeviceBackupExclusionTests {
    private typealias Copy = DeviceBackupExclusion.RestorableCopy

    private func copy(
        succeeded: Bool = true, file: Bool = true, key: BackupCrypto.AutomaticKey = .deviceKey,
        readable: Bool = true, iCloud: Bool = true,
    ) -> Copy {
        Copy(lastBackupSucceeded: succeeded, sealedFileExists: file, key: key, keyReadable: readable, iCloudSignedIn: iCloud)
    }

    @Test
    func `The journal leaves device backups only with a restorable copy`() {
        #expect(DeviceBackupExclusion.mayExclude(copy()))
        // No backup yet, a failed one, or a missing file: stay in.
        #expect(!DeviceBackupExclusion.mayExclude(copy(succeeded: false)))
        #expect(!DeviceBackupExclusion.mayExclude(copy(file: false)))
        #expect(!DeviceBackupExclusion.mayExclude(copy(readable: false)))
        // The device key reaches another device through iCloud Keychain alone.
        #expect(!DeviceBackupExclusion.mayExclude(copy(iCloud: false)))
        // A passphrase travels in the user's head.
        #expect(DeviceBackupExclusion.mayExclude(copy(key: .passphrase, iCloud: false)))
        #expect(!DeviceBackupExclusion.mayExclude(copy(succeeded: false, key: .passphrase)))
    }

    @Test
    func `Every file of a listed store is flagged, and other stores are left in`() throws {
        let fm = FileManager.default
        let container = fm.temporaryDirectory.appendingPathComponent("exclusion-\(UUID().uuidString)")
        let caches = container.appendingPathComponent("support")
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: container) }

        let other = "profile-\(UUID().uuidString.lowercased()).store"
        let stays = "profile-\(UUID().uuidString.lowercased()).store"
        let journal = [
            "default.store", "default.store-wal", "default.store-shm",
            "default.store.prerestore-1700000000", "default.store.prerestore-1700000000-wal",
            other, other + "-wal",
        ]
        let left = [stays, stays + "-wal", "profiles.json", "default.storefront"]
        for name in journal + left {
            try Data("x".utf8).write(to: container.appendingPathComponent(name))
        }
        for name in ["timeline-strip.cache", "timeline-strip.key", "journal-derive.cache", "body-levels.key", "skins.json"] {
            try Data("x".utf8).write(to: caches.appendingPathComponent(name))
        }

        DeviceBackupExclusion.apply(
            excluded: true, storeFileNames: ["default.store", other], container: container, caches: caches,
        )
        for name in journal {
            #expect(DeviceBackupExclusion.isExcluded(container.appendingPathComponent(name)), "\(name)")
        }
        for name in left {
            #expect(!DeviceBackupExclusion.isExcluded(container.appendingPathComponent(name)), "\(name)")
        }
        #expect(DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("timeline-strip.cache")))
        #expect(DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("body-levels.key")))
        #expect(!DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("skins.json")))

        // A sidecar SQLite made again carries no flag until the next pass.
        let wal = container.appendingPathComponent("default.store-wal")
        try fm.removeItem(at: wal)
        try Data("y".utf8).write(to: wal)
        #expect(!DeviceBackupExclusion.isExcluded(wal))
        DeviceBackupExclusion.apply(
            excluded: true, storeFileNames: ["default.store", other], container: container, caches: caches,
        )
        #expect(DeviceBackupExclusion.isExcluded(wal))

        // Without a restorable copy everything goes back into device backups.
        DeviceBackupExclusion.apply(
            excluded: false, storeFileNames: ["default.store", other], container: container, caches: caches,
        )
        for name in journal {
            #expect(!DeviceBackupExclusion.isExcluded(container.appendingPathComponent(name)), "\(name)")
        }
        #expect(!DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("timeline-strip.cache")))
    }

    @Test
    func `A passphrase-sealed automatic backup opens with the key here and the passphrase elsewhere`() throws {
        let stored = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        let sealed = try BackupCrypto.encrypt(Data("journal".utf8), with: stored)
        #expect(try BackupCrypto.inspect(sealed).kind == .passphrase)

        // This device: the derived key is in its Keychain, nothing is typed.
        #expect(try BackupCrypto.decrypt(sealed, passphrase: nil, storedKey: stored) == Data("journal".utf8))
        // Another device: the passphrase, and no stored key.
        #expect(try BackupCrypto.decrypt(sealed, passphrase: "correct horse battery staple", storedKey: nil) == Data("journal".utf8))
        #expect(throws: BackupCrypto.BackupError.emptyPassphrase) {
            try BackupCrypto.decrypt(sealed, passphrase: nil, storedKey: nil)
        }
        #expect(throws: BackupCrypto.BackupError.decryptionFailed) {
            try BackupCrypto.decrypt(sealed, passphrase: "wrong passphrase entirely", storedKey: nil)
        }
        // A key from another passphrase setup is not tried.
        let another = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        #expect(throws: BackupCrypto.BackupError.emptyPassphrase) {
            try BackupCrypto.decrypt(sealed, passphrase: nil, storedKey: another)
        }
    }
}
