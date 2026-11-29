import Foundation
import os
import SwiftData
import Synchronization

/// Orchestrates Piru's backup paths on top of ``BackupCrypto`` and the
/// existing ``DataExportImport`` (PsyLog JSON) and ``StoreRecovery`` machinery:
///
/// - **Automatic backup**: on each backgrounding every profile's journal is
///   exported and sealed with the automatic key (the device's iCloud-Keychain
///   key, or a passphrase-derived one). Both places it goes are opt-in:
///   - **Keep Journal Out of Device Backups** writes it into the app's own
///     Documents, where any device backup carries it, and takes the journal
///     itself out of those backups (``DeviceBackupExclusion``).
///   - **iCloud Backup** writes it to the app's iCloud Drive container.
/// - **Manual encrypted export**: the user picks a passphrase; the export is
///   sealed with a passphrase-derived key and handed to the share sheet.
///
/// Restores accept either a merge (add to existing data) or a replace (snapshot
/// the current store via ``StoreRecovery`` first, then delete-all + import) —
/// so a restore can never silently destroy data without a recoverable copy.
@Observable
@MainActor
final class BackupManager {
    static let shared = BackupManager()

    nonisolated static let backupFilename = "Piru-Backup.piruenc"
    /// File extension for manual exports; also the iCloud backup's suffix.
    nonisolated static let fileExtension = "piruenc"

    enum RestoreStrategy {
        /// Add the backup's entries to the current data (de-duped by the import layer).
        case merge
        /// Snapshot + wipe the current data, then import only the backup's entries.
        case replace
    }

    enum Status: Equatable {
        case idle
        case running
        case success(Date)
        case failed(String)
    }

    enum ManagerError: Error, LocalizedError {
        case iCloudUnavailable
        case noBackupFound
        case fileTooLarge
        case notABackupKey
        case keyDoesNotOpenBackup

        var errorDescription: String? {
            switch self {
            case .iCloudUnavailable:
                String(localized: "iCloud Drive isn't available. Check that you're signed in to iCloud and that iCloud Drive is on.")
            case .noBackupFound:
                String(localized: "No iCloud backup was found for this account yet.")
            case .fileTooLarge:
                String(localized: "This file is too large to be a Piru backup.")
            case .notABackupKey:
                String(localized: "That isn't a Piru backup key. A key is 64 characters: digits and the letters A to F.")
            case .keyDoesNotOpenBackup:
                String(localized: "That key doesn't open the backup on this device.")
            }
        }
    }

    /// What seals an automatic backup, what names its key, and which kind of
    /// key it is. Tests pass one that keeps the Keychain out.
    nonisolated struct AutomaticSealer: Sendable {
        var seal: @Sendable (Data) throws -> Data
        var identity: @Sendable () -> String?
        var kind: @Sendable () -> BackupCrypto.AutomaticKey

        static let keychain = AutomaticSealer(
            seal: { try BackupCrypto.encryptAutomatic($0) },
            identity: { BackupCrypto.automaticKeyIdentity() },
            kind: { BackupCrypto.automaticKey },
        )
    }

    private nonisolated static let writeEpoch = Mutex(0)

    private let defaults: UserDefaults
    private let directoryOverride: ProfileDirectory?
    /// Where the sealed automatic backup is written (``localBackupURL``).
    private let localURL: URL?
    private let sealer: AutomaticSealer
    /// Coalesce rapid foreground/background transitions.
    private let minInterval: TimeInterval
    private static let autoEnabledKey = "backup.autoICloudEnabled"
    private static let lastDateKey = "backup.lastSuccessDate"
    private static let lastHashKey = "backup.lastPlaintextHash"
    private static let localDateKey = "backup.local.lastSuccessDate"
    private static let localHashKey = "backup.local.lastPlaintextHash"
    private static let localSucceededKey = "backup.local.lastRunSucceeded"
    private static let localKeyIdentityKey = "backup.local.keyIdentity"
    private static let keepsJournalOutKey = "backup.keepsJournalOutOfDeviceBackups"
    private static let pendingRestoreKey = "backup.local.pendingRestore"

    private(set) var status: Status = .idle
    /// The user asked for the journal to stay out of device backups. Off by
    /// default: a device backup then carries the journal as it is.
    private(set) var keepsJournalOutOfDeviceBackups: Bool
    /// The journal is out of device backups, restorable from Piru's own
    /// sealed backup. `false` means device backups carry it.
    private(set) var journalExcludedFromDeviceBackups = false
    /// The key automatic backups are sealed with.
    private(set) var automaticKey: BackupCrypto.AutomaticKey = .deviceKey
    /// A device restore brought back the sealed backup and no journal, and
    /// the backup could not be opened yet. It stays set, across launches and
    /// whatever is logged meanwhile, until the backup opens: until then the
    /// sealed file is the only copy of the journal it holds.
    ///
    /// `nil` while the decoy journal shows, which neither sees nor changes
    /// the real journal's restore.
    private(set) var pendingRestore: PendingRestore? {
        get { reachesSealedBackups ? waitingRestore : nil }
        set {
            guard reachesSealedBackups else { return }
            waitingRestore = newValue
            defaults.set(newValue?.rawValue, forKey: Self.pendingRestoreKey)
        }
    }

    /// ``pendingRestore`` as stored, whatever journal shows.
    private var waitingRestore: PendingRestore?

    enum PendingRestore: String, Equatable {
        /// iCloud Keychain has not delivered the key to this device yet.
        case waitingForKey
        case needsPassphrase
        /// The file could not be read or imported, a damaged file or one from
        /// a newer Piru, say. Each launch tries it again.
        case importFailed
    }

    /// Whether this launch has looked for a journal waiting in the sealed
    /// backup (``restoreAfterDeviceRestoreIfNeeded(container:passphrase:)``).
    @ObservationIgnored private var lookedForWaitingJournal = false

    /// Tests pass defaults, a directory, a sealed-file location and a sealer
    /// of their own.
    init(
        defaults: UserDefaults = UserDefaults(suiteName: AppIdentity.appGroup) ?? .standard,
        directory: ProfileDirectory? = nil,
        localBackup: URL? = BackupManager.localBackupURL,
        sealer: AutomaticSealer = .keychain,
        minInterval: TimeInterval = 30,
    ) {
        self.defaults = defaults
        directoryOverride = directory
        localURL = localBackup
        self.sealer = sealer
        self.minInterval = minInterval
        keepsJournalOutOfDeviceBackups = defaults.bool(forKey: Self.keepsJournalOutKey)
        waitingRestore = Self.pendingRestore(in: defaults)
    }

    private static func pendingRestore(in defaults: UserDefaults) -> PendingRestore? {
        defaults.string(forKey: pendingRestoreKey).flatMap(PendingRestore.init(rawValue:))
    }

    private var directory: ProfileDirectory {
        directoryOverride ?? .shared
    }

    /// Read the opt-in and a waiting journal again: what ``init`` read came
    /// from files that could not be read yet
    /// (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reloadAfterLockedLaunch() {
        keepsJournalOutOfDeviceBackups = defaults.bool(forKey: Self.keepsJournalOutKey)
        waitingRestore = Self.pendingRestore(in: defaults)
    }

    // MARK: - State

    // The sealed backups hold the user's own journals. While the decoy
    // journal shows, the backup page there reads and writes choices of its
    // own (``PrivacySettings/journalChoices(defaults:)``) and no file: nothing done
    // from the decoy can restore, replace, re-key or delete the real backup.

    /// The user's own journal is showing, so the sealed backups are in reach.
    private var reachesSealedBackups: Bool {
        PrivacySettings.lens(defaults: defaults) == .real
    }

    /// Whether automatic iCloud backups are enabled. Off by default.
    var autoICloudEnabled: Bool {
        get { PrivacySettings.journalChoices(defaults: defaults).bool(forKey: Self.autoEnabledKey) }
        set { PrivacySettings.journalChoices(defaults: defaults).set(newValue, forKey: Self.autoEnabledKey) }
    }

    /// When the journal the iCloud Drive copy holds was read (`nil` if
    /// never): it holds every change saved before then.
    var lastBackupDate: Date? {
        get {
            let t = PrivacySettings.journalChoices(defaults: defaults).double(forKey: Self.lastDateKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            PrivacySettings.journalChoices(defaults: defaults)
                .set(newValue?.timeIntervalSince1970 ?? 0, forKey: Self.lastDateKey)
        }
    }

    /// Whether the user has an iCloud account available (does not guarantee the
    /// Drive container is provisioned — that's surfaced when a backup runs).
    var iCloudAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    private var lastBackupHash: String? {
        get { defaults.string(forKey: Self.lastHashKey) }
        set { defaults.set(newValue, forKey: Self.lastHashKey) }
    }

    /// When the journal the sealed file in Documents holds was read (`nil`
    /// if never): it holds every change saved before then, and a journal
    /// file written after it is a change it may lack.
    private(set) var lastLocalBackupDate: Date? {
        get {
            let t = defaults.double(forKey: Self.localDateKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Self.localDateKey) }
    }

    private var lastLocalHash: String? {
        get { defaults.string(forKey: Self.localHashKey) }
        set { defaults.set(newValue, forKey: Self.localHashKey) }
    }

    /// Whether the last automatic run wrote, or found current, the sealed file.
    private var lastLocalRunSucceeded: Bool {
        get { defaults.bool(forKey: Self.localSucceededKey) }
        set { defaults.set(newValue, forKey: Self.localSucceededKey) }
    }

    /// Names the key that sealed the file in Documents
    /// (``BackupCrypto/automaticKeyIdentity()``).
    private var lastLocalKeyIdentity: String? {
        get { defaults.string(forKey: Self.localKeyIdentityKey) }
        set { defaults.set(newValue, forKey: Self.localKeyIdentityKey) }
    }

    /// The sealed automatic backup in the app's own Documents, which every
    /// device backup carries.
    nonisolated static var localBackupURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(backupFilename)
    }

    // MARK: - Automatic backup

    /// Export every profile → seal with the automatic key → write into
    /// Documents when the journal is kept out of device backups, and into
    /// iCloud Drive when iCloud Backup is on. Skips a write whose copy is
    /// current, and a call within ``minInterval`` of the last. Ends by
    /// bringing the device-backup exclusion in line with the outcome.
    func runAutomaticBackup(context: ModelContext) async {
        await writeAutomaticBackup(context: context, resealing: false)
    }

    /// ``runAutomaticBackup(context:)``. `resealing` writes every copy again
    /// whatever its state: the key just changed.
    ///
    /// Every run, a skipped one too, ends with the exclusion pass, and waits
    /// for it: a journal changed since its sealed copy goes back into device
    /// backups before the app can be suspended.
    private func writeAutomaticBackup(context: ModelContext, resealing: Bool) async {
        await writeCopies(context: context, resealing: resealing)
        refreshDeviceBackupExclusion()
        await deviceBackupExclusionSettled()
    }

    private func writeCopies(context: ModelContext, resealing: Bool) async {
        // The sealed file from before the decoy journal showed stays as it
        // is: writing one now would replace it with the decoy. And a backup
        // of the launch's temporary store would replace the last backup of
        // the real journal with an empty one.
        guard reachesSealedBackups, !context.container.isLaunchFallback else { return }
        let wantsLocal = keepsJournalOutOfDeviceBackups
        let wantsICloud = autoICloudEnabled && iCloudAvailable
        guard wantsLocal || wantsICloud else { return }
        // Never write over a journal that waits in the sealed backup: after
        // a device restore the file is the only copy until its key arrives,
        // and the journal here is empty.
        if !lookedForWaitingJournal {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        }
        guard pendingRestore == nil else { return }
        if case .running = status { return }
        guard let local = localURL else { return }
        if !resealing {
            let lastWrite = wantsLocal ? (lastLocalRunSucceeded ? lastLocalBackupDate : nil) : lastBackupDate
            if let lastWrite, Date().timeIntervalSince(lastWrite) < minInterval { return }
        }
        try? context.save()
        // The copies hold every change saved before this moment. One saved
        // while they are sealed is newer than they are, so the next run takes
        // it, and device backups keep the journal until then.
        let read = Date()
        if !resealing, copiesAreCurrent(local: wantsLocal ? local : nil, iCloud: wantsICloud) { return }

        status = .running
        do {
            // The revision leaves out the export's own time, so a journal
            // that has not changed matches the copy and is not sealed again.
            let snapshot = try BackupSnapshot(file: DataExportImport.makeBackupFile(context: context, directory: directory))
            let plaintext = try snapshot.plaintext()
            let hash = snapshot.revision
            let localCurrent = !wantsLocal || (hash == lastLocalHash && FileManager.default.fileExists(atPath: local.path))
            let cloudCurrent = !wantsICloud || (hash == lastBackupHash && lastBackupDate != nil)
            if localCurrent, cloudCurrent {
                // Nothing changed, nothing to write: the copies hold the
                // journal as it was read, though its files were written to.
                if wantsLocal {
                    lastLocalRunSucceeded = true
                    lastLocalBackupDate = read
                }
                if wantsICloud { lastBackupDate = read }
                status = .idle
                return
            }
            // Keychain IO, sealing and the writes all run off the main actor.
            let epoch = Self.writeEpoch.withLock { $0 }
            // Seal When iPhone Locks covers this file too: its key can be
            // read on a locked phone, so the file itself must not be.
            var localOptions: Data.WritingOptions = [.atomic]
            #if os(iOS)
                if PrivacySettings.sealsWhenLocked() { localOptions.insert(.completeFileProtection) }
            #endif
            let sealer = sealer
            let (byteCount, keyIdentity) = try await Task.detached {
                // A device that holds no key yet never replaces a backup
                // already in iCloud Drive: the key that opens that one may
                // still be on its way, and sealing now would make another.
                if !cloudCurrent, sealer.identity() == nil, await Self.iCloudBackupExists() {
                    throw BackupCrypto.BackupError.deviceKeyUnavailable
                }
                let envelope = try sealer.seal(plaintext)
                let keyIdentity = sealer.identity()
                try Self.writeEpoch.withLock { current in
                    guard current == epoch else { throw CancellationError() }
                    if !localCurrent { try envelope.write(to: local, options: localOptions) }
                    if !cloudCurrent { try Self.writeICloud(envelope) }
                }
                return (envelope.count, keyIdentity)
            }.value
            guard Self.writeEpoch.withLock({ $0 }) == epoch else { return }
            if wantsLocal {
                lastLocalHash = hash
                lastLocalBackupDate = read
                lastLocalKeyIdentity = keyIdentity
                lastLocalRunSucceeded = true
            }
            if wantsICloud {
                lastBackupHash = hash
                lastBackupDate = read
            }
            status = .success(Date())
            Logger.backupManager.notice("Automatic backup written (\(byteCount, privacy: .public) bytes).")
        } catch {
            if wantsLocal { lastLocalRunSucceeded = false }
            Logger.backupManager.error("Automatic backup failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    /// Whether every copy this run would write (`local`, and the one in
    /// iCloud Drive when `iCloud`) holds the journal as read after the last
    /// change to any journal file, so the export can be skipped altogether: gathering a
    /// long journal costs far more than these few `stat` calls.
    private func copiesAreCurrent(local: URL?, iCloud: Bool) -> Bool {
        var written = Date.distantFuture
        if let local {
            guard lastLocalRunSucceeded, let date = lastLocalBackupDate,
                  FileManager.default.fileExists(atPath: local.path) else { return false }
            written = date
        }
        if iCloud {
            guard lastBackupHash != nil, let date = lastBackupDate else { return false }
            written = min(written, date)
        }
        return !DeviceBackupExclusion.changed(
            after: written, storeFileNames: directory.backedUpStoreFileNames, container: directory.containerURL,
        )
    }

    // MARK: - Device backups

    /// The exclusion pass in flight; passes run one after another.
    @ObservationIgnored private var exclusionPass: Task<Void, Never>?

    /// Set or clear the device-backup exclusion on every journal file, by
    /// whether Piru's own backup can restore it now
    /// (``DeviceBackupExclusion/mayExclude(_:)``). Cheap enough to ask for
    /// at every store open and every return to the foreground; the Keychain
    /// read and the file flags run off the main actor.
    func refreshDeviceBackupExclusion() {
        let stores = directory.backedUpStoreFileNames
        let decoyStores = directory.decoyStoreFileNames
        let container = directory.containerURL
        let sealedFile = localURL
        let sealer = sealer
        let previous = exclusionPass
        exclusionPass = Task(name: "Device backup exclusion") {
            await previous?.value
            // Read after the pass before this one: it may have found the
            // sealed file stale.
            let asked = keepsJournalOutOfDeviceBackups
            let copyTaken = lastLocalRunSucceeded ? lastLocalBackupDate : nil
            let succeeded = copyTaken != nil
            let sealedWith = lastLocalKeyIdentity
            let result = await Self.applyExclusion(
                optedIn: asked, copyTaken: copyTaken, sealedWith: sealedWith,
                iCloudSignedIn: iCloudAvailable, stores: stores, container: container, sealedFile: sealedFile,
                sealer: sealer,
            )
            await Self.excludeDecoyStores(decoyStores, in: container)
            // The decoy's backup pages say nothing of how the real one is keyed.
            automaticKey = reachesSealedBackups ? result.key : .deviceKey
            journalExcludedFromDeviceBackups = result.excluded
            if asked, succeeded, let current = result.keyIdentity, current != sealedWith {
                // Another key took this one's place (entered by hand on
                // another device, say): the next run seals the file again.
                lastLocalHash = nil
                lastLocalRunSucceeded = false
            }
        }
    }

    /// Waits for the exclusion passes asked for so far.
    func deviceBackupExclusionSettled() async {
        await exclusionPass?.value
    }

    private struct ExclusionResult {
        var key: BackupCrypto.AutomaticKey
        var excluded: Bool
        /// The key automatic backups are sealed with now, when the pass read it.
        var keyIdentity: String?
    }

    /// `copyTaken` is when the sealed file's copy was taken, `nil` when the
    /// last automatic run failed or none ran.
    @concurrent
    private nonisolated static func applyExclusion(
        optedIn: Bool, copyTaken: Date?, sealedWith: String?, iCloudSignedIn: Bool, stores: [String], container: URL,
        sealedFile: URL?, sealer: AutomaticSealer,
    ) async -> ExclusionResult {
        let key = sealer.kind()
        let keyIdentity = optedIn && copyTaken != nil ? sealer.identity() : nil
        let copy = DeviceBackupExclusion.RestorableCopy(
            optedIn: optedIn,
            lastBackupSucceeded: copyTaken != nil,
            sealedFileExists: sealedFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
            holdsEveryChange: copyTaken.map {
                !DeviceBackupExclusion.changed(after: $0, storeFileNames: stores, container: container)
            } ?? false,
            key: key,
            keyReadable: keyIdentity != nil && keyIdentity == sealedWith,
            iCloudSignedIn: iCloudSignedIn,
        )
        let excluded = DeviceBackupExclusion.mayExclude(copy)
        DeviceBackupExclusion.apply(
            excluded: excluded,
            storeFileNames: stores,
            container: container,
            caches: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        )
        return ExclusionResult(key: key, excluded: excluded, keyIdentity: keyIdentity)
    }

    /// Whatever Keep Journal Out of Device Backups says: the decoy's stores
    /// are never in a device backup (``ProfileDirectory/decoyStoreFileNames``).
    @concurrent
    private nonisolated static func excludeDecoyStores(_ names: [String], in container: URL) async {
        DeviceBackupExclusion.apply(excluded: true, storeFileNames: names, container: container, caches: nil)
    }

    /// Keep the journal out of device backups from now on, or put it back.
    ///
    /// On: the sealed backup is written now, and the journal leaves device
    /// backups once that copy can restore it. Off: the journal goes back
    /// into device backups first, and only then is the sealed file removed.
    func setKeepsJournalOutOfDeviceBackups(_ keepsOut: Bool, context: ModelContext) async {
        guard reachesSealedBackups, pendingRestore == nil, keepsOut != keepsJournalOutOfDeviceBackups else { return }
        keepsJournalOutOfDeviceBackups = keepsOut
        defaults.set(keepsOut, forKey: Self.keepsJournalOutKey)
        if keepsOut {
            await writeAutomaticBackup(context: context, resealing: true)
        } else {
            refreshDeviceBackupExclusion()
        }
        await deviceBackupExclusionSettled()
        guard !keepsOut else { return }
        lastLocalBackupDate = nil
        lastLocalHash = nil
        lastLocalKeyIdentity = nil
        lastLocalRunSucceeded = false
        let local = localURL
        await Task.detached {
            Self.writeEpoch.withLock { epoch in
                epoch += 1
                if let local { try? FileManager.default.removeItem(at: local) }
            }
        }.value
    }

    /// Seal automatic backups with a passphrase-derived key from now on
    /// (`nil` goes back to the key in iCloud Keychain), and write one now.
    func setAutomaticPassphrase(_ passphrase: String?, context: ModelContext) async throws {
        guard reachesSealedBackups, pendingRestore == nil else { return }
        try await Task.detached {
            if let passphrase {
                try BackupCrypto.setAutomaticPassphrase(passphrase)
            } else {
                try BackupCrypto.clearAutomaticPassphrase()
            }
        }.value
        await sealAgain(context: context)
    }

    /// The key changed: every copy this device keeps is sealed with the new one.
    private func sealAgain(context: ModelContext) async {
        lastLocalHash = nil
        lastBackupHash = nil
        lastLocalRunSucceeded = false
        await writeAutomaticBackup(context: context, resealing: true)
    }

    // MARK: - The backup key, by hand

    /// The device backup key as text, for the user to keep somewhere of
    /// their own. `nil` while the decoy journal shows, and while a journal
    /// waits for a key this device lacks: making one then would give them
    /// the wrong key to keep.
    func deviceKeyText() async throws -> String? {
        guard reachesSealedBackups, pendingRestore == nil else { return nil }
        return try await Task.detached { try BackupCrypto.exportDeviceKey() }.value
    }

    /// Make the key `text` spells this device's backup key.
    ///
    /// While a journal waits in the sealed backup, only the key that opens
    /// it is taken, and the journal comes back. Otherwise the backups this
    /// device keeps are sealed again with the new key.
    func enterDeviceKey(_ text: String, context: ModelContext) async throws {
        guard reachesSealedBackups else { return }
        guard let key = BackupCrypto.parseKeyText(text) else { throw ManagerError.notABackupKey }
        let waiting = pendingRestore != nil
        let local = localURL
        try await Task.detached {
            if waiting {
                guard let local, let envelope = try? Self.boundedContents(of: local),
                      BackupCrypto.deviceKey(key, opens: envelope)
                else { throw ManagerError.keyDoesNotOpenBackup }
            }
            try BackupCrypto.installDeviceKey(text)
        }.value
        if pendingRestore != nil {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        } else {
            await sealAgain(context: context)
        }
    }

    // MARK: - After a device restore

    /// A device restore brings back the sealed backup and the preferences,
    /// and no journal: bring the journal back from the sealed backup.
    ///
    /// A journal is found waiting only in a journal with nothing in it, and
    /// only when the preferences say this install once wrote the sealed file.
    /// Delete Everything removes both, so a journal emptied on purpose stays
    /// empty. Once found, it waits until the backup opens, however much is
    /// logged meanwhile, and the restore then merges it into what was logged.
    func restoreAfterDeviceRestoreIfNeeded(container: ModelContainer, passphrase: String? = nil) async {
        // The launch's temporary store is no journal to restore into.
        guard !container.isLaunchFallback else { return }
        lookedForWaitingJournal = true
        // The decoy journal is no place for the real one, which keeps waiting.
        guard reachesSealedBackups else { return }
        guard lastLocalBackupDate != nil, let local = localURL, FileManager.default.fileExists(atPath: local.path) else {
            pendingRestore = nil
            return
        }
        let ownerStore = directory.containerURL.appendingPathComponent(StoreRecovery.activeStoreName)
        guard pendingRestore != nil || StoreRecovery.launchUserDataCount(at: ownerStore) == 0 else { return }
        do {
            let envelope = try Self.boundedContents(of: local)
            let plaintext = try await Task.detached { try BackupCrypto.decrypt(envelope, passphrase: passphrase) }.value
            try apply(plaintext: plaintext, strategy: .merge, context: container.mainContext, directory: directory)
            pendingRestore = nil
            Logger.backupManager.notice("Journal restored from the sealed backup after a device restore.")
        } catch BackupCrypto.BackupError.deviceKeyUnavailable {
            pendingRestore = .waitingForKey
        } catch BackupCrypto.BackupError.emptyPassphrase, BackupCrypto.BackupError.decryptionFailed {
            pendingRestore = .needsPassphrase
        } catch {
            pendingRestore = .importFailed
            Logger.backupManager.error("Restore after a device restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Manual encrypted export

    /// Export the journal and seal it with a passphrase-derived key. Returns a
    /// temporary `.piruenc` file URL suitable for a `ShareLink`. Key derivation
    /// (600 000 PBKDF2 rounds) and sealing run off the main actor.
    func exportEncrypted(context: ModelContext, passphrase: String) async throws -> URL {
        let plaintext = try DataExportImport.exportBackupJSON(context: context)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(DataExportImport.exportFilename)
            .appendingPathExtension(Self.fileExtension)
        try await Task.detached {
            let envelope = try BackupCrypto.encryptWithPassphrase(plaintext, passphrase: passphrase)
            try envelope.write(to: url, options: .atomic)
        }.value
        return url
    }

    // MARK: - Restore

    /// Restore from a user-selected `.piruenc` file (e.g. via the document picker).
    @discardableResult
    func restore(fromFileAt url: URL, passphrase: String?, strategy: RestoreStrategy, context: ModelContext) async throws -> Bool {
        let data = try Self.boundedContents(of: url)
        return try await applyRestore(envelope: data, passphrase: passphrase, strategy: strategy, context: context)
    }

    /// Restore from the latest automatic iCloud backup, downloading it first if
    /// it's not yet local.
    @discardableResult
    func restoreFromICloud(passphrase: String?, strategy: RestoreStrategy, context: ModelContext) async throws -> Bool {
        guard reachesSealedBackups else { throw ManagerError.noBackupFound }
        guard let data = try await Task.detached(operation: { try Self.readICloud() }).value else {
            throw ManagerError.noBackupFound
        }
        return try await applyRestore(envelope: data, passphrase: passphrase, strategy: strategy, context: context)
    }

    private func applyRestore(
        envelope data: Data, passphrase: String?, strategy: RestoreStrategy, context: ModelContext,
    ) async throws -> Bool {
        // Decrypt off the main actor — passphrase restores run PBKDF2. Crucially
        // this happens *before* any destructive store mutation, so a wrong
        // passphrase or unavailable device key can never wipe data.
        let plaintext = try await Task.detached { try BackupCrypto.decrypt(data, passphrase: passphrase) }.value
        return try await restore(plaintext: plaintext, strategy: strategy, context: context)
    }

    /// Restores a decrypted backup payload by `strategy`, first asking the
    /// user about any profile it would change or that came from another
    /// device's owner (``ProfileRestoreRequest``). `false` when they cancel,
    /// with nothing restored.
    @discardableResult
    func restore(
        plaintext: Data, strategy: RestoreStrategy, context: ModelContext, directory: ProfileDirectory = .shared,
    ) async throws -> Bool {
        let conflicts = profileConflicts(in: plaintext, directory: directory)
        var choices: [UUID: ProfileRestoreChoice] = [:]
        if !conflicts.isEmpty {
            guard let chosen = await ProfileRestoreRequest.shared.ask(conflicts) else { return false }
            choices = chosen
        }
        try apply(plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices)
        return true
    }

    /// Imports a decrypted backup payload by `strategy`. A backup made with one
    /// profile restores into the open journal (`context`); one made with
    /// several brings every profile back, settled by `choices`
    /// (``applyProfiles(_:plaintext:strategy:context:directory:choices:)``).
    func apply(
        plaintext: Data,
        strategy: RestoreStrategy,
        context: ModelContext,
        directory: ProfileDirectory = .shared,
        choices: [UUID: ProfileRestoreChoice] = [:],
    ) throws {
        if let section = DataExportImport.profilesSection(in: plaintext) {
            try applyProfiles(
                section, plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices,
            )
        } else {
            try apply(journal: plaintext, strategy: strategy, context: context, customStore: .shared)
        }
        Logger.backupManager.notice("Restore (\(String(describing: strategy), privacy: .public)) completed.")
    }

    /// One journal's restore into `context`, whose store is the scoped
    /// profile's (``ProfileScope``).
    func apply(
        journal plaintext: Data, strategy: RestoreStrategy, context: ModelContext, customStore: CustomSubstanceStore,
    ) throws {
        switch strategy {
        case .merge:
            try DataExportImport.importJSON(data: plaintext, context: context, customStore: customStore)
        case .replace:
            // Decode the whole payload before the wipe: a file that cannot
            // import must leave the journal as it was.
            try DataExportImport.validate(plaintext)
            // Never wipe without a recoverable copy first.
            StoreRecovery.snapshotStore(reason: "prerestore")
            try DataExportImport.deleteAll(context: context)
            // The custom-substance cache still lists the deleted rows until it
            // reloads, and the importer skips any custom it already lists.
            customStore.resetAfterDeletion()
            try DataExportImport.importJSON(data: plaintext, context: context, customStore: customStore, mode: .replace)
        }
    }

    // MARK: - iCloud backup management

    /// Whether an iCloud backup file exists (downloaded or cloud-only
    /// placeholder). Runs off the main actor: the iCloud container lookup and
    /// the file checks can block.
    @concurrent
    nonisolated static func iCloudBackupExists() async -> Bool {
        guard PrivacySettings.lens() == .real, let docs = try? iCloudDocumentsURL() else { return false }
        let file = docs.appendingPathComponent(backupFilename)
        if FileManager.default.fileExists(atPath: file.path) { return true }
        let placeholder = docs.appendingPathComponent(".\(backupFilename).icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }

    /// Remove the iCloud backup file and reset tracking state.
    func removeICloudBackup() async throws {
        guard reachesSealedBackups else { return }
        try await Task.detached { try Self.deleteICloudFile() }.value
        lastBackupDate = nil
        lastBackupHash = nil
    }

    /// Disable the iCloud Drive copy and remove every sealed backup: the
    /// iCloud file and the one in Documents. Delete Everything ends here, so
    /// nothing is left to bring the journal back.
    func disableAndRemoveBackup() async {
        autoICloudEnabled = false
        lastBackupDate = nil
        guard reachesSealedBackups else { return }
        lastBackupHash = nil
        lastLocalBackupDate = nil
        lastLocalHash = nil
        lastLocalKeyIdentity = nil
        lastLocalRunSucceeded = false
        pendingRestore = nil
        let local = localURL
        await Task.detached {
            Self.writeEpoch.withLock { epoch in
                epoch += 1
                try? Self.deleteICloudFile()
                if let local { try? FileManager.default.removeItem(at: local) }
            }
        }.value
        refreshDeviceBackupExclusion()
    }

    // MARK: - iCloud file IO (off the main actor)

    private nonisolated static func deleteICloudFile() throws {
        let src = try iCloudDocumentsURL().appendingPathComponent(backupFilename)
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var deleteError: Error?
        coordinator.coordinate(writingItemAt: src, options: .forDeleting, error: &coordError) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            do { try FileManager.default.removeItem(at: url) } catch { deleteError = error }
        }
        if let coordError { throw coordError }
        if let deleteError { throw deleteError }
    }

    private nonisolated static func iCloudDocumentsURL() throws -> URL {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            throw ManagerError.iCloudUnavailable
        }
        return container.appendingPathComponent("Documents", isDirectory: true)
    }

    private nonisolated static func writeICloud(_ data: Data) throws {
        let docs = try iCloudDocumentsURL()
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let dst = docs.appendingPathComponent(backupFilename)

        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var writeError: Error?
        coordinator.coordinate(writingItemAt: dst, options: .forReplacing, error: &coordError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }

    private nonisolated static func readICloud() throws -> Data? {
        let src = try iCloudDocumentsURL().appendingPathComponent(backupFilename)
        // Trigger a download if only a placeholder is present locally.
        try? FileManager.default.startDownloadingUbiquitousItem(at: src)

        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var result: Data?
        var readError: Error?
        coordinator.coordinate(readingItemAt: src, options: [], error: &coordError) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            do { result = try boundedContents(of: url) } catch { readError = error }
        }
        if let coordError { throw coordError }
        if let readError { throw readError }
        return result
    }

    // MARK: - Helpers

    /// Read a file into memory only if it's within the envelope size ceiling, so
    /// a hostile (or corrupt) `.piruenc` can't OOM the app before parsing.
    private nonisolated static func boundedContents(of url: URL) throws -> Data {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= BackupCrypto.maxEnvelopeBytes else { throw ManagerError.fileTooLarge }
        return try Data(contentsOf: url)
    }
}
