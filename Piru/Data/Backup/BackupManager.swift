import Foundation
import os
import SwiftData
#if canImport(UIKit)
    import UIKit
#endif

/// Orchestrates Piru's backup paths on top of ``BackupCrypto`` and the
/// existing ``DataExportImport`` (PsyLog JSON) and ``StoreRecovery`` machinery:
///
/// - **Automatic backup**: on each backgrounding every profile's journal is
///   exported and sealed with the automatic key (the device's iCloud-Keychain
///   key, or a passphrase-derived one). Every place it goes is opt-in:
///   - **Device Backup ▸ Encrypted Journal** writes it into the app's own
///     Documents, where any device backup carries it, and takes the journal
///     itself out of those backups (``DeviceBackupExclusion``). **Nothing**
///     takes every journal out of them and writes no copy there.
///   - **Encrypted in iCloud Drive** writes it to the app's iCloud Drive container.
///   - **Encrypted in a Folder** writes it into a folder the user picked, held
///     by a security-scoped bookmark: Piru's own folder in Files, or a cloud
///     app's, from which a shortcut or the cloud app takes it on.
///   - **Encrypted on Your Server** uploads it to a WebDAV server the user
///     named (``ServerBackup``), after the other copies are written.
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
        case folderUnreachable
        case noServerBackup
        case unavailable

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
                String(localized: "That key doesn't open this backup.")
            case .folderUnreachable:
                String(localized: "Piru can no longer reach this folder. Choose it again to keep backing up.")
            case .noServerBackup:
                String(localized: "There's no Piru backup on the server.")
            case .unavailable:
                String(localized: "Piru can't make a backup right now.")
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

    /// Every write and removal of the sealed copies' files.
    private nonisolated static let files = Files()

    private let defaults: UserDefaults
    private let directoryOverride: ProfileDirectory?
    /// Where the sealed automatic backup is written (``localBackupURL``).
    private let localURL: URL?
    /// The app's own `Documents` and `Library`, whose files leave device
    /// backups with ``DeviceBackupChoice/nothing`` as the App Group's do.
    private let appFolders: [URL]
    private let sealer: AutomaticSealer
    /// The copy on the user's own server.
    let server: ServerBackup
    /// Coalesce rapid foreground/background transitions.
    private let minInterval: TimeInterval

    private(set) var status: Status = .idle
    /// Moves whenever the backup folder or its last write changes, so views
    /// reading ``backupFolderName`` and ``lastFolderBackupDate`` (which live
    /// in the defaults) update.
    private var folderRevision = 0
    /// Moves whenever the iCloud Drive switch or its last write changes, so views reading
    /// ``autoICloudEnabled`` and ``lastBackupDate`` (which live in the defaults) update.
    private var iCloudRevision = 0
    /// Why the last write into the backup folder failed, `nil` once one
    /// succeeds. The other copies keep their own ``status``.
    var folderFailure: String? {
        reachesSealedBackups ? failedFolderWrite?.message : nil
    }

    /// The last folder write that failed. A folder that cannot be reached is
    /// tried again an hour later, or at once when the user asks: until then
    /// a run does not gather and seal the journal for it alone.
    private var failedFolderWrite: (message: String, at: Date)?
    private static let folderRetryInterval: TimeInterval = 3600
    /// What backups of this device carry of Piru: the journal as it is,
    /// Piru's encrypted backup of it, or nothing at all. An install that
    /// never chose carries the journal; a fresh one starts with
    /// ``DeviceBackupContents/settingsOnly`` (``startFreshInstall()``).
    enum DeviceBackupChoice: String, CaseIterable, Sendable {
        case journal
        /// The sealed backup in Documents, in place of the journal whenever
        /// that copy can restore it (``DeviceBackupExclusion/mayExclude(_:)``).
        case encryptedBackup
        /// No journal, no paired person, no sealed copy, no other file of
        /// Piru's: a lost or erased device brings nothing of Piru back from
        /// its backups, or only its settings
        /// (``keepsSettingsInDeviceBackups``).
        case nothing
    }

    /// ``DeviceBackupChoice`` and ``keepsSettingsInDeviceBackups`` as one
    /// choice of four, from the least a device backup can hold of Piru to
    /// the most.
    enum DeviceBackupContents: String, CaseIterable, Sendable {
        case nothing
        case settingsOnly
        /// Piru's encrypted backup in place of the journal.
        case encryptedJournal
        case journal
    }

    var deviceBackupContents: DeviceBackupContents {
        switch deviceBackupChoice {
        case .nothing: keepsSettingsInDeviceBackups ? .settingsOnly : .nothing
        case .encryptedBackup: .encryptedJournal
        case .journal: .journal
        }
    }

    private(set) var deviceBackupChoice: DeviceBackupChoice
    /// With ``DeviceBackupChoice/nothing``, device backups still carry the
    /// settings.
    private(set) var keepsSettingsInDeviceBackups: Bool
    /// A change of ``deviceBackupChoice`` is under way; the next waits for it.
    private(set) var isChangingDeviceBackupChoice = false

    /// Device backups carry the sealed backup in place of the journal.
    var keepsJournalOutOfDeviceBackups: Bool {
        deviceBackupChoice == .encryptedBackup
    }

    /// The journal is out of device backups: restorable from Piru's own
    /// sealed backup, or, with ``DeviceBackupChoice/nothing``, not restorable
    /// from them at all. `false` means device backups carry it.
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
            defaults[.backupLocalPendingRestore] = newValue
        }
    }

    /// ``pendingRestore`` as stored, whatever journal shows.
    private var waitingRestore: PendingRestore?

    enum PendingRestore: String, Equatable, Sendable {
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

    /// Tests pass defaults, a directory, a sealed-file location, a sealer and
    /// a server backup of their own.
    init(
        defaults: UserDefaults = UserDefaults(suiteName: AppIdentity.appGroup) ?? .standard,
        directory: ProfileDirectory? = nil,
        localBackup: URL? = BackupManager.localBackupURL,
        appFolders: [URL] = BackupManager.appFolders,
        sealer: AutomaticSealer = .keychain,
        server: ServerBackup? = nil,
        minInterval: TimeInterval = 30,
    ) {
        self.defaults = defaults
        directoryOverride = directory
        localURL = localBackup
        self.appFolders = appFolders
        self.sealer = sealer
        self.server = server ?? ServerBackup(defaults: defaults)
        self.minInterval = minInterval
        deviceBackupChoice = Self.deviceBackupChoice(in: defaults)
        keepsSettingsInDeviceBackups = defaults[.backupKeepsSettingsInDeviceBackups]
        waitingRestore = defaults[.backupLocalPendingRestore]
    }

    private static func deviceBackupChoice(in defaults: UserDefaults) -> DeviceBackupChoice {
        if defaults[.backupLeavesEverythingOutOfDeviceBackups] { return .nothing }
        return defaults[.backupKeepsJournalOutOfDeviceBackups] ? .encryptedBackup : .journal
    }

    private var directory: ProfileDirectory {
        directoryOverride ?? .shared
    }

    /// Read the opt-in and a waiting journal again: what ``init`` read came
    /// from files that could not be read yet
    /// (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reloadAfterLockedLaunch() {
        deviceBackupChoice = Self.deviceBackupChoice(in: defaults)
        keepsSettingsInDeviceBackups = defaults[.backupKeepsSettingsInDeviceBackups]
        waitingRestore = defaults[.backupLocalPendingRestore]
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
        get {
            _ = iCloudRevision
            return PrivacySettings.journalChoices(defaults: defaults)[.backupAutoICloudEnabled]
        }
        set {
            let choices = PrivacySettings.journalChoices(defaults: defaults)
            choices[.backupAutoICloudEnabled] = newValue
            iCloudRevision += 1
        }
    }

    /// When the journal the iCloud Drive copy holds was read (`nil` if
    /// never): it holds every change saved before then.
    var lastBackupDate: Date? {
        get {
            _ = iCloudRevision
            let t = PrivacySettings.journalChoices(defaults: defaults)[.backupICloudLastSuccessDate]
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            let choices = PrivacySettings.journalChoices(defaults: defaults)
            choices[.backupICloudLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0
            iCloudRevision += 1
        }
    }

    /// Whether the user has an iCloud account available (does not guarantee the
    /// Drive container is provisioned — that's surfaced when a backup runs).
    var iCloudAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    private var lastBackupHash: String? {
        get { defaults[.backupICloudLastPlaintextHash] }
        set { defaults[.backupICloudLastPlaintextHash] = newValue }
    }

    /// When the journal the sealed file in Documents holds was read (`nil`
    /// if never): it holds every change saved before then, and a journal
    /// file written after it is a change it may lack.
    private(set) var lastLocalBackupDate: Date? {
        get {
            let t = defaults[.backupLocalLastSuccessDate]
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { defaults[.backupLocalLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0 }
    }

    private var lastLocalHash: String? {
        get { defaults[.backupLocalLastPlaintextHash] }
        set { defaults[.backupLocalLastPlaintextHash] = newValue }
    }

    /// Whether the last automatic run wrote, or found current, the sealed file.
    private var lastLocalRunSucceeded: Bool {
        get { defaults[.backupLocalLastRunSucceeded] }
        set { defaults[.backupLocalLastRunSucceeded] = newValue }
    }

    /// Names the key that sealed the file in Documents
    /// (``BackupCrypto/automaticKeyIdentity()``).
    private var lastLocalKeyIdentity: String? {
        get { defaults[.backupLocalKeyIdentity] }
        set { defaults[.backupLocalKeyIdentity] = newValue }
    }

    /// The picked backup folder's security-scoped bookmark, `nil` while
    /// folder backup is off. The user's own journal's alone: a folder picked
    /// while the decoy shows keeps only its name (``backupFolderName``).
    private var folderBookmark: Data? {
        get { reachesSealedBackups ? defaults[.backupFolderBookmark] : nil }
        set {
            guard reachesSealedBackups else { return }
            defaults[.backupFolderBookmark] = newValue
        }
    }

    /// A copy of the journal lives off this device: in iCloud Drive, on the
    /// user's server, or in a backup folder outside Piru's own Documents (a copy there is lost with
    /// the device).
    var journalHasCopyOffDevice: Bool {
        _ = folderRevision
        let folderOffDevice = backupFolderName != nil
            && !PrivacySettings.journalChoices(defaults: defaults)[.backupFolderInApp]
        return (autoICloudEnabled && iCloudAvailable) || folderOffDevice || server.server != nil
    }

    /// The name of the folder automatic backups are also written into, `nil`
    /// while folder backup is off.
    var backupFolderName: String? {
        _ = folderRevision
        return PrivacySettings.journalChoices(defaults: defaults)[.backupFolderName]
    }

    /// When the journal the folder's copy holds was read (`nil` if never).
    private(set) var lastFolderBackupDate: Date? {
        get {
            _ = folderRevision
            let t = PrivacySettings.journalChoices(defaults: defaults)[.backupFolderLastSuccessDate]
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            let choices = PrivacySettings.journalChoices(defaults: defaults)
            choices[.backupFolderLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0
            folderRevision += 1
        }
    }

    private var lastFolderHash: String? {
        get { defaults[.backupFolderLastPlaintextHash] }
        set { defaults[.backupFolderLastPlaintextHash] = newValue }
    }

    /// The sealed automatic backup in the app's own Documents, which every
    /// device backup carries.
    nonisolated static var localBackupURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(backupFilename)
    }

    /// The app's own `Documents` and `Library`.
    nonisolated static var appFolders: [URL] {
        [FileManager.SearchPathDirectory.documentDirectory, .libraryDirectory]
            .compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
    }

    // MARK: - Automatic backup

    /// Export every profile → seal with the automatic key → write into
    /// Documents when the journal is kept out of device backups, into iCloud
    /// Drive when iCloud Backup is on, and into the backup folder and the
    /// user's server when they are set. Skips a write whose copy is
    /// current, and a call within ``minInterval`` of the last. Ends by
    /// bringing the device-backup exclusion in line with the outcome.
    ///
    /// `beforeSending` runs once the journal is read and the copies on this
    /// device are written, before the upload to the server, which can take as
    /// long as the network does.
    func runAutomaticBackup(context: ModelContext, beforeSending: () async -> Void = {}) async {
        await writeAutomaticBackup(context: context, resealing: false)
        await beforeSending()
        await server.send()
    }

    /// ``runAutomaticBackup(context:)``. `resealing` writes every copy again
    /// whatever its state: the key just changed. `now` skips only
    /// ``minInterval``: a copy was just asked for.
    ///
    /// Every run, a skipped one too, ends with the exclusion pass, and waits
    /// for it: a journal changed since its sealed copy goes back into device
    /// backups before the app can be suspended. The server's copy is left
    /// queued (``ServerBackup/send()``).
    private func writeAutomaticBackup(context: ModelContext, resealing: Bool, now: Bool = false) async {
        await writeCopies(context: context, resealing: resealing, now: now)
        refreshDeviceBackupExclusion()
        await deviceBackupExclusionSettled()
    }

    private func writeCopies(context: ModelContext, resealing: Bool, now: Bool) async {
        // The sealed file from before the decoy journal showed stays as it
        // is: writing one now would replace it with the decoy. And a backup
        // of the launch's temporary store would replace the last backup of
        // the real journal with an empty one, and one made while a linked
        // profile shows would replace it with someone else's journal.
        guard reachesSealedBackups, ProfileScope.linkedProfile == nil, !context.container.isLaunchFallback else { return }
        let wantsLocal = keepsJournalOutOfDeviceBackups
        let wantsICloud = autoICloudEnabled && iCloudAvailable
        let bookmark = folderBookmark
        let folderResting = failedFolderWrite.map { Date().timeIntervalSince($0.at) < Self.folderRetryInterval } ?? false
        let wantsFolder = bookmark != nil && (resealing || now || !folderResting)
        let wantsServer = server.isWanted(now: resealing || now)
        let sealsFolderCopy = sealsCopyInOwnFolder
        let leavesEverythingOut = deviceBackupChoice == .nothing
        guard wantsLocal || wantsICloud || wantsFolder || wantsServer else { return }
        // Never write over a journal that waits in the sealed backup: after
        // a device restore the file is the only copy until its key arrives,
        // and the journal here is empty.
        if !lookedForWaitingJournal {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        }
        guard pendingRestore == nil else { return }
        if case .running = status { return }
        guard let local = localURL else { return }
        if !resealing, !now,
           let lastWrite = earliestWrite(local: wantsLocal, iCloud: wantsICloud, folder: wantsFolder, server: wantsServer),
           Date().timeIntervalSince(lastWrite) < minInterval { return }
        // The journal is read from what is saved.
        context.saveOrLog("automatic backup")
        // The copies hold every change saved before this moment. One saved
        // while they are sealed is newer than they are, so the next run takes
        // it, and device backups keep the journal until then.
        let read = Date()
        if !resealing,
           copiesAreCurrent(local: wantsLocal ? local : nil, iCloud: wantsICloud, folder: wantsFolder, server: wantsServer) { return }

        status = .running
        do {
            // Read before the journal is: a removal while it is read leaves
            // that journal unwritten.
            let epoch = await Self.files.epoch
            // The revision leaves out the export's own time, so a journal
            // that has not changed matches the copy and is not sealed again.
            let snapshot = try await DataExportImport.captureBackupSnapshot(context: context, directory: directory)
            let hash = snapshot.revision
            // A device restore under Nothing with Keep Settings brings back
            // the settings and no journal, while iCloud Drive, the backup
            // folder and the server hold the journal that was lost: a run of its own accord
            // never replaces a copy written before with an empty journal.
            // Back Up Now does.
            let keepsCopies = !resealing && !now && leavesEverythingOut && keepsSettingsInDeviceBackups
                && snapshot.holdsNoEntries
            let wantsICloud = wantsICloud && !(keepsCopies && lastBackupDate != nil)
            let wantsFolder = wantsFolder && !(keepsCopies && lastFolderBackupDate != nil)
            let wantsServer = wantsServer && !(keepsCopies && server.lastBackupDate != nil)
            let localCurrent = !wantsLocal || (hash == lastLocalHash && FileManager.default.fileExists(atPath: local.path))
            let cloudCurrent = !wantsICloud || (hash == lastBackupHash && lastBackupDate != nil)
            let folderCurrent = !wantsFolder || (hash == lastFolderHash && lastFolderBackupDate != nil)
            let serverCurrent = !wantsServer || server.holds(hash)
            if localCurrent, cloudCurrent, folderCurrent, serverCurrent {
                // Nothing changed, nothing to write: the copies hold the
                // journal as it was read, though its files were written to.
                if wantsLocal {
                    lastLocalRunSucceeded = true
                    lastLocalBackupDate = read
                }
                if wantsICloud { lastBackupDate = read }
                if wantsFolder { lastFolderBackupDate = read }
                if wantsServer { server.confirm(readAt: read) }
                status = .idle
                return
            }
            // Keychain IO, sealing and the writes all run off the main actor.
            // Seal When iPhone Locks covers this file too: its key can be
            // read on a locked phone, so the file itself must not be.
            var localOptions: Data.WritingOptions = [.atomic]
            #if os(iOS)
                if PrivacySettings.sealsWhenLocked() { localOptions.insert(.completeFileProtection) }
            #endif
            let copies = Files.Copies(
                local: localCurrent ? nil : local, localOptions: localOptions, iCloud: !cloudCurrent,
                folder: folderCurrent ? nil : bookmark.map {
                    Files.Folder(bookmark: $0, sealed: sealsFolderCopy, leavesEverythingOut: leavesEverythingOut)
                },
            )
            let (envelope, keyIdentity, folderOutcome) = try await Self.sealAndWrite(
                snapshot, sealer: sealer, epoch: epoch, copies: copies,
            )
            guard await Self.files.epoch == epoch else {
                status = .idle
                return
            }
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
            // Turned off, or moved to another folder, while this copy was sealed.
            if wantsFolder, folderBookmark == bookmark {
                switch folderOutcome?.result {
                case nil:
                    lastFolderBackupDate = read
                case let .success(renewed):
                    if let renewed { folderBookmark = renewed }
                    lastFolderHash = hash
                    lastFolderBackupDate = read
                    failedFolderWrite = nil
                case let .failure(error):
                    lastFolderHash = nil
                    failedFolderWrite = (error.localizedDescription, Date())
                    Logger.backupManager.error("Folder backup failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            if wantsServer {
                if serverCurrent {
                    server.confirm(readAt: read)
                } else {
                    server.queue(ServerBackup.Copy(envelope: envelope, revision: hash, read: read))
                }
            }
            status = .success(Date())
            Logger.backupManager.notice("Automatic backup sealed (\(envelope.count, privacy: .public) bytes).")
        } catch {
            if wantsLocal { lastLocalRunSucceeded = false }
            Logger.backupManager.error("Automatic backup failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    /// `snapshot` sealed with the automatic key and written to `copies`,
    /// unless a removal moved the files' epoch since `epoch` was read.
    @concurrent
    private nonisolated static func sealAndWrite(
        _ snapshot: BackupSnapshot, sealer: AutomaticSealer, epoch: Int, copies: Files.Copies,
    ) async throws -> (envelope: Data, keyIdentity: String?, folder: FolderWrite?) {
        let envelope = try await seal(snapshot, sealer: sealer, checkingICloud: copies.iCloud)
        let keyIdentity = sealer.identity()
        let folder = try await files.write(envelope, epoch: epoch, to: copies)
        return (envelope, keyIdentity, folder)
    }

    /// `snapshot` sealed with the automatic key. With `checkingICloud`, a
    /// device that holds no key yet never replaces a backup already in iCloud
    /// Drive: the key that opens that one may still be on its way, and
    /// sealing now would make another.
    @concurrent
    private nonisolated static func seal(
        _ snapshot: BackupSnapshot, sealer: AutomaticSealer, checkingICloud: Bool,
    ) async throws -> Data {
        if checkingICloud, sealer.identity() == nil, await iCloudBackupExists() {
            throw BackupCrypto.BackupError.deviceKeyUnavailable
        }
        return try sealer.seal(snapshot.plaintext())
    }

    /// The oldest of the times the copies a run would write were last
    /// written, `nil` when one of them never was.
    private func earliestWrite(local: Bool, iCloud: Bool, folder: Bool, server wantsServer: Bool) -> Date? {
        var dates: [Date?] = []
        if local { dates.append(lastLocalRunSucceeded ? lastLocalBackupDate : nil) }
        if iCloud { dates.append(lastBackupDate) }
        if folder { dates.append(lastFolderHash == nil ? failedFolderWrite?.at : lastFolderBackupDate) }
        if wantsServer { dates.append(server.lastAttempt) }
        guard !dates.contains(nil) else { return nil }
        return dates.compactMap(\.self).min()
    }

    /// Whether every copy this run would write (`local`, the one in iCloud
    /// Drive when `iCloud`, the folder's when `folder`, the server's when `server`) holds the journal as
    /// read after the last change to any journal file, so the export can be
    /// skipped altogether: gathering a long journal costs far more than these
    /// few `stat` calls.
    private func copiesAreCurrent(local: URL?, iCloud: Bool, folder: Bool, server wantsServer: Bool) -> Bool {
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
        if folder {
            guard lastFolderHash != nil, let date = lastFolderBackupDate else { return false }
            written = min(written, date)
        }
        if wantsServer {
            guard let date = server.currentThrough else { return false }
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
        let pairedStores = directory.pairedStoreFileNames
        let decoyStores = directory.decoyStoreFileNames
        let container = directory.containerURL
        let sealedFile = localURL
        let sealer = sealer
        let ownFolders = [container, container.appendingPathComponent("Library")] + appFolders
        let previous = exclusionPass
        exclusionPass = Task(name: "Device backup exclusion") {
            await previous?.value
            // Read after the pass before this one: it may have found the
            // sealed file stale.
            let choice = deviceBackupChoice
            let asked = choice == .encryptedBackup
            let copyTaken = lastLocalRunSucceeded ? lastLocalBackupDate : nil
            let succeeded = copyTaken != nil
            let sealedWith = lastLocalKeyIdentity
            // Every other file first: the journals' own flags are set after it.
            await Self.leaveOutOwnFiles(
                everything: choice == .nothing, keepingSettings: keepsSettingsInDeviceBackups, in: ownFolders,
            )
            let result = await Self.applyExclusion(
                choice: choice, copyTaken: copyTaken, sealedWith: sealedWith, iCloudSignedIn: iCloudAvailable,
                files: JournalFiles(
                    stores: stores, pairedStores: pairedStores, container: container, sealedFile: sealedFile,
                    folderBookmark: folderBookmark,
                ),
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

    /// The files an exclusion pass flags.
    private struct JournalFiles {
        /// The user's own journals' stores (``ProfileDirectory/backedUpStoreFileNames``).
        var stores: [String]
        var pairedStores: [String]
        var container: URL
        /// The sealed backup in Documents.
        var sealedFile: URL?
        /// The backup folder, which may lie in Piru's own Documents.
        var folderBookmark: Data?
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
        choice: DeviceBackupChoice, copyTaken: Date?, sealedWith: String?, iCloudSignedIn: Bool, files: JournalFiles,
        sealer: AutomaticSealer,
    ) async -> ExclusionResult {
        let (stores, pairedStores, container, sealedFile) = (files.stores, files.pairedStores, files.container, files.sealedFile)
        let optedIn = choice == .encryptedBackup
        let leavesEverythingOut = choice == .nothing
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
        let excluded = leavesEverythingOut || DeviceBackupExclusion.mayExclude(copy)
        DeviceBackupExclusion.apply(
            excluded: excluded,
            storeFileNames: stores,
            container: container,
            caches: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        )
        // Piru's own backup carries no paired person, so a device backup is
        // their only copy, unless the user wants none at all.
        DeviceBackupExclusion.apply(
            excluded: leavesEverythingOut, storeFileNames: pairedStores, container: container, caches: nil,
        )
        // A backup folder in Piru's own Documents holds a copy device
        // backups reach, at the sealed backup's own path or in a subfolder:
        // with nothing in device backups, it stays out of them too.
        for copy in Set([sealedFile, ownFolderCopy(files.folderBookmark)].compactMap(\.self))
            where FileManager.default.fileExists(atPath: copy.path) {
            DeviceBackupExclusion.setExcluded(leavesEverythingOut, on: copy)
        }
        return ExclusionResult(key: key, excluded: excluded, keyIdentity: keyIdentity)
    }

    @concurrent
    private nonisolated static func leaveOutOwnFiles(everything: Bool, keepingSettings: Bool, in folders: [URL]) async {
        DeviceBackupExclusion.leaveOut(everything: everything, keepingSettings: keepingSettings, in: folders)
    }

    /// Whatever device backups are to carry: the decoy's stores
    /// are never in a device backup (``ProfileDirectory/decoyStoreFileNames``).
    @concurrent
    private nonisolated static func excludeDecoyStores(_ names: [String], in container: URL) async {
        DeviceBackupExclusion.apply(excluded: true, storeFileNames: names, container: container, caches: nil)
    }

    /// Keep the settings in device backups while they carry nothing else
    /// of Piru.
    func setKeepsSettingsInDeviceBackups(_ keeps: Bool) {
        guard reachesSealedBackups, keeps != keepsSettingsInDeviceBackups else { return }
        keepsSettingsInDeviceBackups = keeps
        defaults[.backupKeepsSettingsInDeviceBackups] = keeps
        refreshDeviceBackupExclusion()
    }

    /// Change what backups of this device carry of Piru, as one choice of four.
    func setDeviceBackupContents(_ contents: DeviceBackupContents, context: ModelContext) async {
        guard reachesSealedBackups, pendingRestore == nil, !isChangingDeviceBackupChoice else { return }
        switch contents {
        case .nothing, .settingsOnly:
            // The settings' place is decided before the journal leaves, so one pass sets every flag.
            setKeepsSettingsInDeviceBackups(contents == .settingsOnly)
            await setDeviceBackupChoice(.nothing, context: context)
        case .encryptedJournal:
            await setDeviceBackupChoice(.encryptedBackup, context: context)
        case .journal:
            await setDeviceBackupChoice(.journal, context: context)
        }
    }

    /// A fresh install starts with device backups carrying Piru's settings
    /// and no journal. Does nothing once any of the three choices is on
    /// file, so it never changes what an install already has.
    func startFreshInstall() {
        guard reachesSealedBackups, !defaults.contains(.backupKeepsJournalOutOfDeviceBackups),
              !defaults.contains(.backupLeavesEverythingOutOfDeviceBackups),
              !defaults.contains(.backupKeepsSettingsInDeviceBackups) else { return }
        defaults[.backupLeavesEverythingOutOfDeviceBackups] = true
        defaults[.backupKeepsSettingsInDeviceBackups] = true
        deviceBackupChoice = .nothing
        keepsSettingsInDeviceBackups = true
        refreshDeviceBackupExclusion()
    }

    /// Change what backups of this device carry of Piru.
    ///
    /// - ``DeviceBackupChoice/encryptedBackup``: the sealed backup is written
    ///   now, and the journal leaves device backups once that copy can
    ///   restore it.
    /// - ``DeviceBackupChoice/journal``: the journal goes back into device
    ///   backups first, and only then is the sealed file removed.
    /// - ``DeviceBackupChoice/nothing``: every journal leaves device backups
    ///   at once, then the sealed file is removed.
    func setDeviceBackupChoice(_ choice: DeviceBackupChoice, context: ModelContext) async {
        guard reachesSealedBackups, pendingRestore == nil, !isChangingDeviceBackupChoice, choice != deviceBackupChoice
        else { return }
        isChangingDeviceBackupChoice = true
        defer { isChangingDeviceBackupChoice = false }
        deviceBackupChoice = choice
        defaults[.backupKeepsJournalOutOfDeviceBackups] = choice == .encryptedBackup
        defaults[.backupLeavesEverythingOutOfDeviceBackups] = choice == .nothing
        if choice == .encryptedBackup {
            await writeAutomaticBackup(context: context, resealing: true)
            sendInBackground()
        } else {
            refreshDeviceBackupExclusion()
        }
        await deviceBackupExclusionSettled()
        // Only the choice in force now removes the sealed file.
        guard choice != .encryptedBackup, deviceBackupChoice == choice else { return }
        lastLocalBackupDate = nil
        lastLocalHash = nil
        lastLocalKeyIdentity = nil
        lastLocalRunSucceeded = false
        // A backup folder that is Piru's own in Files holds its copy at this
        // very path: the next run writes it there again.
        lastFolderHash = nil
        await Self.files.removeSealedFile(localURL)
    }

    /// Seal automatic backups with a passphrase-derived key from now on
    /// (`nil` goes back to the key in iCloud Keychain), and write one now.
    func setAutomaticPassphrase(_ passphrase: String?, context: ModelContext) async throws {
        guard reachesSealedBackups, pendingRestore == nil else { return }
        try await offMain {
            if let passphrase {
                try BackupCrypto.setAutomaticPassphrase(passphrase)
            } else {
                try BackupCrypto.clearAutomaticPassphrase()
            }
        }
        await sealAgain(context: context)
    }

    /// The key changed: every copy this device keeps is sealed with the new one.
    private func sealAgain(context: ModelContext) async {
        lastLocalHash = nil
        lastBackupHash = nil
        lastFolderHash = nil
        server.forgetCopy()
        lastLocalRunSucceeded = false
        await writeAutomaticBackup(context: context, resealing: true)
        sendInBackground()
    }

    /// A change of key or of what device backups carry is done once this
    /// device's copies are: the screen making it does not wait for the network.
    private func sendInBackground() {
        Task(name: "Send the backup to the server") { await server.send() }
    }

    // MARK: - Backup folder

    /// What a folder write left behind: a bookmark renewed because the old one
    /// went stale, or why the folder could not be written.
    fileprivate nonisolated struct FolderWrite: Sendable {
        let result: Result<Data?, any Error>
    }

    /// What a picked folder already holds.
    enum FolderContents: Equatable {
        case empty
        /// A backup this device's key opens: a copy of this journal, or of the
        /// journal on another device signed in to the same Apple Account.
        case ownBackup
        /// A backup another key sealed, which the next write replaces.
        case otherBackup
    }

    /// The security-scoped bookmark for `folder`, a URL the folder picker
    /// returned, with access already started.
    nonisolated static func bookmark(for folder: URL) throws -> Data {
        #if os(Android)
            // Android backs up through its own folder grant (FolderBackupManager).
            throw ManagerError.folderUnreachable
        #elseif os(macOS)
            try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
            try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    /// What `folder` (a URL the folder picker returned) already holds, read off
    /// the main actor.
    @concurrent
    nonisolated static func contents(of folder: URL) async -> FolderContents {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(backupFilename)
        let placeholder = folder.appendingPathComponent(".\(backupFilename).icloud")
        let exists = FileManager.default.fileExists(atPath: file.path) || FileManager.default.fileExists(atPath: placeholder.path)
        guard exists else { return .empty }
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: nil) { url in
            data = try? boundedContents(of: url)
        }
        // A file there that cannot be read is still a backup the next write would replace.
        guard let data else { return .otherBackup }
        return (try? BackupCrypto.decrypt(data, passphrase: nil)) != nil ? .ownBackup : .otherBackup
    }

    /// Seal When iPhone Locks covers a folder copy in Piru's own container,
    /// as it does the copy in Documents: they can be the same file. A cloud
    /// app's folder keeps the protection that app gives it.
    private var sealsCopyInOwnFolder: Bool {
        #if os(iOS)
            PrivacySettings.sealsWhenLocked()
        #else
            false
        #endif
    }

    /// The user's own journal shows, so a folder picked now is the one its
    /// backups go to, and what the folder holds may be read.
    var writesBackupFolder: Bool {
        reachesSealedBackups
    }

    /// Write every automatic backup into `folder` too from now on, and write
    /// one there now. `bookmark` is ``bookmark(for:)``'s.
    func setBackupFolder(bookmark: Data, name: String, context: ModelContext) async {
        folderBookmark = bookmark
        failedFolderWrite = nil
        let choices = PrivacySettings.journalChoices(defaults: defaults)
        choices[.backupFolderName] = name
        var stale = false
        let folder = try? Self.resolveFolder(bookmark, stale: &stale)
        choices[.backupFolderInApp] = folder.map(Self.isInOwnContainer) ?? false
        folderRevision += 1
        lastFolderHash = nil
        lastFolderBackupDate = nil
        await writeAutomaticBackup(context: context, resealing: false, now: true)
        sendInBackground()
    }

    /// Write the copies that are on now, without waiting out ``minInterval``.
    func backUpNow(context: ModelContext) async {
        // The folder's file may have been taken away by the app or shortcut
        // that carries it on: write it again whatever the record says.
        lastFolderHash = nil
        server.forgetCopy()
        await writeAutomaticBackup(context: context, resealing: false, now: true)
        await server.send()
    }

    /// Whether `folder` lies in Piru's own Documents, which Files shows as
    /// On My iPhone ▸ Piru.
    private nonisolated static func isInOwnContainer(_ folder: URL) -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let own = documents.standardizedFileURL.resolvingSymlinksInPath().path
        let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return path == own || path.hasPrefix(own + "/")
    }

    /// The name Files gives `folder`: Piru's own Documents shows as a folder
    /// named after the app, and the device's own storage root, which lies on
    /// disk as "File Provider Storage", as On My iPhone.
    static func folderName(of folder: URL) -> String {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let resolved = folder.standardizedFileURL.resolvingSymlinksInPath()
        if resolved == documents?.standardizedFileURL.resolvingSymlinksInPath() { return "Piru" }
        #if canImport(UIKit)
            if folder.lastPathComponent == "File Provider Storage" {
                return UIDevice.current.userInterfaceIdiom == .pad
                    ? String(localized: "On My iPad") : String(localized: "On My iPhone")
            }
        #endif
        return folder.lastPathComponent
    }

    /// Stop writing into the backup folder. Its last backup stays there.
    func forgetBackupFolder() {
        failedFolderWrite = nil
        folderBookmark = nil
        PrivacySettings.journalChoices(defaults: defaults).remove(.backupFolderName)
        PrivacySettings.journalChoices(defaults: defaults).remove(.backupFolderInApp)
        folderRevision += 1
        lastFolderHash = nil
        lastFolderBackupDate = nil
    }

    /// Writes `envelope` into the folder `bookmark` names, coordinated with
    /// whichever app provides it. Returns the bookmark made again when the
    /// old one went stale.
    private nonisolated static func writeFolder(
        _ envelope: Data, bookmark: Data, sealed: Bool, leavesEverythingOut: Bool,
    ) throws -> Data? {
        var stale = false
        let folder = try resolveFolder(bookmark, stale: &stale)
        // Piru's own folder in Files needs no grant, and starting one fails there.
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: folder.path) else { throw ManagerError.folderUnreachable }
        let destination = folder.appendingPathComponent(backupFilename)
        let options = isInOwnContainer(folder) ? StoreSeal.writingOptions(sealed: sealed) : [.atomic]
        var coordError: NSError?
        var writeError: any Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { url in
            do { try envelope.write(to: url, options: options) } catch { writeError = error }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
        // A device backup carries Piru's own folder in Files. The write
        // replaced the file and its flag with it.
        if isInOwnContainer(folder) {
            DeviceBackupExclusion.setExcluded(leavesEverythingOut, on: destination)
        }
        return stale ? try? Self.bookmark(for: folder) : nil
    }

    /// The folder `bookmark` names, never asking the user or mounting a volume.
    private nonisolated static func resolveFolder(_ bookmark: Data, stale: inout Bool) throws -> URL {
        do {
            #if os(Android)
                throw ManagerError.folderUnreachable
            #elseif os(macOS)
                return try URL(
                    resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                    relativeTo: nil, bookmarkDataIsStale: &stale,
                )
            #else
                return try URL(
                    resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale,
                )
            #endif
        } catch {
            throw ManagerError.folderUnreachable
        }
    }

    /// The backup file in the folder `bookmark` names when that folder lies in
    /// Piru's own Documents, where device backups reach it.
    private nonisolated static func ownFolderCopy(_ bookmark: Data?) -> URL? {
        var stale = false
        guard let bookmark, let folder = try? resolveFolder(bookmark, stale: &stale), isInOwnContainer(folder)
        else { return nil }
        return folder.appendingPathComponent(backupFilename)
    }

    // MARK: - For a shortcut

    /// The journal sealed as an automatic backup is, for the Back Up Piru
    /// shortcut to hand on: the same file the iCloud and folder copies are.
    /// Refused while the decoy journal shows (a copy of it would replace the
    /// user's own backup wherever the shortcut saves it) or a linked profile
    /// shows, while a journal waits in the sealed backup, and over the
    /// launch's temporary store.
    func sealedBackup(context: ModelContext) async throws -> Data {
        // A shortcut can run before Piru has opened since a device restore:
        // look for a journal waiting in the sealed backup first, or the empty
        // journal here would replace the user's backup wherever it is saved.
        if !lookedForWaitingJournal, !context.container.isLaunchFallback {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        }
        guard reachesSealedBackups, ProfileScope.linkedProfile == nil, pendingRestore == nil, !context.container.isLaunchFallback else {
            throw ManagerError.unavailable
        }
        // The journal is read from what is saved.
        context.saveOrLog("backup for a shortcut")
        let snapshot = try await DataExportImport.captureBackupSnapshot(context: context, directory: directory)
        // As for iCloud Drive: a device with no key yet never makes one while
        // a backup sealed with the key on its way exists.
        return try await Self.seal(snapshot, sealer: sealer, checkingICloud: true)
    }

    // MARK: - The backup key, by hand

    /// The device backup key as text, for the user to keep somewhere of
    /// their own. `nil` while the decoy journal shows, and while a journal
    /// waits for a key this device lacks: making one then would give them
    /// the wrong key to keep.
    func deviceKeyText() async throws -> String? {
        guard reachesSealedBackups, pendingRestore == nil else { return nil }
        return try await offMain { try BackupCrypto.exportDeviceKey() }
    }

    /// Make the key `text` spells this device's backup key.
    ///
    /// While a journal waits in the sealed backup, only the key that opens
    /// it is taken, and the journal comes back. Otherwise the backups this
    /// device keeps are sealed again with the new key.
    func enterDeviceKey(_ text: String, context: ModelContext) async throws {
        guard reachesSealedBackups else { return }
        guard let key = BackupCrypto.parseKeyText(text) else { throw ManagerError.notABackupKey }
        try await Self.installDeviceKey(text, key: key, mustOpen: pendingRestore != nil, sealedFile: localURL)
        if pendingRestore != nil {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        } else {
            await sealAgain(context: context)
        }
    }

    /// Makes `key`, which `text` spells, this device's backup key, off the
    /// main actor. With `mustOpen`, only a key that opens `sealedFile` is taken.
    @concurrent
    private nonisolated static func installDeviceKey(_ text: String, key: Data, mustOpen: Bool, sealedFile: URL?) async throws {
        if mustOpen {
            guard let sealedFile, let envelope = try? boundedContents(of: sealedFile), BackupCrypto.deviceKey(key, opens: envelope)
            else { throw ManagerError.keyDoesNotOpenBackup }
        }
        try BackupCrypto.installDeviceKey(text)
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
            let envelope = try await Self.readBounded(local)
            let plaintext = try await BackupCrypto.decryptOffMain(envelope, passphrase: passphrase)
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
    /// temporary `.piruenc` file URL suitable for a `ShareLink`. The journal
    /// is read, and encoded, sealed (600 000 PBKDF2 rounds) and written, off
    /// the main actor.
    func exportEncrypted(context: ModelContext, passphrase: String) async throws -> URL {
        // The journal is read from what is saved.
        context.saveOrLog("encrypted export")
        let file = try await DataExportImport.captureBackupFile(context: context)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(DataExportImport.exportFilename)
            .appendingPathExtension(Self.fileExtension)
        try await Self.seal(file, passphrase: passphrase, to: url)
        return url
    }

    @concurrent
    private nonisolated static func seal(_ file: PiruFile, passphrase: String, to url: URL) async throws {
        let envelope = try BackupCrypto.encryptWithPassphrase(DataExportImport.encodeJSON(file), passphrase: passphrase)
        try envelope.write(to: url, options: .atomic)
    }

    // MARK: - Restore

    /// Restore from a user-selected `.piruenc` file (e.g. via the document picker).
    @discardableResult
    func restore(
        fromFileAt url: URL, passphrase: String?, strategy: RestoreStrategy, context: ModelContext, turningSyncOff: Bool = false,
    ) async throws -> Bool {
        let data = try await Self.readBounded(url)
        return try await applyRestore(
            envelope: data, passphrase: passphrase, strategy: strategy, context: context, turningSyncOff: turningSyncOff,
        )
    }

    /// Restore from the latest automatic iCloud backup, returning structured counts
    /// or `nil` when cancelled at profile conflict selection.
    func restoreFromICloudWithSummary(
        passphrase: String?, strategy: RestoreStrategy, context: ModelContext, turningSyncOff: Bool = false,
    ) async throws -> ImportSummary? {
        let data = try await iCloudBackupEnvelope()
        let plaintext = try await BackupCrypto.decryptOffMain(data, passphrase: passphrase)
        return try await restoreWithSummary(plaintext: plaintext, strategy: strategy, context: context, turningSyncOff: turningSyncOff)
    }

    /// Restore from the latest automatic iCloud backup, downloading it first if
    /// it's not yet local.
    @discardableResult
    func restoreFromICloud(
        passphrase: String?, strategy: RestoreStrategy, context: ModelContext, turningSyncOff: Bool = false,
    ) async throws -> Bool {
        try await restoreFromICloudWithSummary(
            passphrase: passphrase, strategy: strategy, context: context, turningSyncOff: turningSyncOff,
        ) != nil
    }

    /// The latest automatic iCloud backup as it is sealed, downloaded first if
    /// it's not yet local.
    func iCloudBackupEnvelope() async throws -> Data {
        guard reachesSealedBackups else { throw ManagerError.noBackupFound }
        guard let data = try await offMain({ try Self.readICloud() }) else {
            throw ManagerError.noBackupFound
        }
        return data
    }

    private func applyRestore(
        envelope data: Data, passphrase: String?, strategy: RestoreStrategy, context: ModelContext, turningSyncOff: Bool,
    ) async throws -> Bool {
        // Decrypt off the main actor — passphrase restores run PBKDF2. Crucially
        // this happens *before* any destructive store mutation, so a wrong
        // passphrase or unavailable device key can never wipe data.
        let plaintext = try await BackupCrypto.decryptOffMain(data, passphrase: passphrase)
        return try await restore(plaintext: plaintext, strategy: strategy, context: context, turningSyncOff: turningSyncOff)
    }

    /// Whether a replace would reach the owner's other devices: sync is on
    /// here and the replace rewrites the journal that syncs
    /// (``replacesOwnerJournal(_:strategy:directory:)``). The screen then
    /// offers the replace together with turning sync off. `plaintext` is the
    /// backup about to be restored, when it is at hand. A backup still sealed
    /// counts as made with every profile this device holds, as the automatic
    /// backup is. `syncSwitch` holds the sync switch (``DefaultsKey/syncEnabled``).
    static func replaceReachesOtherDevices(
        of plaintext: Data? = nil, directory: ProfileDirectory = .shared, syncSwitch: UserDefaults = .standard,
    ) -> Bool {
        guard SyncCoordinator.isConfigured, SyncCoordinator.isEnabled(in: syncSwitch) else { return false }
        if plaintext == nil, directory.lens == .real, directory.profiles.count > 1 { return true }
        return replacesOwnerJournal(plaintext, strategy: .replace, directory: directory)
    }

    /// Whether restoring `plaintext` by `strategy` rewrites the owner's real
    /// journal, the one that syncs: a replace with that journal open, or a
    /// replace from a backup made with several profiles, which carries the
    /// owner's journal whichever profile is open.
    static func replacesOwnerJournal(_ plaintext: Data?, strategy: RestoreStrategy, directory: ProfileDirectory) -> Bool {
        guard strategy == .replace, directory.lens == .real else { return false }
        return directory.activeProfile.isOwner || plaintext.flatMap { DataExportImport.profilesSection(in: $0) } != nil
    }

    /// Restores a decrypted backup payload by `strategy`, first asking the
    /// user about any profile it would change or that came from another
    /// device's owner (``ProfileRestoreRequest``). `false` when they cancel,
    /// with nothing restored.
    ///
    /// A replace with `turningSyncOff` first turns sync off on this device,
    /// as turning the switch off does, so the other devices keep the journal they
    /// have; the copy set aside before a restore is taken as for any replace.
    /// Sync stays off when the restore then fails: the journal may be partly
    /// replaced, and off keeps what is in it on this device. `syncSwitch`
    /// holds the sync switch (``DefaultsKey/syncEnabled``).
    @discardableResult
    func restore(
        plaintext: Data, strategy: RestoreStrategy, context: ModelContext, directory: ProfileDirectory = .shared,
        turningSyncOff: Bool = false, syncSwitch: UserDefaults = .standard,
    ) async throws -> Bool {
        try await restoreWithSummary(
            plaintext: plaintext, strategy: strategy, context: context, directory: directory, turningSyncOff: turningSyncOff,
            syncSwitch: syncSwitch,
        ) != nil
    }

    /// Restores a decrypted backup payload by `strategy` and returns structured
    /// import counts, or `nil` when cancelled at profile-conflict selection.
    func restoreWithSummary(
        plaintext: Data, strategy: RestoreStrategy, context: ModelContext, directory: ProfileDirectory = .shared,
        turningSyncOff: Bool = false, syncSwitch: UserDefaults = .standard,
    ) async throws -> ImportSummary? {
        let conflicts = profileConflicts(in: plaintext, directory: directory)
        var choices: [UUID: ProfileRestoreChoice] = [:]
        if !conflicts.isEmpty {
            guard let chosen = await ProfileRestoreRequest.shared.ask(conflicts) else { return nil }
            choices = chosen
        }
        let replacingOwnerReal = Self.replacesOwnerJournal(plaintext, strategy: strategy, directory: directory)
        if replacingOwnerReal, turningSyncOff,
           Self.replaceReachesOtherDevices(of: plaintext, directory: directory, syncSwitch: syncSwitch) {
            // A file that cannot import leaves sync on.
            try DataExportImport.validate(plaintext)
            syncSwitch[.syncOffWithOtherDevices] = true
            syncSwitch[.syncEnabled] = false
            await SyncCoordinator.shared.applySwitch()
        }
        if replacingOwnerReal {
            await SyncCoordinator.shared.prepareForReplacement(.replace)
        }
        let summary: ImportSummary
        do {
            summary = try apply(plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices)
        } catch {
            if replacingOwnerReal {
                await SyncCoordinator.shared.resume()
            }
            throw error
        }
        if replacingOwnerReal {
            await SyncCoordinator.shared.resume()
        }
        return summary
    }

    /// Imports a decrypted backup payload by `strategy`. A backup made with one
    /// profile restores into the open journal (`context`); one made with
    /// several brings every profile back, settled by `choices`
    /// (``applyProfiles(_:plaintext:strategy:context:directory:choices:)``).
    @discardableResult
    func apply(
        plaintext: Data,
        strategy: RestoreStrategy,
        context: ModelContext,
        directory: ProfileDirectory = .shared,
        choices: [UUID: ProfileRestoreChoice] = [:],
    ) throws -> ImportSummary {
        let summary: ImportSummary = if let section = DataExportImport.profilesSection(in: plaintext) {
            try applyProfiles(
                section, plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices,
            )
        } else {
            try apply(journal: plaintext, strategy: strategy, context: context, customStore: .shared)
        }
        Logger.backupManager.notice("Restore (\(String(describing: strategy), privacy: .public)) completed.")
        return summary
    }

    /// One journal's restore into `context`, whose store is the scoped
    /// profile's (``ProfileScope``).
    @discardableResult
    func apply(
        journal plaintext: Data, strategy: RestoreStrategy, context: ModelContext, customStore: CustomSubstanceStore,
    ) throws -> ImportSummary {
        switch strategy {
        case .merge:
            return try DataExportImport.importJSON(data: plaintext, context: context, customStore: customStore)
        case .replace:
            // Decode the whole payload before the wipe: a file that cannot
            // import must leave the journal as it was.
            try DataExportImport.validate(plaintext)
            // Never wipe without a recoverable copy first.
            StoreRecovery.snapshotStore(reason: "prerestore")
            // Only the owner's real journal syncs: secondary profiles and the decoy never touch
            // the real journal's sync state.
            let directory = ProfileDirectory.shared
            if directory.lens == .real, ProfileScope.currentID == directory.owner.id {
                SyncCoordinator.journalWillBeReplaced(.replace)
            }
            try DataExportImport.deleteAll(context: context)
            // The custom-substance cache still lists the deleted rows until it
            // reloads, and the importer skips any custom it already lists.
            customStore.resetAfterDeletion()
            return try DataExportImport.importJSON(data: plaintext, context: context, customStore: customStore, mode: .replace)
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
        try await Self.files.removeICloudCopy()
        lastBackupDate = nil
        lastBackupHash = nil
    }

    /// Disable the iCloud Drive copy and remove the sealed backups Piru
    /// keeps: the iCloud file, the one in Documents, and a backup folder's
    /// copy that lies in Piru's own Documents. Delete Everything ends here.
    /// The backup folder and the server are forgotten; a copy outside Piru
    /// stays, as an exported file does.
    ///
    /// Returns why each removal that failed did: the copy it left is one the
    /// user takes for deleted.
    @discardableResult
    func disableAndRemoveBackup() async -> [String] {
        let wroteICloud = lastBackupDate != nil || lastBackupHash != nil
        autoICloudEnabled = false
        lastBackupDate = nil
        let bookmark = folderBookmark
        forgetBackupFolder()
        server.forget()
        guard reachesSealedBackups else { return [] }
        lastBackupHash = nil
        lastLocalBackupDate = nil
        lastLocalHash = nil
        lastLocalKeyIdentity = nil
        lastLocalRunSucceeded = false
        pendingRestore = nil
        let failures = await Self.files.removeAll(local: localURL, folderBookmark: bookmark, wroteICloud: wroteICloud)
        for failure in failures {
            Logger.backupManager.error("Removing a sealed backup failed: \(failure, privacy: .public)")
        }
        refreshDeviceBackupExclusion()
        return failures
    }

    // MARK: - iCloud file IO (off the main actor)

    private nonisolated static func deleteICloudFile() throws {
        let src = try iCloudDocumentsURL().appendingPathComponent(backupFilename)
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var deleteError: any Error?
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
        var writeError: any Error?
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
        var readError: any Error?
        coordinator.coordinate(readingItemAt: src, options: [], error: &coordError) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            do { result = try boundedContents(of: url) } catch { readError = error }
        }
        if let coordError { throw coordError }
        if let readError { throw readError }
        return result
    }

    // MARK: - Helpers

    /// A file read into memory only if it's within the envelope size ceiling,
    /// so a hostile or corrupt `.piruenc` can't exhaust memory before parsing.
    private nonisolated static func boundedContents(of url: URL) throws -> Data {
        try BoundedFileRead.contents(of: url, atMost: BackupCrypto.maxEnvelopeBytes, tooLarge: ManagerError.fileTooLarge)
    }

    /// ``boundedContents(of:)`` off the caller's actor.
    @concurrent
    private nonisolated static func readBounded(_ url: URL) async throws -> Data {
        try boundedContents(of: url)
    }
}

// MARK: - The sealed copies' files

private extension BackupManager {
    /// Writes and removes the sealed copies' files, one operation at a time
    /// and off the main actor. A coordinated iCloud Drive or folder write can
    /// wait seconds on the app that provides the file; an operation behind it
    /// waits without holding a thread.
    ///
    /// ``epoch`` moves with every removal, and a write started before it moved
    /// writes nothing: a backup sealed while Delete Everything ran never
    /// brings back a copy it removed.
    actor Files {
        /// The copies one write puts the envelope in.
        nonisolated struct Copies: Sendable {
            /// The sealed file in Documents, when it is written.
            var local: URL?
            var localOptions: Data.WritingOptions
            var iCloud: Bool
            var folder: Folder?
        }

        /// The backup folder a write goes into, and how.
        nonisolated struct Folder: Sendable {
            var bookmark: Data
            var sealed: Bool
            var leavesEverythingOut: Bool
        }

        private(set) var epoch = 0

        /// Writes `envelope` to `copies`, or throws `CancellationError` when a
        /// removal moved ``epoch`` from `expected`.
        func write(_ envelope: Data, epoch expected: Int, to copies: Copies) throws -> FolderWrite? {
            guard epoch == expected else { throw CancellationError() }
            if let local = copies.local { try envelope.write(to: local, options: copies.localOptions) }
            if copies.iCloud { try BackupManager.writeICloud(envelope) }
            // The folder is the user's: one that cannot be reached costs only
            // its own copy, never the others'.
            guard let folder = copies.folder else { return nil }
            return FolderWrite(result: Result {
                try BackupManager.writeFolder(
                    envelope, bookmark: folder.bookmark, sealed: folder.sealed, leavesEverythingOut: folder.leavesEverythingOut,
                )
            })
        }

        func removeSealedFile(_ local: URL?) {
            epoch += 1
            if let local { try? FileManager.default.removeItem(at: local) }
        }

        func removeICloudCopy() throws {
            try BackupManager.deleteICloudFile()
        }

        /// Removes the iCloud Drive copy, the sealed file in Documents and the
        /// backup folder's copy when that folder lies in Piru's own Documents.
        /// Returns why each removal that failed did. iCloud Drive out of reach
        /// counts as a failure only when this device wrote a copy there
        /// (`wroteICloud`).
        func removeAll(local: URL?, folderBookmark: Data?, wroteICloud: Bool) -> [String] {
            epoch += 1
            var failures: [String] = []
            if wroteICloud || (try? BackupManager.iCloudDocumentsURL()) != nil {
                do { try BackupManager.deleteICloudFile() } catch { failures.append(error.localizedDescription) }
            }
            for copy in [local, BackupManager.ownFolderCopy(folderBookmark)].compactMap(\.self)
                where FileManager.default.fileExists(atPath: copy.path) {
                do { try FileManager.default.removeItem(at: copy) } catch { failures.append(error.localizedDescription) }
            }
            return failures
        }
    }
}
