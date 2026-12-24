import Foundation
import os
import SkipBridge
import SwiftData
import SwiftUI

/// Runs the folder backup and holds its configuration: the folder's grant, its name, and the
/// passphrase every backup is sealed with.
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

    private(set) var status: BackupManager.Status = .idle
    private(set) var folder: Folder?
    private(set) var lastBackupDate: Date?

    private init() {
        if let uri = defaults.string(forKey: Self.folderURIKey) {
            folder = Folder(uri: uri, name: defaults.string(forKey: Self.folderNameKey) ?? uri)
        }
        let time = defaults.double(forKey: Self.lastDateKey)
        lastBackupDate = time > 0 ? Date(timeIntervalSince1970: time) : nil
    }

    /// Whether Piru still holds its grant on the folder.
    var folderAccessible: Bool {
        folder.map { AndroidBackupFolder.isAccessible($0.uri) } ?? false
    }

    var passphrase: String? {
        FolderBackupPassphrase.load()
    }

    // MARK: - Configuration

    /// Backs up into `folder` from now on, sealed with `passphrase`, and writes the first
    /// backup there at once. A previous folder's grant is given up.
    func enable(folder: Folder, passphrase: String, context: ModelContext) async {
        if let previous = self.folder, previous.uri != folder.uri {
            AndroidBackupFolder.release(previous.uri)
        }
        do {
            try FolderBackupPassphrase.save(passphrase)
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        self.folder = folder
        defaults.set(folder.uri, forKey: Self.folderURIKey)
        defaults.set(folder.name, forKey: Self.folderNameKey)
        setLastBackup(nil)
        revisionGate.reset()
        await run(context: context, force: true)
    }

    /// Stops backing up. The backup file stays in the folder.
    func disable() {
        if let folder { AndroidBackupFolder.release(folder.uri) }
        folder = nil
        defaults.removeObject(forKey: Self.folderURIKey)
        defaults.removeObject(forKey: Self.folderNameKey)
        setLastBackup(nil)
        revisionGate.reset()
        FolderBackupPassphrase.remove()
        status = .idle
    }

    // MARK: - Backup

    /// Capture → seal with the passphrase → write into the folder. Skips when no folder is
    /// set, when the captured data has the revision the folder already holds, or when called
    /// again within ``minInterval``; `force` skips only the interval.
    ///
    /// The main actor saves pending edits and reads custom substances and settings; the model
    /// graph is gathered on a background context, and encoding, hashing, key derivation and
    /// the provider's IO run off the main actor. With several profiles the main actor gathers
    /// every journal.
    func run(context: ModelContext, force: Bool = false) async {
        guard let folder, let passphrase, Self.showsOwnJournal(context) else { return }
        if case .running = status { return }
        if !force, let last = lastBackupDate, Date().timeIntervalSince(last) < Self.minInterval { return }

        status = .running
        if context.hasChanges {
            do {
                try context.save()
            } catch {
                Logger.backupManager.error("Folder backup could not save pending edits: \(error.localizedDescription, privacy: .public)")
            }
        }
        let container = context.container
        do {
            let outcome = try await revisionGate.run {
                try await Self.capture(container: container)
            } write: { snapshot in
                try await Self.write(snapshot, passphrase: passphrase, tree: folder.uri)
                // Turned off or moved to another folder while this one was being written.
                guard self.folder == folder else { throw CancellationError() }
            }
            switch outcome {
            case .unchanged:
                status = .idle
            case .written:
                let now = Date()
                setLastBackup(now)
                status = .success(now)
                Logger.backupManager.notice("Folder backup written.")
            }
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
        PrivacySettings.lens() == .real && ProfileScope.linkedProfile == nil && !context.container.isLaunchFallback
    }

    /// Every profile's journal, whichever one is open.
    private static func capture(container: ModelContainer) async throws -> BackupSnapshot {
        let directory = ProfileDirectory.shared
        guard directory.hasMultipleProfiles || directory.owner.avatar.photo != nil else {
            return try await DataExportImport.captureBackup(container: container)
        }
        return try BackupSnapshot(file: DataExportImport.makeBackupFile(context: container.mainContext, directory: directory))
    }

    private nonisolated static func write(_ snapshot: BackupSnapshot, passphrase: String, tree: String) async throws {
        try await Task.detached(name: "Folder backup") {
            let envelope = try BackupCrypto.encryptWithPassphrase(snapshot.plaintext(), passphrase: passphrase)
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

    private func setLastBackup(_ date: Date?) {
        lastBackupDate = date
        defaults.set(date?.timeIntervalSince1970 ?? 0, forKey: Self.lastDateKey)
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

/// The passphrase folder backups are sealed with, in a file in the app's private directory,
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
                    FolderBackupStatusRow(manager: manager).listRowBackground(CardBackground())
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
    /// the current passphrase, or asks for a new one on first setup.
    private func folderPicked(_ folder: FolderBackupManager.Folder) async {
        pendingFolder = folder
        do {
            if let backup = try await FolderBackupManager.existingBackup(in: folder) {
                if (try? BackupCrypto.inspect(backup).kind) == .deviceKey {
                    keySealedBackup = BackupFileImport.LockedBackup(envelope: backup, needsPassphrase: false)
                } else {
                    foundBackup = backup
                    unlockPassphrase = ""
                    unlockFailure = nil
                    showingUnlockPrompt = true
                }
            } else if let passphrase = manager.passphrase, manager.folder != nil {
                pendingFolder = nil
                await manager.enable(folder: folder, passphrase: passphrase, context: modelContext)
            } else {
                showingPassphraseSheet = true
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
        if folder.uri != manager.folder?.uri { AndroidBackupFolder.release(folder.uri) }
    }
}

private struct FolderBackupStatusRow: View {
    let manager: FolderBackupManager

    var body: some View {
        switch manager.status {
        case .running:
            Label { Text("Backing up…") } icon: { ProgressView() }
                .foregroundStyle(Theme.secondaryLabel)
        case let .failed(message):
            Label { Text("Last backup failed: \(message)") } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
            }
            .font(.footnote)
        default:
            LabeledContent {
                if let date = manager.lastBackupDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("Never").foregroundStyle(Theme.secondaryLabel)
                }
            } label: {
                Label("Last Backup", systemImage: "clock.arrow.circlepath")
            }
        }
    }
}
