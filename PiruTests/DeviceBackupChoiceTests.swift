import Foundation
import SwiftData
import Testing
@testable import Piru

// Nested in the folder suite, which is serialized: changing the choice moves
// the process-wide write epoch, which cancels a write another suite has in flight.
extension BackupFolderTests {
    /// What device backups carry: the journal, Piru's encrypted backup in its
    /// place, or nothing at all.
    @Suite("BackupManager — what device backups carry", .serialized)
    @MainActor
    struct DeviceBackupChoiceTests {
        private struct Setup {
            let fixture: LensFixture
            let manager: BackupManager
            let sealedFile: URL
            let store: URL
            let context: ModelContext
        }

        /// A passphrase-kind sealer that seals nothing, so a copy may stand in
        /// for the journal without iCloud.
        private static func setUp() throws -> Setup {
            let fixture = try LensFixture()
            let context = try #require(fixture.directory.openedActiveContainer).mainContext
            context.insert(DoseEntry(substance: "Ketamine", amount: 10))
            try context.save()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("device-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sealedFile = folder.appendingPathComponent(BackupManager.backupFilename)
            let sealer = BackupManager.AutomaticSealer(seal: { $0 }, identity: { "test-key" }, kind: { .passphrase })
            let manager = BackupManager(
                defaults: fixture.defaults, directory: fixture.directory, localBackup: sealedFile, sealer: sealer, minInterval: 0,
            )
            return Setup(
                fixture: fixture, manager: manager, sealedFile: sealedFile,
                store: fixture.directory.storeURL(for: fixture.directory.owner), context: context,
            )
        }

        @Test
        func `Device backups carry the journal until the user chooses otherwise`() throws {
            let setup = try Self.setUp()
            #expect(setup.manager.deviceBackupChoice == .journal)
            setup.manager.refreshDeviceBackupExclusion()
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `Nothing takes the journal out at once and writes no copy`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)

            #expect(setup.manager.deviceBackupChoice == .nothing)
            #expect(setup.manager.journalExcludedFromDeviceBackups)
            #expect(DeviceBackupExclusion.isExcluded(setup.store))
            #expect(!FileManager.default.fileExists(atPath: setup.sealedFile.path))

            // A run with nothing chosen writes no sealed file either.
            setup.context.insert(DoseEntry(substance: "Caffeine", amount: 100))
            try setup.context.save()
            await setup.manager.runAutomaticBackup(context: setup.context)
            #expect(!FileManager.default.fileExists(atPath: setup.sealedFile.path))
            #expect(DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `From the encrypted backup to nothing, the sealed file goes and the journal stays out`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.encryptedBackup, context: setup.context)
            #expect(FileManager.default.fileExists(atPath: setup.sealedFile.path))
            #expect(DeviceBackupExclusion.isExcluded(setup.store))

            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            #expect(!FileManager.default.fileExists(atPath: setup.sealedFile.path))
            #expect(DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `Back to the journal puts it into device backups again`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            await setup.manager.setDeviceBackupChoice(.journal, context: setup.context)
            #expect(!setup.manager.journalExcludedFromDeviceBackups)
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `The choice survives a relaunch`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            let relaunch = BackupManager(
                defaults: setup.fixture.defaults, directory: setup.fixture.directory, localBackup: setup.sealedFile,
            )
            #expect(relaunch.deviceBackupChoice == .nothing)
        }

        @Test
        func `A backup folder in Piru's own Documents stays out of device backups with nothing chosen`() async throws {
            let setup = try Self.setUp()
            let folder = setup.sealedFile.deletingLastPathComponent()
            try await setup.manager.setBackupFolder(
                bookmark: BackupManager.bookmark(for: folder), name: "Piru", context: setup.context,
            )
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            await setup.manager.backUpNow(context: setup.context)
            #expect(FileManager.default.fileExists(atPath: setup.sealedFile.path))
            #expect(DeviceBackupExclusion.isExcluded(setup.sealedFile))

            await setup.manager.setDeviceBackupChoice(.journal, context: setup.context)
            await setup.manager.backUpNow(context: setup.context)
            #expect(!DeviceBackupExclusion.isExcluded(setup.sealedFile))
        }

        @Test
        func `A backup folder deeper in Piru's own Documents stays out of device backups with nothing chosen`() async throws {
            let setup = try Self.setUp()
            let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
            let folder = documents.appendingPathComponent("device-choice-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let copy = folder.appendingPathComponent(BackupManager.backupFilename)

            try await setup.manager.setBackupFolder(
                bookmark: BackupManager.bookmark(for: folder), name: "Backups", context: setup.context,
            )
            #expect(!setup.manager.journalHasCopyOffDevice)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            #expect(DeviceBackupExclusion.isExcluded(copy))
            await setup.manager.backUpNow(context: setup.context)
            #expect(DeviceBackupExclusion.isExcluded(copy))

            await setup.manager.setDeviceBackupChoice(.journal, context: setup.context)
            #expect(!DeviceBackupExclusion.isExcluded(copy))
        }

        @Test
        func `Delete Everything removes a backup folder's copy inside Piru, not one outside`() async throws {
            let setup = try Self.setUp()
            let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
            let inside = documents.appendingPathComponent("delete-\(UUID().uuidString)")
            let outside = FileManager.default.temporaryDirectory.appendingPathComponent("keep-\(UUID().uuidString)")
            for folder in [inside, outside] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: inside) }

            try await setup.manager.setBackupFolder(
                bookmark: BackupManager.bookmark(for: outside), name: "Nextcloud", context: setup.context,
            )
            await setup.manager.disableAndRemoveBackup()
            #expect(FileManager.default.fileExists(atPath: outside.appendingPathComponent(BackupManager.backupFilename).path))

            try await setup.manager.setBackupFolder(
                bookmark: BackupManager.bookmark(for: inside), name: "Backups", context: setup.context,
            )
            let copy = inside.appendingPathComponent(BackupManager.backupFilename)
            #expect(FileManager.default.fileExists(atPath: copy.path))
            await setup.manager.disableAndRemoveBackup()
            #expect(!FileManager.default.fileExists(atPath: copy.path))
        }

        @Test
        func `A backup folder outside the app is a copy off the device`() async throws {
            let setup = try Self.setUp()
            #expect(!setup.manager.journalHasCopyOffDevice)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("off-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await setup.manager.setBackupFolder(
                bookmark: BackupManager.bookmark(for: folder), name: "Nextcloud", context: setup.context,
            )
            #expect(setup.manager.journalHasCopyOffDevice)
        }

        @Test
        func `The decoy journal cannot change what device backups carry`() async throws {
            let setup = try Self.setUp()
            _ = try setup.fixture.directory.addDecoyProfile()
            try setup.fixture.show(.decoy)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            #expect(setup.manager.deviceBackupChoice == .journal)
        }
    }
}
