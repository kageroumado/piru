import CryptoKit
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Piru

// Serialized: every export writes the same fixed temp filename
// (DataExportImport.exportFilename) through the shared BackupManager, so
// concurrent tests clobber each other's file between export and restore —
// which surfaces as a spurious `.decryptionFailed` (different salt/key).
///
/// Integration tests for the encrypted-backup round-trip: export → encrypt →
/// restore → verify. The passphrase path needs no iCloud or Keychain, so it
/// runs cleanly in the test environment. This also proves backups carry the
/// full Piru-native fidelity (sessions, per-dose location, background flag,
/// tags, favourites) and that a wrong passphrase never destroys data.
@Suite("BackupManager — round-trip", .serialized)
@MainActor
struct BackupManagerRoundTripTests {
    /// Full canonical schema (`PiruSchema.models`) — the backup round-trip
    /// fetches entities like `InventoryItem` that a subset schema omits, and a
    /// distinct schema pollutes CoreData's process-global model registry, which
    /// crashes unrelated fetches under the parallel runner. Match the one schema
    /// every other SwiftData suite uses.
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    @Test
    func `Encrypted passphrase backup round-trips losslessly`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000), title: "Trip", note: "the notes")
        context.insert(session)
        let dose = DoseEntry(
            substance: "MDMA", amount: 100, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            tags: ["party"], isBackgroundMed: false,
            locationName: "Park", latitude: 51.5, longitude: -0.12,
        )
        context.insert(dose)
        dose.session = session
        context.insert(FavoriteSubstance(substance: "MDMA"))
        try context.save()

        let passphrase = "correct horse battery staple"
        let url = try await BackupManager.shared.exportEncrypted(context: context, passphrase: passphrase)
        defer { try? FileManager.default.removeItem(at: url) }

        // The encrypted file must not contain readable plaintext.
        let raw = try Data(contentsOf: url)
        #expect(String(bytes: raw, encoding: .utf8)?.contains("MDMA") != true)

        try DataExportImport.deleteAll(context: context)
        try context.save()
        try await BackupManager.shared.restore(fromFileAt: url, passphrase: passphrase, strategy: .merge, context: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        let restored = try #require(sessions.first { $0.title == "Trip" })
        #expect(restored.note == "the notes")
        let mdma = try #require(restored.orderedDoses.first)
        #expect(mdma.substance == "MDMA")
        #expect(mdma.locationName == "Park")
        #expect(mdma.latitude == 51.5)
        #expect(mdma.tags == ["party"])
        #expect(try context.fetch(FetchDescriptor<FavoriteSubstance>()).contains { $0.substance == "MDMA" })
    }

    @Test
    func `Wrong passphrase fails and never wipes data on replace`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        try context.save()

        let url = try await BackupManager.shared.exportEncrypted(context: context, passphrase: "the right passphrase")
        defer { try? FileManager.default.removeItem(at: url) }

        // Decryption fails *before* any destructive store mutation, so even a
        // `.replace` restore with the wrong passphrase leaves data intact.
        await #expect(throws: (any Error).self) {
            try await BackupManager.shared.restore(
                fromFileAt: url, passphrase: "the WRONG passphrase", strategy: .replace, context: context,
            )
        }
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).count == 1)
    }

    @Test
    func `A decryptable backup that cannot import never wipes data on replace`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        try context.save()

        // A native header the classifier accepts, with a body the decoder rejects.
        let plaintext = Data(#"{"piruExportVersion": 1, "sessions": "not an array"}"#.utf8)
        let envelope = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: "passphrase", rounds: 100_000)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("malformed-\(UUID().uuidString).piruenc")
        try envelope.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: (any Error).self) {
            try await BackupManager.shared.restore(
                fromFileAt: url, passphrase: "passphrase", strategy: .replace, context: context,
            )
        }
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).count == 1)
    }

    @Test
    func `A file that cannot import leaves sync and the journal alone on Turn Off Sync & Replace`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral))
        try context.save()
        // This test's own switch: the standard defaults are every suite's in the process.
        let syncSwitch = try #require(UserDefaults(suiteName: "piru.tests.backup-sync-switch.\(UUID().uuidString)"))
        syncSwitch.set(true, forKey: SyncCoordinator.enabledKey)
        // The replace is one that turns sync off, or the check below proves nothing.
        try #require(BackupManager.replaceReachesOtherDevices(syncSwitch: syncSwitch))

        let plaintext = Data(#"{"piruExportVersion": 1, "sessions": "not an array"}"#.utf8)
        await #expect(throws: (any Error).self) {
            try await BackupManager.shared.restore(
                plaintext: plaintext, strategy: .replace, context: context, turningSyncOff: true, syncSwitch: syncSwitch,
            )
        }
        #expect(SyncCoordinator.isEnabled(in: syncSwitch))
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).count == 1)
    }
}

/// The sealed automatic backup against the journal it copies: a device
/// restore waiting for its key, a journal changed after its copy, and a
/// change saved while the copy was being sealed.
@Suite("BackupManager — the sealed copy", .serialized)
@MainActor
struct BackupManagerSealedCopyTests {
    /// Every plaintext sealed, and a hook that runs inside the first seal.
    final class SealLog: Sendable {
        let sealed = Mutex<[Data]>([])
        let duringFirstSeal = Mutex<(@Sendable () -> Void)?>(nil)
    }

    typealias Seal = @Sendable (Data) throws -> Data

    /// Seals with a key no Keychain holds.
    static let unknownKey: Seal = { try BackupCrypto.encrypt($0, deviceKey: SymmetricKey(size: .bits256)) }

    /// A key outside the Keychain, of the passphrase kind, so the journal may
    /// leave device backups without an Apple Account on the simulator.
    private static func manager(
        defaults: UserDefaults, directory: ProfileDirectory, sealedFile: URL, log: SealLog = SealLog(), seal: @escaping Seal = unknownKey,
    ) -> BackupManager {
        let sealer = BackupManager.AutomaticSealer(
            seal: { plaintext in
                let isFirst = log.sealed.withLock { sealed in
                    sealed.append(plaintext)
                    return sealed.count == 1
                }
                if isFirst, let hook = log.duringFirstSeal.withLock({ $0 }) { hook() }
                return try seal(plaintext)
            },
            identity: { "test-key" },
            kind: { .passphrase },
        )
        return BackupManager(defaults: defaults, directory: directory, localBackup: sealedFile, sealer: sealer, minInterval: 0)
    }

    private static func manager(
        _ fixture: LensFixture, sealedFile: URL, log: SealLog = SealLog(), seal: @escaping Seal = unknownKey,
    ) -> BackupManager {
        manager(defaults: fixture.defaults, directory: fixture.directory, sealedFile: sealedFile, log: log, seal: seal)
    }

    private static func sealedFileURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sealed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(BackupManager.backupFilename)
    }

    /// The device a device restore lands on: the preferences, the profile list
    /// and the sealed file came back, and the journal stayed out.
    private static func restoredDevice(from fixture: LensFixture) throws -> ProfileDirectory {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("restored-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let registry = fixture.folder.appendingPathComponent("profiles.json")
        if fm.fileExists(atPath: registry.path) {
            try fm.copyItem(at: registry, to: folder.appendingPathComponent("profiles.json"))
        }
        let directory = ProfileDirectory(
            directory: folder, defaults: fixture.defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        directory.openActiveStore()
        return directory
    }

    private static func context(_ directory: ProfileDirectory) throws -> ModelContext {
        try #require(directory.openedActiveContainer).mainContext
    }

    private static func doses(in directory: ProfileDirectory) throws -> [String] {
        try context(directory).fetch(FetchDescriptor<DoseEntry>()).map(\.substance).sorted()
    }

    private static func log(_ substance: String, in directory: ProfileDirectory) throws {
        let context = try context(directory)
        context.insert(DoseEntry(substance: substance, amount: 10))
        try context.save()
    }

    @Test
    func `A journal waiting for its key keeps waiting while new doses are logged`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let sealedFile = try Self.sealedFileURL()
        let device = Self.manager(fixture, sealedFile: sealedFile)
        try await device.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))
        let sealed = try Data(contentsOf: sealedFile)

        // The restored device lacks the key that sealed the file.
        let restored = try Self.restoredDevice(from: fixture)
        let container = try #require(restored.openedActiveContainer)
        let launch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        await launch.restoreAfterDeviceRestoreIfNeeded(container: container)
        #expect(launch.pendingRestore == .waitingForKey)

        // One dose logged, then Piru comes back to the foreground.
        try Self.log("Caffeine", in: restored)
        await launch.restoreAfterDeviceRestoreIfNeeded(container: container)
        #expect(launch.pendingRestore == .waitingForKey)

        // And after a relaunch.
        let relaunch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        #expect(relaunch.pendingRestore == .waitingForKey)
        await relaunch.restoreAfterDeviceRestoreIfNeeded(container: container)
        #expect(relaunch.pendingRestore == .waitingForKey)

        // The decoy journal neither sees the waiting journal nor changes it.
        _ = try restored.addDecoyProfile()
        restored.setLens(.decoy)
        let decoy = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        #expect(decoy.pendingRestore == nil)
        await decoy.restoreAfterDeviceRestoreIfNeeded(container: container)
        await decoy.disableAndRemoveBackup()
        restored.setLens(.real)
        #expect(decoy.pendingRestore == .waitingForKey)

        // No automatic backup replaces the only copy of the old journal.
        await relaunch.runAutomaticBackup(context: container.mainContext)
        #expect(try Data(contentsOf: sealedFile) == sealed)
    }

    @Test
    func `A waiting journal opens into the doses logged meanwhile`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let sealedFile = try Self.sealedFileURL()
        let stored = try BackupCrypto.makePassphraseKey("correct horse battery staple", rounds: 100_000)
        let device = Self.manager(fixture, sealedFile: sealedFile) { try BackupCrypto.encrypt($0, with: stored) }
        try await device.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))

        let restored = try Self.restoredDevice(from: fixture)
        let container = try #require(restored.openedActiveContainer)
        let launch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        await launch.restoreAfterDeviceRestoreIfNeeded(container: container)
        #expect(launch.pendingRestore == .needsPassphrase)

        try Self.log("Caffeine", in: restored)
        await launch.restoreAfterDeviceRestoreIfNeeded(container: container)
        #expect(launch.pendingRestore == .needsPassphrase)

        await launch.restoreAfterDeviceRestoreIfNeeded(container: container, passphrase: "correct horse battery staple")
        #expect(launch.pendingRestore == nil)
        #expect(try Self.doses(in: restored) == ["Caffeine", "Ketamine"])
        let relaunch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        #expect(relaunch.pendingRestore == nil)
    }

    @Test
    func `Real doses logged before the decoy shows put the journal back into device backups`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let store = fixture.directory.storeURL(for: fixture.directory.owner)
        let log = SealLog()
        let manager = try Self.manager(fixture, sealedFile: Self.sealedFileURL(), log: log)
        try await manager.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))
        #expect(manager.journalExcludedFromDeviceBackups)
        #expect(DeviceBackupExclusion.isExcluded(store))

        try Self.log("MDMA", in: fixture.directory)
        _ = try fixture.directory.addDecoyProfile()
        try fixture.show(.decoy)
        try await manager.runAutomaticBackup(context: Self.context(fixture.directory))

        // The sealed copy predates the MDMA dose, so the journal stays in.
        #expect(!manager.journalExcludedFromDeviceBackups)
        #expect(!DeviceBackupExclusion.isExcluded(store))

        // Back in the real journal, the next backup takes the dose.
        try fixture.show(.real)
        try await manager.runAutomaticBackup(context: Self.context(fixture.directory))
        #expect(DeviceBackupExclusion.isExcluded(store))
        #expect(log.sealed.withLock { $0.count } == 2)
    }

    @Test
    func `A journal file written without a change leaves device backups again after the next run`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let store = fixture.directory.storeURL(for: fixture.directory.owner)
        let manager = try Self.manager(fixture, sealedFile: Self.sealedFileURL())
        try await manager.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))
        #expect(DeviceBackupExclusion.isExcluded(store))

        // A checkpoint writes the store with the rows it already held.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: store.path)
        manager.refreshDeviceBackupExclusion()
        await manager.deviceBackupExclusionSettled()
        #expect(!DeviceBackupExclusion.isExcluded(store))

        // The next run's copy holds the journal as it is.
        try await Task.sleep(for: .seconds(1.1))
        try await manager.runAutomaticBackup(context: Self.context(fixture.directory))
        #expect(DeviceBackupExclusion.isExcluded(store))
    }

    @Test
    func `A change saved while the copy is sealed is in the next backup`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let log = SealLog()
        let sealing = AsyncStream.makeStream(of: Void.self)
        let release = DispatchSemaphore(value: 0)
        log.duringFirstSeal.withLock { hook in
            hook = {
                sealing.continuation.yield()
                release.wait()
            }
        }
        let store = fixture.directory.storeURL(for: fixture.directory.owner)
        let manager = try Self.manager(fixture, sealedFile: Self.sealedFileURL(), log: log)
        let context = try Self.context(fixture.directory)

        let first = Task { await manager.setDeviceBackupChoice(.encryptedBackup, context: context) }
        for await _ in sealing.stream {
            break
        }
        try Self.log("Late note", in: fixture.directory)
        release.signal()
        await first.value
        let firstSeal = log.sealed.withLock { $0.first }
        let firstSealed = try #require(firstSeal)
        #expect(String(bytes: firstSealed, encoding: .utf8)?.contains("Late note") == false)
        // The copy lacks the change, so the journal stays in device backups.
        #expect(!DeviceBackupExclusion.isExcluded(store))

        await manager.runAutomaticBackup(context: context)
        let lastSeal = log.sealed.withLock { $0.last }
        let lastSealed = try #require(lastSeal)
        #expect(String(bytes: lastSealed, encoding: .utf8)?.contains("Late note") == true)
        #expect(DeviceBackupExclusion.isExcluded(store))
    }

    @Test(arguments: [false, true])
    func `A journal that has not changed is not sealed again`(withSecondProfile: Bool) async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        if withSecondProfile {
            let alice = try fixture.directory.addProfile(name: "Alice")
            let container = try #require(fixture.directory.container(for: alice.id, writable: true))
            container.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 95))
            try container.mainContext.save()
        }
        let store = fixture.directory.storeURL(for: fixture.directory.owner)
        let log = SealLog()
        let manager = try Self.manager(fixture, sealedFile: Self.sealedFileURL(), log: log)
        try await manager.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))

        // A checkpoint writes the store with the rows it already held, so
        // the journal is read again and found as the copy holds it.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: store.path)
        try await Task.sleep(for: .seconds(1.1))
        try await manager.runAutomaticBackup(context: Self.context(fixture.directory))
        #expect(log.sealed.withLock { $0.count } == 1)
        #expect(DeviceBackupExclusion.isExcluded(store))
    }

    @Test
    func `A backup that opens but cannot import is never replaced`() async throws {
        let fixture = try LensFixture()
        try Self.log("Ketamine", in: fixture.directory)
        let sealedFile = try Self.sealedFileURL()
        // A native header the importer accepts, with a body it rejects.
        let unreadable = try BackupCrypto.encryptWithPassphrase(
            Data(#"{"piruExportVersion": 1, "sessions": "not an array"}"#.utf8),
            passphrase: "correct horse battery staple",
            rounds: 100_000,
        )
        let device = Self.manager(fixture, sealedFile: sealedFile) { _ in unreadable }
        try await device.setDeviceBackupChoice(.encryptedBackup, context: Self.context(fixture.directory))
        let sealed = try Data(contentsOf: sealedFile)

        let restored = try Self.restoredDevice(from: fixture)
        let container = try #require(restored.openedActiveContainer)
        let launch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        await launch.restoreAfterDeviceRestoreIfNeeded(container: container, passphrase: "correct horse battery staple")
        #expect(launch.pendingRestore == .importFailed)

        try Self.log("Caffeine", in: restored)
        await launch.runAutomaticBackup(context: container.mainContext)
        #expect(try Data(contentsOf: sealedFile) == sealed)

        let relaunch = Self.manager(defaults: fixture.defaults, directory: restored, sealedFile: sealedFile)
        #expect(relaunch.pendingRestore == .importFailed)
        await relaunch.runAutomaticBackup(context: container.mainContext)
        #expect(relaunch.pendingRestore != nil)
        #expect(try Data(contentsOf: sealedFile) == sealed)
    }
}
