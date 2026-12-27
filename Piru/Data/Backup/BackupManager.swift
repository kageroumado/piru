import Foundation
import os
import SwiftData

/// Orchestrates Piru's backup paths on top of ``BackupCrypto``, the
/// existing ``DataExportImport`` (PsyLog JSON) and ``BackupRestore``:
///
/// - **Automatic backup**: on each backgrounding every profile's journal is
///   exported and sealed with the automatic key (the device's iCloud-Keychain
///   key, or a passphrase-derived one). Every place it goes is opt-in, and
///   each keeps its own record:
///   - **Device Backup ▸ Encrypted Journal** writes it into the app's own
///     Documents (``LocalBackupCopy``), where any device backup carries it,
///     and takes the journal itself out of those backups (``DeviceBackups``).
///     **Nothing** takes every journal out of them and writes no copy there.
///   - **Encrypted in iCloud Drive** writes it to the app's iCloud Drive
///     container (``ICloudBackupCopy``).
///   - **Encrypted in a Folder** writes it into a folder the user picked
///     (``FolderBackupCopy``).
///   - **Encrypted on Your Server** uploads it to a WebDAV server the user
///     named (``ServerBackup``), after the other copies are written.
/// - **Manual encrypted export**: the user picks a passphrase; the export is
///   sealed with a passphrase-derived key and handed to the share sheet.
@Observable
@MainActor
final class BackupManager {
    static let shared = BackupManager()

    nonisolated static let backupFilename = "Piru-Backup.piruenc"
    /// File extension for manual exports; also the iCloud backup's suffix.
    nonisolated static let fileExtension = "piruenc"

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

    enum PendingRestore: String, Equatable, Sendable {
        /// iCloud Keychain has not delivered the key to this device yet.
        case waitingForKey
        case needsPassphrase
        /// The file could not be read or imported, a damaged file or one from
        /// a newer Piru, say. Each launch tries it again.
        case importFailed
    }

    /// Every write and removal of the sealed copies' files.
    private nonisolated static let files = Files()

    private let defaults: UserDefaults
    private let directoryOverride: ProfileDirectory?
    private let sealer: AutomaticSealer
    /// Coalesce rapid foreground/background transitions.
    private let minInterval: TimeInterval

    /// The sealed file in the app's own Documents.
    private let local: LocalBackupCopy
    /// The copy in iCloud Drive.
    let iCloud: ICloudBackupCopy
    /// The copy in the folder the user picked.
    let folder: FolderBackupCopy
    /// The copy on the user's own server.
    let server: ServerBackup
    /// What backups of this device carry of Piru.
    let deviceBackups: DeviceBackups

    private(set) var status: Status = .idle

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
        let local = LocalBackupCopy(defaults: defaults, url: localBackup)
        let folder = FolderBackupCopy(defaults: defaults)
        self.defaults = defaults
        directoryOverride = directory
        self.sealer = sealer
        self.minInterval = minInterval
        self.local = local
        iCloud = ICloudBackupCopy(defaults: defaults)
        self.folder = folder
        self.server = server ?? ServerBackup(defaults: defaults)
        deviceBackups = DeviceBackups(
            defaults: defaults, directory: directory, local: local, folder: folder, appFolders: appFolders, sealer: sealer,
        )
        waitingRestore = defaults[.backupLocalPendingRestore]
    }

    private var directory: ProfileDirectory {
        directoryOverride ?? .shared
    }

    /// Read the opt-in and a waiting journal again: what ``init`` read came
    /// from files that could not be read yet
    /// (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reloadAfterLockedLaunch() {
        deviceBackups.reload()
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

    /// A copy of the journal lives off this device: in iCloud Drive, on the
    /// user's server, or in a backup folder outside Piru's own Documents (a copy there is lost with
    /// the device).
    var journalHasCopyOffDevice: Bool {
        let folderOffDevice = folder.isOffDevice
        return iCloud.isWanted || folderOffDevice || server.server != nil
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

    /// ``runAutomaticBackup(context:beforeSending:)``. `resealing` writes every copy again
    /// whatever its state: the key just changed. `now` skips only
    /// ``minInterval``: a copy was just asked for.
    ///
    /// Every run, a skipped one too, ends with the exclusion pass, and waits
    /// for it: a journal changed since its sealed copy goes back into device
    /// backups before the app can be suspended. The server's copy is left
    /// queued (``ServerBackup/send()``).
    private func writeAutomaticBackup(context: ModelContext, resealing: Bool, now: Bool = false) async {
        await writeCopies(context: context, resealing: resealing, now: now)
        deviceBackups.refreshExclusion()
        await deviceBackups.exclusionSettled()
    }

    private func writeCopies(context: ModelContext, resealing: Bool, now: Bool) async {
        // The sealed file from before the decoy journal showed stays as it
        // is: writing one now would replace it with the decoy. And a backup
        // of the launch's temporary store would replace the last backup of
        // the real journal with an empty one, and one made while a linked
        // profile shows would replace it with someone else's journal.
        guard reachesSealedBackups, ProfileScope.linkedProfile == nil, !context.container.isLaunchFallback else { return }
        let bookmark = folder.bookmark
        var targets = CopyTargets(
            local: deviceBackups.keepsJournalOut, iCloud: iCloud.isWanted, folder: folder.isWanted(now: resealing || now),
            server: server.isWanted(now: resealing || now),
        )
        let sealsFolderCopy = folder.sealsOwnCopy
        let leavesEverythingOut = deviceBackups.choice == .nothing
        guard !targets.isEmpty else { return }
        // Never write over a journal that waits in the sealed backup: after
        // a device restore the file is the only copy until its key arrives,
        // and the journal here is empty.
        if !lookedForWaitingJournal {
            await restoreAfterDeviceRestoreIfNeeded(container: context.container)
        }
        guard pendingRestore == nil else { return }
        if case .running = status { return }
        guard let localURL = local.url else { return }
        if !resealing, !now, let lastWrite = earliestWrite(targets), Date().timeIntervalSince(lastWrite) < minInterval { return }
        // The journal is read from what is saved.
        context.saveOrLog("automatic backup")
        // The copies hold every change saved before this moment. One saved
        // while they are sealed is newer than they are, so the next run takes
        // it, and device backups keep the journal until then.
        let read = Date()
        if !resealing, copiesAreCurrent(targets) { return }

        status = .running
        do {
            // Read before the journal is: a removal while it is read leaves
            // that journal unwritten.
            let epoch = await Self.files.epoch
            // The revision leaves out the export's own time, so a journal
            // that has not changed matches the copy and is not sealed again.
            let snapshot = try await DataExportImport.captureBackupSnapshot(context: context, directory: directory, forSealedBackup: true)
            let hash = snapshot.revision
            // A device restore under Nothing with Keep Settings brings back
            // the settings and no journal, while iCloud Drive, the backup
            // folder and the server hold the journal that was lost: a run of its own accord
            // never replaces a copy written before with an empty journal.
            // Back Up Now does.
            let keepsCopies = !resealing && !now && leavesEverythingOut && deviceBackups.keepsSettings
                && snapshot.holdsNoEntries
            if keepsCopies {
                if iCloud.lastBackupDate != nil { targets.iCloud = false }
                if folder.lastBackupDate != nil { targets.folder = false }
                if server.lastBackupDate != nil { targets.server = false }
            }
            let localCurrent = !targets.local || local.holds(hash)
            let cloudCurrent = !targets.iCloud || iCloud.holds(hash)
            let folderCurrent = !targets.folder || folder.holds(hash)
            let serverCurrent = !targets.server || server.holds(hash)
            if localCurrent, cloudCurrent, folderCurrent, serverCurrent {
                confirmCurrent(targets, read: read)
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
                local: localCurrent ? nil : localURL, localOptions: localOptions, iCloud: !cloudCurrent,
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
            recordWrite(
                targets, hash: hash, read: read, keyIdentity: keyIdentity, folderOutcome: folderOutcome,
                bookmark: bookmark, serverCurrent: serverCurrent, envelope: envelope,
            )
            status = .success(Date())
            Logger.backupManager.notice("Automatic backup sealed (\(envelope.count, privacy: .public) bytes).")
        } catch {
            if targets.local { local.runFailed() }
            Logger.backupManager.error("Automatic backup failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    /// Which copies one automatic run writes.
    private struct CopyTargets {
        var local: Bool
        var iCloud: Bool
        var folder: Bool
        var server: Bool

        var isEmpty: Bool {
            !(local || iCloud || folder || server)
        }
    }

    /// Nothing changed, nothing to write: the copies hold the journal as it was
    /// read at `read`, though its files were written to.
    private func confirmCurrent(_ targets: CopyTargets, read: Date) {
        if targets.local { local.confirm(readAt: read) }
        if targets.iCloud { iCloud.confirm(readAt: read) }
        if targets.folder { folder.confirm(readAt: read) }
        if targets.server { server.confirm(readAt: read) }
    }

    /// Records what one sealed write left in each copy of `targets`: the
    /// journal read at `read`, whose revision is `hash`.
    private func recordWrite(
        _ targets: CopyTargets, hash: String, read: Date, keyIdentity: String?, folderOutcome: BackupCopyIO.FolderWrite?,
        bookmark: Data?, serverCurrent: Bool, envelope: Data,
    ) {
        if targets.local { local.record(revision: hash, readAt: read, keyIdentity: keyIdentity) }
        if targets.iCloud { iCloud.record(revision: hash, readAt: read) }
        if targets.folder { folder.record(folderOutcome, revision: hash, readAt: read, writtenTo: bookmark) }
        if targets.server {
            if serverCurrent {
                server.confirm(readAt: read)
            } else {
                server.queue(ServerBackup.Copy(envelope: envelope, revision: hash, read: read))
            }
        }
    }

    /// `snapshot` sealed with the automatic key and written to `copies`,
    /// unless a removal moved the files' epoch since `epoch` was read.
    @concurrent
    private nonisolated static func sealAndWrite(
        _ snapshot: BackupSnapshot, sealer: AutomaticSealer, epoch: Int, copies: Files.Copies,
    ) async throws -> (envelope: Data, keyIdentity: String?, folder: BackupCopyIO.FolderWrite?) {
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
        if checkingICloud, sealer.identity() == nil, await ICloudBackupCopy.backupExists() {
            throw BackupCrypto.BackupError.deviceKeyUnavailable
        }
        return try sealer.seal(snapshot.plaintext())
    }

    /// The oldest of the times the copies in `targets` were last written,
    /// `nil` when one of them never was.
    private func earliestWrite(_ targets: CopyTargets) -> Date? {
        var dates: [Date?] = []
        if targets.local { dates.append(local.copyTaken) }
        if targets.iCloud { dates.append(iCloud.lastBackupDate) }
        if targets.folder { dates.append(folder.lastAttempt) }
        if targets.server { dates.append(server.lastAttempt) }
        guard !dates.contains(nil) else { return nil }
        return dates.compactMap(\.self).min()
    }

    /// Whether every copy in `targets` holds the journal as read after the
    /// last change to any journal file, so the export can be skipped
    /// altogether: gathering a long journal costs far more than these few
    /// `stat` calls.
    private func copiesAreCurrent(_ targets: CopyTargets) -> Bool {
        var written = Date.distantFuture
        if targets.local {
            guard let date = local.currentThrough else { return false }
            written = date
        }
        if targets.iCloud {
            guard let date = iCloud.currentThrough else { return false }
            written = min(written, date)
        }
        if targets.folder {
            guard let date = folder.currentThrough else { return false }
            written = min(written, date)
        }
        if targets.server {
            guard let date = server.currentThrough else { return false }
            written = min(written, date)
        }
        return !DeviceBackupExclusion.changed(
            after: written, storeFileNames: directory.backedUpStoreFileNames, container: directory.containerURL,
        )
    }

    // MARK: - Device backups

    /// Change what backups of this device carry of Piru, as one choice of four.
    func setDeviceBackupContents(_ contents: DeviceBackups.Contents, context: ModelContext) async {
        guard reachesSealedBackups, pendingRestore == nil, !deviceBackups.isChangingChoice else { return }
        switch contents {
        case .nothing, .settingsOnly:
            // The settings' place is decided before the journal leaves, so one pass sets every flag.
            deviceBackups.setKeepsSettings(contents == .settingsOnly)
            await setDeviceBackupChoice(.nothing, context: context)
        case .encryptedJournal:
            await setDeviceBackupChoice(.encryptedBackup, context: context)
        case .journal:
            await setDeviceBackupChoice(.journal, context: context)
        }
    }

    /// Change what backups of this device carry of Piru.
    ///
    /// - ``DeviceBackups/Choice/encryptedBackup``: the sealed backup is written
    ///   now, and the journal leaves device backups once that copy can
    ///   restore it.
    /// - ``DeviceBackups/Choice/journal``: the journal goes back into device
    ///   backups first, and only then is the sealed file removed.
    /// - ``DeviceBackups/Choice/nothing``: every journal leaves device backups
    ///   at once, then the sealed file is removed.
    func setDeviceBackupChoice(_ choice: DeviceBackups.Choice, context: ModelContext) async {
        guard reachesSealedBackups, pendingRestore == nil, !deviceBackups.isChangingChoice, choice != deviceBackups.choice
        else { return }
        deviceBackups.beginChange(to: choice)
        defer { deviceBackups.endChange() }
        if choice == .encryptedBackup {
            await writeAutomaticBackup(context: context, resealing: true)
            sendInBackground()
        } else {
            deviceBackups.refreshExclusion()
        }
        await deviceBackups.exclusionSettled()
        // Only the choice in force now removes the sealed file.
        guard choice != .encryptedBackup, deviceBackups.choice == choice else { return }
        local.forget()
        // A backup folder that is Piru's own in Files holds its copy at this
        // very path: the next run writes it there again.
        folder.forgetCopy()
        await Self.files.removeSealedFile(local.url)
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
        local.forgetCopy()
        iCloud.forgetCopy()
        folder.forgetCopy()
        server.forgetCopy()
        await writeAutomaticBackup(context: context, resealing: true)
        sendInBackground()
    }

    /// A change of key or of what device backups carry is done once this
    /// device's copies are: the screen making it does not wait for the network.
    private func sendInBackground() {
        Task(name: "Send the backup to the server") { await server.send() }
    }

    // MARK: - Backup folder

    /// Write every automatic backup into `folder` too from now on, and write
    /// one there now. `bookmark` is ``FolderBackupCopy/bookmark(for:)``'s.
    func setBackupFolder(bookmark: Data, name: String, context: ModelContext) async {
        folder.use(bookmark: bookmark, name: name)
        await writeAutomaticBackup(context: context, resealing: false, now: true)
        sendInBackground()
    }

    /// Write the copies that are on now, without waiting out ``minInterval``.
    func backUpNow(context: ModelContext) async {
        // The folder's file may have been taken away by the app or shortcut
        // that carries it on: write it again whatever the record says.
        folder.forgetCopy()
        server.forgetCopy()
        await writeAutomaticBackup(context: context, resealing: false, now: true)
        await server.send()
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
        let snapshot = try await DataExportImport.captureBackupSnapshot(context: context, directory: directory, forSealedBackup: true)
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
        try await Self.installDeviceKey(text, key: key, mustOpen: pendingRestore != nil, sealedFile: local.url)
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
            guard let sealedFile, let envelope = try? BackupCopyIO.boundedContents(of: sealedFile), BackupCrypto.deviceKey(key, opens: envelope)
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
        guard local.lastBackupDate != nil, let url = local.url, FileManager.default.fileExists(atPath: url.path) else {
            pendingRestore = nil
            return
        }
        let ownerStore = directory.containerURL.appendingPathComponent(StoreRecovery.activeStoreName)
        guard pendingRestore != nil || StoreRecovery.launchUserDataCount(at: ownerStore) == 0 else { return }
        do {
            let envelope = try await BackupCopyIO.readBounded(url)
            let (plaintext, ownKey) = try await BackupCrypto.openOffMain(envelope, passphrase: passphrase)
            try BackupRestore.apply(
                plaintext: plaintext, strategy: .merge, context: container.mainContext, directory: directory,
                sealedWithOwnKey: ownKey,
            )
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
        let file = try await DataExportImport.captureBackupFile(context: context, forSealedBackup: true)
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

    // MARK: - Restore from a copy

    /// Restore from a user-selected `.piruenc` file (e.g. via the document picker).
    @discardableResult
    func restore(
        fromFileAt url: URL, passphrase: String?, strategy: BackupRestore.Strategy, context: ModelContext,
        turningSyncOff: Bool = false,
    ) async throws -> Bool {
        let data = try await BackupCopyIO.readBounded(url)
        // Decrypt off the main actor — passphrase restores run PBKDF2. Crucially
        // this happens *before* any destructive store mutation, so a wrong
        // passphrase or unavailable device key can never wipe data.
        let (plaintext, ownKey) = try await BackupCrypto.openOffMain(data, passphrase: passphrase)
        return try await BackupRestore.restore(
            plaintext: plaintext, strategy: strategy, context: context, turningSyncOff: turningSyncOff, sealedWithOwnKey: ownKey,
        )
    }

    /// Restore from the latest automatic iCloud backup, returning structured counts
    /// or `nil` when cancelled at profile conflict selection.
    func restoreFromICloudWithSummary(
        passphrase: String?, strategy: BackupRestore.Strategy, context: ModelContext, turningSyncOff: Bool = false,
    ) async throws -> ImportSummary? {
        let data = try await iCloudBackupEnvelope()
        let (plaintext, ownKey) = try await BackupCrypto.openOffMain(data, passphrase: passphrase)
        return try await BackupRestore.restoreWithSummary(
            plaintext: plaintext, strategy: strategy, context: context, turningSyncOff: turningSyncOff, sealedWithOwnKey: ownKey,
        )
    }

    /// Restore from the latest automatic iCloud backup, downloading it first if
    /// it's not yet local.
    @discardableResult
    func restoreFromICloud(
        passphrase: String?, strategy: BackupRestore.Strategy, context: ModelContext, turningSyncOff: Bool = false,
    ) async throws -> Bool {
        try await restoreFromICloudWithSummary(
            passphrase: passphrase, strategy: strategy, context: context, turningSyncOff: turningSyncOff,
        ) != nil
    }

    /// The latest automatic iCloud backup as it is sealed, downloaded first if
    /// it's not yet local.
    func iCloudBackupEnvelope() async throws -> Data {
        guard reachesSealedBackups else { throw ManagerError.noBackupFound }
        guard let data = try await offMain({ try BackupCopyIO.readICloud() }) else {
            throw ManagerError.noBackupFound
        }
        return data
    }

    // MARK: - Removing the copies

    /// Remove the iCloud backup file and reset tracking state.
    func removeICloudBackup() async throws {
        guard reachesSealedBackups else { return }
        try await Self.files.removeICloudCopy()
        iCloud.lastBackupDate = nil
        iCloud.forgetCopy()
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
        let wroteICloud = iCloud.wroteCopy
        iCloud.isEnabled = false
        iCloud.lastBackupDate = nil
        let bookmark = folder.bookmark
        folder.forget()
        server.forget()
        guard reachesSealedBackups else { return [] }
        iCloud.forgetCopy()
        local.forget()
        pendingRestore = nil
        let failures = await Self.files.removeAll(local: local.url, folderBookmark: bookmark, wroteICloud: wroteICloud)
        for failure in failures {
            Logger.backupManager.error("Removing a sealed backup failed: \(failure, privacy: .public)")
        }
        deviceBackups.refreshExclusion()
        return failures
    }
}
