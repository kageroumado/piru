import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("Privacy — device backups")
struct DeviceBackupExclusionTests {
    private typealias Copy = DeviceBackupExclusion.RestorableCopy

    private func copy(
        optedIn: Bool = true, succeeded: Bool = true, file: Bool = true, key: BackupCrypto.AutomaticKey = .deviceKey,
        readable: Bool = true, iCloud: Bool = true, holds: Bool = true,
    ) -> Copy {
        Copy(
            optedIn: optedIn, lastBackupSucceeded: succeeded, sealedFileExists: file, holdsEveryChange: holds, key: key,
            keyReadable: readable, iCloudSignedIn: iCloud,
        )
    }

    @Test
    func `The journal stays in device backups until the user asks otherwise`() {
        #expect(!DeviceBackupExclusion.mayExclude(copy(optedIn: false)))
        #expect(!DeviceBackupExclusion.mayExclude(copy(optedIn: false, key: .passphrase)))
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
    func `A journal changed after its copy stays in device backups`() {
        #expect(!DeviceBackupExclusion.mayExclude(copy(holds: false)))
        #expect(!DeviceBackupExclusion.mayExclude(copy(key: .passphrase, iCloud: false, holds: false)))
    }

    @Test
    func `A store or its write-ahead log written after the copy is a change`() throws {
        let fm = FileManager.default
        let container = fm.backedUpTemporaryDirectory.appendingPathComponent("changed-\(UUID().uuidString)")
        try fm.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: container) }
        let copy = Date(timeIntervalSince1970: 1_800_000_000)
        func write(_ name: String, _ text: String, at date: Date) throws {
            let url = container.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        func changed() -> Bool {
            DeviceBackupExclusion.changed(after: copy, storeFileNames: ["default.store"], container: container)
        }

        try write("default.store", "rows", at: copy.addingTimeInterval(-60))
        try write("default.store-wal", "frames", at: copy.addingTimeInterval(-30))
        #expect(!changed())
        // SQLite makes an empty log at each open, and reads write the index.
        try write("default.store-wal", "", at: copy.addingTimeInterval(60))
        try write("default.store-shm", "index", at: copy.addingTimeInterval(60))
        // Another journal's store is not this one.
        try write("profile-x.store-wal", "frames", at: copy.addingTimeInterval(60))
        #expect(!changed())

        try write("default.store-wal", "frames", at: copy.addingTimeInterval(60))
        #expect(changed())
        try write("default.store-wal", "frames", at: copy.addingTimeInterval(-30))
        try write("default.store", "rows", at: copy.addingTimeInterval(1))
        #expect(changed())
    }

    @Test
    func `Every file of a listed store is flagged, and other stores are left in`() throws {
        let fm = FileManager.default
        let container = fm.backedUpTemporaryDirectory.appendingPathComponent("exclusion-\(UUID().uuidString)")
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

        // Without a restorable copy every store goes back into device
        // backups. The caches stay out: each is rebuilt from its journal.
        DeviceBackupExclusion.apply(
            excluded: false, storeFileNames: ["default.store", other], container: container, caches: caches,
        )
        for name in journal {
            #expect(!DeviceBackupExclusion.isExcluded(container.appendingPathComponent(name)), "\(name)")
        }
        #expect(DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("timeline-strip.cache")))
        #expect(!DeviceBackupExclusion.isExcluded(caches.appendingPathComponent("skins.json")))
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

    @Test
    func `A backup key reads back from the text it was shown as`() {
        let key = Data((0 ..< 32).map { UInt8(($0 * 7 + 3) % 256) })
        let text = BackupCrypto.keyText(key)
        // 16 groups of four hex digits.
        #expect(text.split(separator: " ").count == 16)
        #expect(text.split(separator: " ").allSatisfy { $0.count == 4 && $0.allSatisfy(\.isHexDigit) })
        #expect(BackupCrypto.parseKeyText(text) == key)
        // As it comes back from a note or a message: lowercase, line breaks, dashes.
        let retyped = text.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "-0", with: "\n0")
        #expect(BackupCrypto.parseKeyText("  " + retyped + "\n") == key)

        #expect(BackupCrypto.parseKeyText("") == nil)
        #expect(BackupCrypto.parseKeyText(String(text.dropLast())) == nil)
        #expect(BackupCrypto.parseKeyText(text + "0") == nil)
        // A passphrase is no key, however long.
        #expect(BackupCrypto.parseKeyText(String(repeating: "correct horse ", count: 6)) == nil)
        #expect(BackupCrypto.parseKeyText(text.replacingOccurrences(of: "0", with: "O")) == nil)
    }

    @Test
    func `Only the key that sealed a backup is taken for it`() throws {
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        let sealed = try BackupCrypto.encrypt(Data("journal".utf8), deviceKey: key)
        #expect(try BackupCrypto.inspect(sealed).kind == .deviceKey)

        #expect(BackupCrypto.deviceKey(keyData, opens: sealed))
        // What the user reads off one device and types into another.
        let typed = try #require(BackupCrypto.parseKeyText(BackupCrypto.keyText(keyData)))
        #expect(BackupCrypto.deviceKey(typed, opens: sealed))

        let other = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        #expect(!BackupCrypto.deviceKey(other, opens: sealed))
        #expect(!BackupCrypto.deviceKey(keyData.prefix(16), opens: sealed))
        #expect(!BackupCrypto.deviceKey(keyData, opens: Data("not a backup".utf8)))
        // A passphrase backup has no device key to match.
        let stored = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        let passphraseSealed = try BackupCrypto.encrypt(Data("journal".utf8), with: stored)
        #expect(!BackupCrypto.deviceKey(stored.key, opens: passphraseSealed))
    }

    @Test
    func `A device-key backup with its header changed does not open`() throws {
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        let sealed = try BackupCrypto.encrypt(Data("journal".utf8), deviceKey: key)
        var json = try #require(JSONSerialization.jsonObject(with: sealed) as? [String: Any])
        let keyID = try #require(json["keyID"] as? String)
        #expect(keyID.count == 16)

        // The key id is bound into what the seal authenticates.
        json["keyID"] = String(keyID.reversed())
        #expect(try !BackupCrypto.deviceKey(keyData, opens: JSONSerialization.data(withJSONObject: json)))
        // So is the kind: a device-key seal relabeled is no passphrase backup.
        json["keyID"] = keyID
        json["kind"] = "passphrase"
        #expect(try !BackupCrypto.deviceKey(keyData, opens: JSONSerialization.data(withJSONObject: json)))
        json["kind"] = "deviceKey"
        #expect(try BackupCrypto.deviceKey(keyData, opens: JSONSerialization.data(withJSONObject: json)))
    }

    @Test
    func `A passphrase key is named by its salt, never by the key`() throws {
        let stored = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        let identity = BackupCrypto.identity(of: stored)
        #expect(identity == "passphrase:" + stored.salt.base64EncodedString())
        // The same passphrase set up again is another key, with another name.
        let again = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        #expect(BackupCrypto.identity(of: again) != identity)
    }
}
