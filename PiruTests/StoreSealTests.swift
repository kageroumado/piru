import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Privacy — Seal When iPhone Locks", .serialized)
@MainActor
struct StoreSealTests {
    @Test
    func `Every journal file is sealed, and nothing else in the container`() {
        for name in [
            "default.store", "default.store-wal", "default.store-shm", "default.store.prerestore-1700000000",
            "profile-\(UUID().uuidString.lowercased()).store", "person-\(UUID().uuidString.lowercased()).store-wal",
            "held-notifications.json", "held-watch-doses.json",
        ] {
            #expect(StoreSeal.isJournalFile(name), "\(name)")
        }
        // The widgets read these while the phone is locked.
        for name in ["profiles.json", "people.json", "photos"] {
            #expect(!StoreSeal.isJournalFile(name), "\(name)")
        }
        #expect(StoreSeal.protection(sealed: true) == .complete)
        #expect(StoreSeal.protection(sealed: false) == .completeUntilFirstUserAuthentication)
    }

    @Test
    func `A file that is absent or opens is readable, so only a refusal reads as sealed shut`() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("seal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.seal.\(UUID().uuidString)"))
        let store = folder.appendingPathComponent("default.store")

        // No file yet: nothing is sealed.
        #expect(StoreSeal.canRead(store))
        try Data("x".utf8).write(to: store)
        #expect(StoreSeal.canRead(store))
        PrivacySettings.setSealsWhenLocked(true, defaults: defaults)
        #expect(!StoreSeal.isSealedShut(store, defaults: defaults))

        // A file iOS refuses to open, as it does for a sealed file on a
        // locked phone (stood in for here by taking the read permission away).
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: store.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.path) }
        #expect(!StoreSeal.canRead(store))
        #expect(StoreSeal.isSealedShut(store, defaults: defaults))
        // With the choice off, the same refusal is an ordinary open failure.
        PrivacySettings.setSealsWhenLocked(false, defaults: defaults)
        #expect(!StoreSeal.isSealedShut(store, defaults: defaults))
    }

    @Test
    func `Turning the seal on holds Hide Details on`() throws {
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.seal.\(UUID().uuidString)"))
        let store = PrivacyStore(defaults: defaults)
        var sealChanges = 0
        store.sealChanged = { sealChanges += 1 }
        #expect(!store.hidesDetails)

        store.setSealsWhenLocked(true)
        #expect(store.sealsWhenLocked)
        #expect(store.hidesDetails)
        // Switching Hide Details off does not show details while sealed.
        store.setHidesDetails(false)
        #expect(store.hidesDetails)

        store.setSealsWhenLocked(false)
        #expect(!store.hidesDetails)
        #expect(sealChanges == 2)
    }

    @Test
    func `Applying the seal never fails on a container it cannot protect`() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("seal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["default.store", "default.store-wal", "profiles.json"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        StoreSeal.apply(sealed: true, container: folder)
        StoreSeal.apply(sealed: false, container: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
    }
}
