import Foundation
import os
import SkipBridge
import SwiftData
import SwiftUI

/// Runs Android's automatic backup, sealed once for the folder and the user's server
/// (``ServerBackup``), and holds the folder's grant, its name, and the passphrase every backup is
/// sealed with.
///
/// The folder and what screens say of it are kept per journal, as the server's are: while the
/// decoy journal shows, a folder picked there is the decoy's, and nothing is written into it.
@Observable
@MainActor
final class FolderBackupManager {
    static let shared = FolderBackupManager()

    /// A folder Piru holds a persisted grant on.
    struct Folder: Equatable {
        /// The tree URI the picker returned.
        let uri: String
        let name: String
    }

    nonisolated static let filename = BackupManager.backupFilename

    private static let folderURIKey = "backup.folder.uri"
    private static let folderNameKey = "backup.folder.name"
    private static let lastDateKey = "backup.folder.lastSuccessDate"
    private static let writtenRevisionKey = "backup.folder.writtenRevision"
    /// Coalesces rapid foreground/background transitions.
    private static let minInterval: TimeInterval = 30

    private let defaults = UserDefaults.androidAppGroup ?? .standard
    private let revisionGate = BackupRevisionGate(
        defaults: UserDefaults.androidAppGroup ?? .standard,
        key: FolderBackupManager.writtenRevisionKey,
    )

    /// Moves whenever a value kept in the defaults changes, so views reading one update.
    private var revision = 0
    private(set) var status: BackupManager.Status = .idle
    /// Why the last run read or sealed no journal, which leaves every copy as it was.
    private(set) var sealFailure: String?

    private init() {}

    private static var showsRealLens: Bool {
        PrivacySettings.lens() == .real
    }

    private var choices: any ChoiceStore {
        PrivacySettings.journalChoices()
    }

    /// The folder backups go into, `nil` while folder backup is off.
    var folder: Folder? {
        _ = revision
        guard let uri = choices.string(forKey: Self.folderURIKey) else { return nil }
        return Folder(uri: uri, name: choices.string(forKey: Self.folderNameKey) ?? uri)
    }

    var lastBackupDate: Date? {
        _ = revision
        let time = choices.double(forKey: Self.lastDateKey)
        return time > 0 ? Date(timeIntervalSince1970: time) : nil
    }

    /// Whether Piru still holds its grant on the folder.
    var folderAccessible: Bool {
        folder.map { AndroidBackupFolder.isAccessible($0.uri) } ?? false
    }

    private var passphrase: String? {
        Self.showsRealLens ? FolderBackupPassphrase.load() : nil
    }

    /// A folder or server set up now asks for a passphrase first. The decoy journal asks as a new
    /// journal would, and keeps none.
    var needsPassphrase: Bool {
        Self.showsRealLens ? passphrase == nil : folder == nil && BackupManager.shared.server.server == nil
    }

    /// Why the last run left the folder without a new backup.
    var failure: String? {
        if Self.showsRealLens, case let .failed(message) = status { message } else { nil }
    }

    // MARK: - Configuration

    /// Backs up into `folder` from now on, sealed with `passphrase` (`nil` keeps the one set), and
    /// writes the first backup there at once. A previous folder's grant is given up.
    func enable(folder: Folder, passphrase: String?, context: ModelContext) async {
        if let passphrase {
            do {
                try setPassphrase(passphrase)
            } catch {
                status = .failed(error.localizedDescription)
                return
            }
        }
        let previous = self.folder
        choices.set(folder.uri, forKey: Self.folderURIKey)
        choices.set(folder.name, forKey: Self.folderNameKey)
        forgetRecord()
        if let previous { giveUp(previous) }
        await run(context: context, force: true)
    }

    /// Stops backing up. The backup file stays in the folder.
    func disable() {
        let previous = folder
        choices.removeObject(forKey: Self.folderURIKey)
        choices.removeObject(forKey: Self.folderNameKey)
        forgetRecord()
        if let previous { giveUp(previous) }
        destinationTurnedOff()
        if Self.showsRealLens { status = .idle }
    }

    /// Gives up the grant on `folder`, unless a journal backs up into it: the real and the decoy
    /// journal may have picked the same one, and Android grants a folder once.
    func giveUp(_ folder: Folder) {
        guard folder.uri != self.folder?.uri, folder.uri != defaults.string(forKey: Self.folderURIKey) else { return }
        AndroidBackupFolder.release(folder.uri)
    }

    private func forgetRecord() {
        choices.removeObject(forKey: Self.lastDateKey)
        if Self.showsRealLens { revisionGate.reset() }
        revision += 1
    }

    /// Seals every backup with `passphrase` from now on, the server's next one too.
    func setPassphrase(_ passphrase: String) throws {
        guard Self.showsRealLens, passphrase != self.passphrase else { return }
        try FolderBackupPassphrase.save(passphrase)
        BackupManager.shared.server.forgetCopy()
    }

    /// Forgets the passphrase once neither the folder nor the server is backed up to.
    func destinationTurnedOff() {
        guard Self.showsRealLens, folder == nil, BackupManager.shared.server.server == nil else { return }
        FolderBackupPassphrase.remove()
    }

    // MARK: - Backup

    /// Capture → seal with the passphrase → write into the folder and upload to the server.
    /// A copy is left alone when it holds the captured revision or was written within
    /// ``minInterval``; `force` skips the interval, and uploads whatever the server holds.
    ///
    /// `beforeSending` runs once the folder's copy is written, before the upload, which can take
    /// as long as the network does.
    ///
    /// The main actor saves pending edits and reads custom substances and settings; the model
    /// graph is gathered on a background context, and encoding, hashing, key derivation and
    /// the provider's IO run off the main actor. With several profiles the main actor gathers
    /// every journal.
    func run(context: ModelContext, force: Bool = false, beforeSending: () async -> Void = {}) async {
        await writeCopies(context: context, force: force)
        await beforeSending()
        await BackupManager.shared.server.send()
    }

    private func writeCopies(context: ModelContext, force: Bool) async {
        guard let passphrase, Self.showsOwnJournal(context), status != .running else { return }
        let server = BackupManager.shared.server
        if force { server.forgetCopy() }
        let folder = force || Self.hasRested(since: lastBackupDate) ? folder : nil
        let wantsServer = server.isWanted(now: force) && (force || Self.hasRested(since: server.lastAttempt))
        guard folder != nil || wantsServer else { return }

        status = .running
        sealFailure = nil
        if context.hasChanges {
            do {
                try context.save()
            } catch {
                Logger.backupManager.error("Backup could not save pending edits: \(error.localizedDescription, privacy: .public)")
            }
        }
        // The server's copy holds every change saved before this moment.
        let read = Date()
        do {
            let snapshot = try await Self.capture(container: context.container)
            let folderIsCurrent = folder == nil || snapshot.revision == revisionGate.writtenRevision
            let serverIsCurrent = !wantsServer || server.holds(snapshot.revision)
            if wantsServer, serverIsCurrent { server.confirm(readAt: read) }
            guard !folderIsCurrent || !serverIsCurrent else {
                status = .idle
                return
            }
            let envelope = try await Self.seal(snapshot, passphrase: passphrase)
            if !serverIsCurrent {
                server.queue(ServerBackup.Copy(envelope: envelope, revision: snapshot.revision, read: read))
            }
            if let folder, !folderIsCurrent {
                await write(envelope, of: snapshot, to: folder)
            } else {
                status = .idle
            }
        } catch {
            Logger.backupManager.error("Backup failed: \(error.localizedDescription, privacy: .public)")
            sealFailure = error.localizedDescription
            status = .failed(error.localizedDescription)
        }
    }

    private static func hasRested(since last: Date?) -> Bool {
        last.map { Date().timeIntervalSince($0) >= minInterval } ?? true
    }

    /// Writes the sealed `snapshot` into `folder`. A failure stays the folder's own: the server's
    /// copy is already queued.
    private func write(_ envelope: Data, of snapshot: BackupSnapshot, to folder: Folder) async {
        do {
            _ = try await revisionGate.run {
                snapshot
            } write: { _ in
                try await Self.write(envelope, tree: folder.uri)
                // Turned off or moved to another folder while this one was being written.
                guard self.folder == folder else { throw CancellationError() }
            }
            let now = Date()
            setLastBackup(now)
            status = .success(now)
            Logger.backupManager.notice("Folder backup written.")
        } catch is CancellationError {
            status = .idle
        } catch {
            Logger.backupManager.error("Folder backup failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    /// The journal on screen is the user's own. A backup made while the decoy, a linked profile's
    /// journal or the launch's temporary store shows would replace theirs with it.
    private static func showsOwnJournal(_ context: ModelContext) -> Bool {
        showsRealLens && ProfileScope.linkedProfile == nil && !context.container.isLaunchFallback
    }

    /// Every profile's journal, whichever one is open.
    private static func capture(container: ModelContainer) async throws -> BackupSnapshot {
        let directory = ProfileDirectory.shared
        guard directory.hasMultipleProfiles || directory.owner.avatar.photo != nil else {
            return try await DataExportImport.captureBackup(container: container)
        }
        return try BackupSnapshot(file: DataExportImport.makeBackupFile(context: container.mainContext, directory: directory))
    }

    private nonisolated static func seal(_ snapshot: BackupSnapshot, passphrase: String) async throws -> Data {
        try await Task.detached(name: "Seal the backup") {
            try BackupCrypto.encryptWithPassphrase(snapshot.plaintext(), passphrase: passphrase)
        }.value
    }

    private nonisolated static func write(_ envelope: Data, tree: String) async throws {
        try await Task.detached(name: "Folder backup") {
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            defer { try? FileManager.default.removeItem(at: staging) }
            try envelope.write(to: staging, options: .atomic)
            if let failure = AndroidBackupFolder.write(tree: tree, name: filename, source: staging) {
                throw FolderBackupError.failed(failure)
            }
        }.value
    }

    /// The backup already in `folder`, or `nil` when it holds none.
    nonisolated static func existingBackup(in folder: Folder) async throws -> Data? {
        try await Task.detached(name: "Read folder backup") {
            guard AndroidBackupFolder.exists(tree: folder.uri, name: filename) else { return nil }
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(filename)")
            defer { try? FileManager.default.removeItem(at: staging) }
            if let failure = AndroidBackupFolder.read(tree: folder.uri, name: filename, destination: staging) {
                throw FolderBackupError.failed(failure)
            }
            let size = (try? staging.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= BackupCrypto.maxEnvelopeBytes else { throw BackupManager.ManagerError.fileTooLarge }
            return try Data(contentsOf: staging)
        }.value
    }

    private func setLastBackup(_ date: Date) {
        choices.set(date.timeIntervalSince1970, forKey: Self.lastDateKey)
        revision += 1
    }
}

enum FolderBackupError: LocalizedError {
    case unavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "The folder picker could not be opened.")
        case let .failed(message): message
        }
    }
}

/// The passphrase backups are sealed with, in a file in the app's private directory,
/// where the keychain stand-in (Android/Platform/Security+Android.swift) keeps its items and
/// under the same rules: Android sandboxes it per app, and no cloud backup or device transfer
/// carries it.
private nonisolated enum FolderBackupPassphrase {
    private static var file: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "keychain", directoryHint: .isDirectory)
            .appending(path: "folder-backup.passphrase")
    }

    static func load() -> String? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ passphrase: String) throws {
        guard let file else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(passphrase.utf8).write(to: file, options: .atomic)
    }

    static func remove() {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

// MARK: - Kotlin bridge

/// Receives the folder picker's result from Kotlin.
/* SKIP @bridge */ public final class AndroidBackupFolderResults: @unchecked Sendable {
    /* SKIP @bridge */ public static let shared = AndroidBackupFolderResults()

    /// `nil` when the user cancelled.
    var onPick: ((FolderBackupManager.Folder?) -> Void)?

    private init() {}

    /* SKIP @bridge */ public func didPick(_ uri: String?, _ name: String?) {
        let completion = onPick
        onPick = nil
        completion?(uri.map { FolderBackupManager.Folder(uri: $0, name: name ?? $0) })
    }
}

/// Calls into Skip/AndroidBackupFolder.kt. The file calls block on the provider, so they run
/// off the main actor.
nonisolated enum AndroidBackupFolder {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidBackupFolder")
    }

    @MainActor
    static func pick(_ completion: @escaping (FolderBackupManager.Folder?) -> Void) -> Bool {
        AndroidBackupFolderResults.shared.onPick = completion
        guard (try? kotlin?.pick() as Bool?) == true else {
            AndroidBackupFolderResults.shared.onPick = nil
            return false
        }
        return true
    }

    static func isAccessible(_ tree: String) -> Bool {
        (try? kotlin?.isAccessible(tree) as Bool?) == true
    }

    static func release(_ tree: String) {
        _ = try? kotlin?.release(tree) as Void?
    }

    static func exists(tree: String, name: String) -> Bool {
        (try? kotlin?.exists(tree, name) as Bool?) == true
    }

    /// `nil` on success, else why it failed.
    static func read(tree: String, name: String, destination: URL) -> String? {
        guard let kotlin else { return String(localized: "The backup folder could not be reached.") }
        do {
            return try kotlin.read(tree, name, destination.path) as String?
        } catch {
            return error.localizedDescription
        }
    }

    /// `nil` on success, else why it failed.
    static func write(tree: String, name: String, source: URL) -> String? {
        guard let kotlin else { return String(localized: "The backup folder could not be reached.") }
        do {
            return try kotlin.write(tree, name, source.path) as String?
        } catch {
            return error.localizedDescription
        }
    }
}

// MARK: - Settings section

/// The Backup screen's section on Android, where the device backup, iCloud Drive and folder rows are on iOS.
struct FolderBackupSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var manager = FolderBackupManager.shared

    /// A picked folder, until its passphrase is settled.
    @State private var pendingFolder: FolderBackupManager.Folder?
    @State private var showingPassphraseSheet = false
    /// The backup found in a picked folder, until its passphrase opens it.
    @State private var foundBackup: Data?
    @State private var showingUnlockPrompt = false
    @State private var unlockPassphrase = ""
    @State private var unlockFailure: String?
    /// The backup found in a picked folder when an iPhone or Mac sealed it with its
    /// backup key, until the key that device shows opens it.
    @State private var keySealedBackup: BackupFileImport.LockedBackup?
    /// The payload that key opened, merged once the key sheet has closed.
    @State private var openedWithKey: Data?
    @State private var notice: String?

    var body: some View {
        Section {
            if let folder = manager.folder {
                LabeledContent {
                    Text(folder.name).foregroundStyle(Theme.secondaryLabel)
                } label: {
                    Label("Folder", systemImage: "folder")
                }
                .listRowBackground(CardBackground())

                if manager.folderAccessible {
                    BackupCopyStatusRow(isRunning: manager.status == .running, failure: manager.failure, last: manager.lastBackupDate)
                        .listRowBackground(CardBackground())
                    Button {
                        Task { await manager.run(context: modelContext, force: true) }
                    } label: {
                        Label("Back Up Now", systemImage: "arrow.clockwise")
                    }
                    .disabled(manager.status == .running)
                    .listRowBackground(CardBackground())
                } else {
                    Label {
                        Text("Piru can no longer reach this folder. Choose it again to keep backing up.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .listRowBackground(CardBackground())
                }

                Button { pickFolder() } label: {
                    Label("Choose Another Folder…", systemImage: "folder.badge.plus")
                }
                .listRowBackground(CardBackground())

                Button(role: .destructive) { manager.disable() } label: {
                    Label("Turn Off Folder Backup", systemImage: "xmark.circle")
                }
                .listRowBackground(CardBackground())
            } else {
                Button { pickFolder() } label: {
                    Label("Back Up to a Folder…", systemImage: "folder.badge.plus")
                }
                .listRowBackground(CardBackground())
            }
        } header: {
            Text("Backup")
        } footer: {
            if manager.folder == nil {
                Text("Pick a folder, on this phone or in Google Drive, Dropbox or another cloud app, and Piru saves an encrypted copy of your journal there each time you leave the app. Only your passphrase opens it, and the cloud app does the uploading: Piru itself never sends it anywhere. To restore on a new phone, choose the same folder here.")
            } else {
                Text("Saved each time you leave the app, encrypted with your passphrase. Turning this off leaves the last backup in the folder.")
            }
        }
        .sheet(isPresented: $showingPassphraseSheet, onDismiss: abandonPendingFolder) {
            PassphraseSheet { passphrase in
                showingPassphraseSheet = false
                if let folder = pendingFolder {
                    pendingFolder = nil
                    Task { await manager.enable(folder: folder, passphrase: passphrase, context: modelContext) }
                }
            }
        }
        .sheet(item: $keySealedBackup, onDismiss: mergeOpenedWithKey) { locked in
            EnterBackupKeySheet(purpose: .backupFile) { text in
                openedWithKey = try await BackupFileImport.unlock(locked, keyText: text)
            }
        }
        .alert("Backup Found", isPresented: $showingUnlockPrompt) {
            SecureField("Passphrase", text: $unlockPassphrase)
            Button("Cancel", role: .cancel) {
                foundBackup = nil
                abandonPendingFolder()
            }
            Button("Unlock") { unlockFoundBackup() }
                .disabled(unlockPassphrase.isEmpty)
        } message: {
            Text(unlockFailure ?? String(localized: "This folder already holds a Piru backup. Enter its passphrase to merge it with your journal; later backups use the same passphrase."))
        }
        .alert("Backup", isPresented: noticeBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    private var noticeBinding: Binding<Bool> {
        Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }

    private func pickFolder() {
        let opened = AndroidBackupFolder.pick { folder in
            guard let folder else { return }
            Task { await folderPicked(folder) }
        }
        if !opened { notice = FolderBackupError.unavailable.localizedDescription }
    }

    /// A folder that already holds a backup asks for what opens it and merges it: its passphrase,
    /// after which the folder becomes the backup folder, or the backup key of the iPhone or Mac
    /// that sealed it, which merges and leaves that device's folder alone. An empty folder keeps
    /// the current passphrase, or asks for a new one on first setup. While the decoy journal shows,
    /// a backup found there is not mentioned: it may be the user's own.
    private func folderPicked(_ folder: FolderBackupManager.Folder) async {
        pendingFolder = folder
        do {
            let found = PrivacySettings.lens() == .real ? try await FolderBackupManager.existingBackup(in: folder) : nil
            if let backup = found {
                if (try? BackupCrypto.inspect(backup).kind) == .deviceKey {
                    keySealedBackup = BackupFileImport.LockedBackup(envelope: backup, needsPassphrase: false)
                } else {
                    foundBackup = backup
                    unlockPassphrase = ""
                    unlockFailure = nil
                    showingUnlockPrompt = true
                }
            } else if manager.needsPassphrase {
                showingPassphraseSheet = true
            } else {
                pendingFolder = nil
                await manager.enable(folder: folder, passphrase: nil, context: modelContext)
            }
        } catch {
            abandonPendingFolder()
            notice = error.localizedDescription
        }
    }

    private func unlockFoundBackup() {
        guard let envelope = foundBackup, let folder = pendingFolder else { return }
        let passphrase = unlockPassphrase
        Task {
            do {
                let plaintext = try await Task.detached { try BackupCrypto.decrypt(envelope, passphrase: passphrase) }.value
                try BackupManager.shared.apply(plaintext: plaintext, strategy: .merge, context: modelContext)
                DataExportImport.refreshLiveStores(container: modelContext.container)
                foundBackup = nil
                pendingFolder = nil
                await manager.enable(folder: folder, passphrase: passphrase, context: modelContext)
                notice = String(localized: "The backup was merged with your journal.")
            } catch BackupCrypto.BackupError.decryptionFailed {
                unlockPassphrase = ""
                unlockFailure = String(localized: "That passphrase didn't open the backup. Try again.")
                showingUnlockPrompt = true
            } catch {
                foundBackup = nil
                abandonPendingFolder()
                notice = DataExportImport.importErrorMessage(for: error)
            }
        }
    }

    /// Merges the backup the typed key opened, and leaves the folder as it was: the file there is
    /// the iPhone or Mac's own backup under the same name, so backing up into that folder would
    /// overwrite it with one sealed by this phone's passphrase.
    private func mergeOpenedWithKey() {
        defer { abandonPendingFolder() }
        guard let plaintext = openedWithKey else { return }
        openedWithKey = nil
        do {
            try BackupManager.shared.apply(plaintext: plaintext, strategy: .merge, context: modelContext)
            DataExportImport.refreshLiveStores(container: modelContext.container)
            notice = String(localized: "The backup was merged with your journal.")
        } catch {
            notice = DataExportImport.importErrorMessage(for: error)
        }
    }

    /// Gives up the grant on a picked folder that never became the backup folder.
    private func abandonPendingFolder() {
        guard let folder = pendingFolder else { return }
        pendingFolder = nil
        manager.giveUp(folder)
    }
}
