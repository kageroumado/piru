import Foundation
import SwiftData
import Testing
@testable import Piru

/// The automatic backup's copy in a folder the user picked: written there with
/// the other copies, failing alone when the folder is gone, left in place when
/// turned off, and never written from the decoy journal.
@Suite("BackupManager — the backup folder", .serialized)
@MainActor
struct BackupFolderTests {
    /// Seals nothing, so a test reads the journal straight out of the file.
    private static func manager(_ fixture: LensFixture, sealedFile: URL? = nil) throws -> BackupManager {
        let sealer = BackupManager.AutomaticSealer(seal: { $0 }, identity: { "test-key" }, kind: { .passphrase })
        return try BackupManager(
            defaults: fixture.defaults, directory: fixture.directory, localBackup: sealedFile ?? Self.temporaryFolder(),
            sealer: sealer, minInterval: 0,
        )
    }

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func context(_ fixture: LensFixture) throws -> ModelContext {
        try #require(fixture.directory.openedActiveContainer).mainContext
    }

    private static func log(_ substance: String, in fixture: LensFixture) throws {
        let context = try context(fixture)
        context.insert(DoseEntry(substance: substance, amount: 10))
        try context.save()
    }

    private static func backup(in folder: URL) -> String? {
        let data = try? Data(contentsOf: folder.appendingPathComponent(BackupManager.backupFilename))
        return data.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    @Test
    func `A picked folder holds the journal at once, and each change after`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let manager = try Self.manager(fixture)
        let folder = try Self.temporaryFolder()

        try await manager.setBackupFolder(
            bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: Self.context(fixture),
        )
        #expect(manager.folder.name == "Backups")
        #expect(manager.folder.lastBackupDate != nil)
        #expect(Self.backup(in: folder)?.contains("Ketamine") == true)

        try Self.log("Caffeine", in: fixture)
        try await manager.runAutomaticBackup(context: Self.context(fixture))
        #expect(Self.backup(in: folder)?.contains("Caffeine") == true)
    }

    @Test
    func `A folder that is gone fails its own copy and no other`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let sealedFile = try Self.temporaryFolder().appendingPathComponent(BackupManager.backupFilename)
        let manager = try Self.manager(fixture, sealedFile: sealedFile)
        let folder = try Self.temporaryFolder()
        let context = try Self.context(fixture)
        try await manager.setBackupFolder(bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: context)
        await manager.setDeviceBackupChoice(.encryptedBackup, context: context)
        try FileManager.default.removeItem(at: folder)

        try Self.log("Caffeine", in: fixture)
        await manager.backUpNow(context: context)
        #expect(manager.folder.failure != nil)
        #expect(manager.status != .running)
        if case .failed = manager.status { Issue.record("The folder's failure failed the other copies") }
        let local = try String(bytes: Data(contentsOf: sealedFile), encoding: .utf8)
        #expect(local?.contains("Caffeine") == true)
    }

    @Test
    func `A file taken out of the folder comes back on Back Up Now`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let manager = try Self.manager(fixture)
        let folder = try Self.temporaryFolder()
        let context = try Self.context(fixture)
        try await manager.setBackupFolder(bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: context)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(BackupManager.backupFilename))

        await manager.runAutomaticBackup(context: context)
        #expect(Self.backup(in: folder) == nil)
        await manager.backUpNow(context: context)
        #expect(Self.backup(in: folder)?.contains("Ketamine") == true)
    }

    @Test
    func `Turning folder backup off leaves the last backup in the folder`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let manager = try Self.manager(fixture)
        let folder = try Self.temporaryFolder()
        try await manager.setBackupFolder(
            bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: Self.context(fixture),
        )

        manager.folder.forget()
        #expect(manager.folder.name == nil)
        #expect(Self.backup(in: folder)?.contains("Ketamine") == true)

        try Self.log("Caffeine", in: fixture)
        try await manager.backUpNow(context: Self.context(fixture))
        #expect(Self.backup(in: folder)?.contains("Caffeine") == false)
    }

    @Test
    func `The decoy journal never reaches the folder or a shortcut`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let manager = try Self.manager(fixture)
        let folder = try Self.temporaryFolder()
        try await manager.setBackupFolder(
            bookmark: FolderBackupCopy.bookmark(for: folder), name: "Backups", context: Self.context(fixture),
        )

        try fixture.show(.decoy)
        try Self.log("Decoy tea", in: fixture)
        try await manager.backUpNow(context: Self.context(fixture))
        #expect(Self.backup(in: folder)?.contains("Decoy tea") == false)
        await #expect(throws: BackupManager.ManagerError.self) {
            try await manager.sealedBackup(context: Self.context(fixture))
        }
    }

    @Test
    func `A shortcut gets the journal sealed as the automatic backups are`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture)
        let manager = try Self.manager(fixture)
        let sealed = try await manager.sealedBackup(context: Self.context(fixture))
        #expect(String(bytes: sealed, encoding: .utf8)?.contains("Ketamine") == true)
    }

    @Test
    func `What a picked folder already holds`() async throws {
        let folder = try Self.temporaryFolder()
        #expect(await FolderBackupCopy.contents(of: folder) == .empty)
        let foreign = try BackupCrypto.encryptWithPassphrase(
            Data("{}".utf8),
            passphrase: "another passphrase",
            rounds: 100_000,
        )
        try foreign.write(to: folder.appendingPathComponent(BackupManager.backupFilename))
        #expect(await FolderBackupCopy.contents(of: folder) == .otherBackup)
    }

    @Test
    func `Piru's own Documents and the device's storage carry the names Files gives them`() throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        #expect(FolderBackupCopy.folderName(of: documents) == "Piru")
        #expect(FolderBackupCopy.folderName(of: URL(filePath: "/tmp/Nextcloud/Backups")) == "Backups")
        #if os(iOS)
            #expect(FolderBackupCopy.folderName(of: URL(filePath: "/tmp/AppGroup/File Provider Storage")) == "On My iPhone")
        #endif
    }
}
