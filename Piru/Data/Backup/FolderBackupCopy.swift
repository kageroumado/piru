import Foundation
import os
#if canImport(UIKit)
    import UIKit
#endif

/// The copy of the automatic backup written into a folder the user picked, held by a
/// security-scoped bookmark: Piru's own folder in Files, or a cloud app's, from which a shortcut
/// or the cloud app takes it on. ``BackupManager`` seals the journal and writes the file; this
/// keeps which folder it is and the record of what it holds.
///
/// The folder's name and its last backup's date are kept per journal, as the iCloud Drive
/// copy's are. The bookmark is the user's own journal's alone: a folder picked while the decoy
/// shows keeps only its name.
@Observable
@MainActor
final class FolderBackupCopy {
    /// What a picked folder already holds.
    enum Contents: Equatable {
        case empty
        /// A backup this device's key opens: a copy of this journal, or of the
        /// journal on another device signed in to the same Apple Account.
        case ownBackup
        /// A backup another key sealed, which the next write replaces.
        case otherBackup
    }

    private static let retryInterval: TimeInterval = 3600

    private let defaults: UserDefaults

    /// Moves whenever the folder or its last write changes: both live in the defaults, so views
    /// reading ``name`` or ``lastBackupDate`` update through it.
    private var revision = 0

    /// The last write that failed. A folder that cannot be reached is tried again an hour
    /// later, or at once when the user asks: until then a run does not gather and seal the
    /// journal for it alone.
    private var failedWrite: (message: String, at: Date)?

    /// `defaults` holds the record: the App Group's, or a test's own.
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    // MARK: - State

    /// The user's own journal shows, so a folder picked now is the one its backups go to, and
    /// what the folder holds may be read.
    var showsOwnJournal: Bool {
        PrivacySettings.lens(defaults: defaults) == .real
    }

    private var choices: any ChoiceStore {
        PrivacySettings.journalChoices(defaults: defaults)
    }

    /// The picked folder's security-scoped bookmark, `nil` while folder backup is off or the
    /// decoy journal shows.
    private(set) var bookmark: Data? {
        get { showsOwnJournal ? defaults[.backupFolderBookmark] : nil }
        set {
            guard showsOwnJournal else { return }
            defaults[.backupFolderBookmark] = newValue
        }
    }

    /// The name of the folder automatic backups are also written into, `nil` while folder
    /// backup is off.
    var name: String? {
        _ = revision
        return choices[.backupFolderName]
    }

    /// The folder lies outside Piru's own Documents, so its copy survives the device.
    var isOffDevice: Bool {
        _ = revision
        return name != nil && !choices[.backupFolderInApp]
    }

    /// When the journal the folder's copy holds was read (`nil` if never).
    private(set) var lastBackupDate: Date? {
        get {
            _ = revision
            let time = choices[.backupFolderLastSuccessDate]
            return time > 0 ? Date(timeIntervalSince1970: time) : nil
        }
        set {
            let choices = self.choices
            choices[.backupFolderLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0
            revision += 1
        }
    }

    /// The revision of the journal the folder's copy holds (``BackupSnapshot/revision``).
    private var lastRevision: String? {
        get { defaults[.backupFolderLastPlaintextHash] }
        set { defaults[.backupFolderLastPlaintextHash] = newValue }
    }

    /// Why the last write into the folder failed, `nil` once one succeeds. The other copies
    /// keep their own status.
    var failure: String? {
        showsOwnJournal ? failedWrite?.message : nil
    }

    /// Seal When iPhone Locks covers a copy in Piru's own container, as it does the copy in
    /// Documents: they can be the same file. A cloud app's folder keeps the protection that
    /// app gives it.
    var sealsOwnCopy: Bool {
        #if os(iOS)
            PrivacySettings.sealsWhenLocked()
        #else
            false
        #endif
    }

    // MARK: - What a run asks

    /// Whether a backup run writes the folder's copy. One that just failed rests, unless `now`
    /// (the user asked, or the key changed).
    func isWanted(now: Bool) -> Bool {
        guard bookmark != nil else { return false }
        let resting = failedWrite.map { Date().timeIntervalSince($0.at) < Self.retryInterval } ?? false
        return now || !resting
    }

    /// The folder's copy is the journal at `revision`.
    func holds(_ revision: String) -> Bool {
        revision == lastRevision && lastBackupDate != nil
    }

    /// When the folder's copy was last written, or last tried; `nil` when it needs a write.
    var lastAttempt: Date? {
        lastRevision == nil ? failedWrite?.at : lastBackupDate
    }

    /// The time the folder's copy is good for, `nil` when there is none.
    var currentThrough: Date? {
        lastRevision == nil ? nil : lastBackupDate
    }

    /// The journal was read at `date` and is what the folder already holds.
    func confirm(readAt date: Date) {
        lastBackupDate = date
    }

    /// Records what one write into the folder `written` names left there: the journal at
    /// `revision`, read at `date`. Nothing is recorded when the folder was turned off, or
    /// another one picked, while the copy was sealed.
    func record(_ outcome: BackupCopyIO.FolderWrite?, revision: String, readAt date: Date, writtenTo written: Data?) {
        guard bookmark == written else { return }
        switch outcome?.result {
        case nil:
            lastBackupDate = date
        case let .success(renewed):
            if let renewed { bookmark = renewed }
            lastRevision = revision
            lastBackupDate = date
            failedWrite = nil
        case let .failure(error):
            lastRevision = nil
            failedWrite = (error.localizedDescription, Date())
            Logger.backupManager.error("Folder backup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The next run writes the folder's copy whatever the record says: the app or shortcut that
    /// carries it on may have taken the file away.
    func forgetCopy() {
        lastRevision = nil
    }

    // MARK: - Choosing the folder

    /// Writes automatic backups into the folder `bookmark` names from the next run on.
    /// `bookmark` is ``bookmark(for:)``'s.
    func use(bookmark: Data, name: String) {
        self.bookmark = bookmark
        failedWrite = nil
        let choices = self.choices
        choices[.backupFolderName] = name
        var stale = false
        let folder = try? BackupCopyIO.resolveFolder(bookmark, stale: &stale)
        choices[.backupFolderInApp] = folder.map(BackupCopyIO.isInOwnContainer) ?? false
        revision += 1
        lastRevision = nil
        lastBackupDate = nil
    }

    /// Stops writing into the folder. Its last backup stays there.
    func forget() {
        failedWrite = nil
        bookmark = nil
        choices.remove(.backupFolderName)
        choices.remove(.backupFolderInApp)
        revision += 1
        lastRevision = nil
        lastBackupDate = nil
    }

    /// The security-scoped bookmark for `folder`, a URL the folder picker
    /// returned, with access already started.
    nonisolated static func bookmark(for folder: URL) throws -> Data {
        #if os(Android)
            // Android backs up through its own folder grant (FolderBackupManager).
            throw BackupManager.ManagerError.folderUnreachable
        #elseif os(macOS)
            try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
            try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    /// What `folder` (a URL the folder picker returned) already holds, read off
    /// the main actor.
    @concurrent
    nonisolated static func contents(of folder: URL) async -> Contents {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(BackupManager.backupFilename)
        let placeholder = folder.appendingPathComponent(".\(BackupManager.backupFilename).icloud")
        let exists = FileManager.default.fileExists(atPath: file.path) || FileManager.default.fileExists(atPath: placeholder.path)
        guard exists else { return .empty }
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: nil) { url in
            data = try? BackupCopyIO.boundedContents(of: url)
        }
        // A file there that cannot be read is still a backup the next write would replace.
        guard let data else { return .otherBackup }
        return (try? BackupCrypto.decrypt(data, passphrase: nil)) != nil ? .ownBackup : .otherBackup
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
}
