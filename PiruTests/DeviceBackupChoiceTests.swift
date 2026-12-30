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
            /// Stand-ins for the app's own `Documents` and `Library`.
            let documents: URL
            let library: URL
        }

        /// A passphrase-kind sealer that seals nothing, so a copy may stand in
        /// for the journal without iCloud.
        private static func setUp() throws -> Setup {
            let fixture = try LensFixture()
            let context = try #require(fixture.directory.openedActiveContainer).mainContext
            context.insert(DoseEntry(substance: "Ketamine", amount: 10))
            try context.save()
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("device-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sealedFile = folder.appendingPathComponent(BackupManager.backupFilename)
            let documents = folder.appendingPathComponent("Documents")
            let library = folder.appendingPathComponent("Library")
            let sealer = BackupManager.AutomaticSealer(seal: { $0 }, identity: { "test-key" }, kind: { .passphrase })
            let manager = BackupManager(
                defaults: fixture.defaults, directory: fixture.directory, localBackup: sealedFile,
                appFolders: [documents, library], sealer: sealer, minInterval: 0,
            )
            return Setup(
                fixture: fixture, manager: manager, sealedFile: sealedFile,
                store: fixture.directory.storeURL(for: fixture.directory.owner), context: context,
                documents: documents, library: library,
            )
        }

        /// Files of the kinds Piru keeps beside its journals.
        private struct OwnFiles {
            let profiles: URL
            let groupPreferences: URL
            let appPreferences: URL
            let sourcePriority: URL
            let applicationSupport: URL
            /// A file whose owner keeps it out of device backups for good.
            let heldNotifications: URL
            let deviceOnly: URL
            /// Kept out by its owner under a name the sweep knows nothing of.
            let keptOut: URL

            var settings: [URL] {
                [groupPreferences, appPreferences, sourcePriority]
            }

            var others: [URL] {
                [profiles, applicationSupport]
            }
        }

        private static func makeOwnFiles(_ setup: Setup) throws -> OwnFiles {
            let container = setup.fixture.directory.containerURL
            let files = OwnFiles(
                profiles: container.appendingPathComponent("profiles.json"),
                groupPreferences: container.appendingPathComponent("Library/Preferences"),
                appPreferences: setup.library.appendingPathComponent("Preferences"),
                sourcePriority: setup.documents.appendingPathComponent("piru-user-prefs.sqlite"),
                applicationSupport: setup.library.appendingPathComponent("Application Support"),
                heldNotifications: container.appendingPathComponent("held-notifications.json"),
                deviceOnly: container.appendingPathComponent("ThisDeviceOnly"),
                keptOut: setup.documents.appendingPathComponent("owner-keeps-out.json"),
            )
            let fm = FileManager.default
            for folder in [files.groupPreferences, files.appPreferences, files.applicationSupport, files.deviceOnly] {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try fm.createDirectory(at: setup.documents, withIntermediateDirectories: true)
            for file in [files.profiles, files.sourcePriority, files.heldNotifications, files.keptOut] where !fm.fileExists(atPath: file.path) {
                try Data("{}".utf8).write(to: file)
            }
            DeviceBackupExclusion.setExcluded(true, on: files.heldNotifications)
            DeviceBackupExclusion.setExcluded(true, on: files.deviceOnly)
            DeviceBackupExclusion.setExcluded(true, on: files.keptOut)
            return files
        }

        @Test
        func `Device backups carry the journal until the user chooses otherwise`() throws {
            let setup = try Self.setUp()
            #expect(setup.manager.deviceBackups.choice == .journal)
            setup.manager.deviceBackups.refreshExclusion()
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `A fresh install starts with settings only, and an install with a choice keeps it`() async throws {
            let fresh = try Self.setUp()
            fresh.manager.deviceBackups.startFreshInstall()
            #expect(fresh.manager.deviceBackups.contents == .settingsOnly)
            await fresh.manager.deviceBackups.exclusionSettled()
            #expect(DeviceBackupExclusion.isExcluded(fresh.store))
            // A relaunch reads the same choice back.
            let relaunched = BackupManager(
                defaults: fresh.fixture.defaults, directory: fresh.fixture.directory, localBackup: fresh.sealedFile,
                appFolders: [fresh.documents, fresh.library], minInterval: 0,
            )
            #expect(relaunched.deviceBackups.contents == .settingsOnly)

            // The journal was put back by hand: the start of a fresh install leaves it.
            let chosen = try Self.setUp()
            await chosen.manager.setDeviceBackupContents(.nothing, context: chosen.context)
            await chosen.manager.setDeviceBackupContents(.journal, context: chosen.context)
            chosen.manager.deviceBackups.startFreshInstall()
            #expect(chosen.manager.deviceBackups.contents == .journal)
        }

        @Test
        func `The four contents map onto the choice and the settings flag`() async throws {
            let setup = try Self.setUp()
            #expect(setup.manager.deviceBackups.contents == .journal)

            await setup.manager.setDeviceBackupContents(.settingsOnly, context: setup.context)
            #expect(setup.manager.deviceBackups.choice == .nothing)
            #expect(setup.manager.deviceBackups.keepsSettings)
            #expect(setup.manager.deviceBackups.contents == .settingsOnly)

            await setup.manager.setDeviceBackupContents(.nothing, context: setup.context)
            #expect(setup.manager.deviceBackups.choice == .nothing)
            #expect(!setup.manager.deviceBackups.keepsSettings)
            #expect(setup.manager.deviceBackups.contents == .nothing)

            await setup.manager.setDeviceBackupContents(.encryptedJournal, context: setup.context)
            #expect(setup.manager.deviceBackups.choice == .encryptedBackup)
            #expect(setup.manager.deviceBackups.contents == .encryptedJournal)
            #expect(FileManager.default.fileExists(atPath: setup.sealedFile.path))

            await setup.manager.setDeviceBackupContents(.journal, context: setup.context)
            #expect(setup.manager.deviceBackups.contents == .journal)
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `Nothing takes the journal out at once and writes no copy`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)

            #expect(setup.manager.deviceBackups.choice == .nothing)
            #expect(setup.manager.deviceBackups.journalExcluded)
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
            #expect(!setup.manager.deviceBackups.journalExcluded)
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
        }

        @Test
        func `Nothing leaves every file of Piru's out of device backups, settings too`() async throws {
            let setup = try Self.setUp()
            let files = try Self.makeOwnFiles(setup)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)

            for url in files.settings + files.others {
                #expect(DeviceBackupExclusion.isExcluded(url), "\(url.lastPathComponent)")
            }
        }

        @Test
        func `Keep Settings leaves the settings in device backups and nothing else`() async throws {
            let setup = try Self.setUp()
            let files = try Self.makeOwnFiles(setup)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            setup.manager.deviceBackups.setKeepsSettings(true)
            await setup.manager.deviceBackups.exclusionSettled()

            for url in files.settings {
                #expect(!DeviceBackupExclusion.isExcluded(url), "\(url.lastPathComponent)")
            }
            for url in files.others {
                #expect(DeviceBackupExclusion.isExcluded(url), "\(url.lastPathComponent)")
            }
            #expect(DeviceBackupExclusion.isExcluded(setup.store))

            setup.manager.deviceBackups.setKeepsSettings(false)
            await setup.manager.deviceBackups.exclusionSettled()
            for url in files.settings {
                #expect(DeviceBackupExclusion.isExcluded(url), "\(url.lastPathComponent)")
            }
        }

        @Test
        func `Leaving nothing puts back what it took out, and only that`() async throws {
            let setup = try Self.setUp()
            let files = try Self.makeOwnFiles(setup)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            await setup.manager.setDeviceBackupChoice(.journal, context: setup.context)

            for url in files.settings + files.others {
                #expect(!DeviceBackupExclusion.isExcluded(url), "\(url.lastPathComponent)")
            }
            #expect(!DeviceBackupExclusion.isExcluded(setup.store))
            #expect(DeviceBackupExclusion.isExcluded(files.heldNotifications))
            #expect(DeviceBackupExclusion.isExcluded(files.deviceOnly))
            #expect(DeviceBackupExclusion.isExcluded(files.keptOut))
        }

        @Test
        func `The sweep passes over symbolic links`() async throws {
            let setup = try Self.setUp()
            _ = try Self.makeOwnFiles(setup)
            let target = setup.documents.deletingLastPathComponent().appendingPathComponent("UserFonts")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: setup.library.appendingPathComponent("Fonts"), withDestinationURL: target,
            )
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            #expect(!DeviceBackupExclusion.isExcluded(target))
        }

        @Test
        func `Under Nothing with Keep Settings, a run of its own accord never replaces the folder's copy with an empty journal`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            setup.manager.deviceBackups.setKeepsSettings(true)
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("restored-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await setup.manager.setBackupFolder(
                bookmark: FolderBackupCopy.bookmark(for: folder), name: "Nextcloud", context: setup.context,
            )
            let copy = folder.appendingPathComponent(BackupManager.backupFilename)
            let written = try Data(contentsOf: copy)

            // The journal a device restore leaves when it brought back only the settings.
            try setup.context.delete(model: DoseEntry.self)
            try setup.context.save()
            await setup.manager.runAutomaticBackup(context: setup.context)
            #expect(try Data(contentsOf: copy) == written)

            await setup.manager.backUpNow(context: setup.context)
            #expect(try Data(contentsOf: copy) != written)
        }

        @Test
        func `The choice survives a relaunch`() async throws {
            let setup = try Self.setUp()
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            let relaunch = BackupManager(
                defaults: setup.fixture.defaults, directory: setup.fixture.directory, localBackup: setup.sealedFile,
            )
            #expect(relaunch.deviceBackups.choice == .nothing)
        }

        @Test
        func `A backup folder in Piru's own Documents stays out of device backups with nothing chosen`() async throws {
            let setup = try Self.setUp()
            let folder = setup.sealedFile.deletingLastPathComponent()
            try await setup.manager.setBackupFolder(
                bookmark: FolderBackupCopy.bookmark(for: folder), name: "Piru", context: setup.context,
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
                bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: setup.context,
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
            let outside = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("keep-\(UUID().uuidString)")
            for folder in [inside, outside] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: inside) }

            try await setup.manager.setBackupFolder(
                bookmark: FolderBackupCopy.bookmark(for: outside), name: "Nextcloud", context: setup.context,
            )
            await setup.manager.disableAndRemoveBackup()
            #expect(FileManager.default.fileExists(atPath: outside.appendingPathComponent(BackupManager.backupFilename).path))

            try await setup.manager.setBackupFolder(
                bookmark: FolderBackupCopy.bookmark(for: inside), name: "Backups", context: setup.context,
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
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("off-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await setup.manager.setBackupFolder(
                bookmark: FolderBackupCopy.bookmark(for: folder), name: "Nextcloud", context: setup.context,
            )
            #expect(setup.manager.journalHasCopyOffDevice)
        }

        @Test
        func `The decoy journal cannot change what device backups carry`() async throws {
            let setup = try Self.setUp()
            _ = try setup.fixture.directory.addDecoyProfile()
            try setup.fixture.show(.decoy)
            await setup.manager.setDeviceBackupChoice(.nothing, context: setup.context)
            #expect(setup.manager.deviceBackups.choice == .journal)
        }
    }
}
