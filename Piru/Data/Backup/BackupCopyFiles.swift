import Foundation

// MARK: - The sealed copies' files

extension BackupManager {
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
        func write(_ envelope: Data, epoch expected: Int, to copies: Copies) throws -> BackupCopyIO.FolderWrite? {
            guard epoch == expected else { throw CancellationError() }
            if let local = copies.local { try envelope.write(to: local, options: copies.localOptions) }
            if copies.iCloud { try BackupCopyIO.writeICloud(envelope) }
            // The folder is the user's: one that cannot be reached costs only
            // its own copy, never the others'.
            guard let folder = copies.folder else { return nil }
            return BackupCopyIO.FolderWrite(result: Result {
                try BackupCopyIO.writeFolder(
                    envelope, bookmark: folder.bookmark, sealed: folder.sealed, leavesEverythingOut: folder.leavesEverythingOut,
                )
            })
        }

        func removeSealedFile(_ local: URL?) {
            epoch += 1
            if let local { try? FileManager.default.removeItem(at: local) }
        }

        func removeICloudCopy() throws {
            try BackupCopyIO.deleteICloudFile()
        }

        /// Removes the iCloud Drive copy, the sealed file in Documents and the
        /// backup folder's copy when that folder lies in Piru's own Documents.
        /// Returns why each removal that failed did. iCloud Drive out of reach
        /// counts as a failure only when this device wrote a copy there
        /// (`wroteICloud`).
        func removeAll(local: URL?, folderBookmark: Data?, wroteICloud: Bool) -> [String] {
            epoch += 1
            var failures: [String] = []
            if wroteICloud || (try? BackupCopyIO.iCloudDocumentsURL()) != nil {
                do { try BackupCopyIO.deleteICloudFile() } catch { failures.append(error.localizedDescription) }
            }
            for copy in [local, BackupCopyIO.ownFolderCopy(folderBookmark)].compactMap(\.self)
                where FileManager.default.fileExists(atPath: copy.path) {
                do { try FileManager.default.removeItem(at: copy) } catch { failures.append(error.localizedDescription) }
            }
            return failures
        }
    }
}

/// The sealed copies' file IO: the iCloud Drive file, the backup folder's file and a bounded read
/// of any envelope. Every call blocks on the file system or the app that provides the file, so
/// callers run it off the main actor.
nonisolated enum BackupCopyIO {
    /// What a folder write left behind: a bookmark renewed because the old one
    /// went stale, or why the folder could not be written.
    struct FolderWrite: Sendable {
        let result: Result<Data?, any Error>
    }

    /// Whether `folder` lies in Piru's own Documents, which Files shows as
    /// On My iPhone ▸ Piru.
    static func isInOwnContainer(_ folder: URL) -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let own = documents.standardizedFileURL.resolvingSymlinksInPath().path
        let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return path == own || path.hasPrefix(own + "/")
    }

    /// Writes `envelope` into the folder `bookmark` names, coordinated with
    /// whichever app provides it. Returns the bookmark made again when the
    /// old one went stale.
    static func writeFolder(
        _ envelope: Data, bookmark: Data, sealed: Bool, leavesEverythingOut: Bool,
    ) throws -> Data? {
        var stale = false
        let folder = try resolveFolder(bookmark, stale: &stale)
        // Piru's own folder in Files needs no grant, and starting one fails there.
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: folder.path) else { throw BackupManager.ManagerError.folderUnreachable }
        let destination = folder.appendingPathComponent(BackupManager.backupFilename)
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
        return stale ? try? FolderBackupCopy.bookmark(for: folder) : nil
    }

    /// The folder `bookmark` names, never asking the user or mounting a volume.
    static func resolveFolder(_ bookmark: Data, stale: inout Bool) throws -> URL {
        do {
            #if os(Android)
                throw BackupManager.ManagerError.folderUnreachable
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
            throw BackupManager.ManagerError.folderUnreachable
        }
    }

    /// The backup file in the folder `bookmark` names when that folder lies in
    /// Piru's own Documents, where device backups reach it.
    static func ownFolderCopy(_ bookmark: Data?) -> URL? {
        var stale = false
        guard let bookmark, let folder = try? resolveFolder(bookmark, stale: &stale), isInOwnContainer(folder)
        else { return nil }
        return folder.appendingPathComponent(BackupManager.backupFilename)
    }

    static func deleteICloudFile() throws {
        let src = try iCloudDocumentsURL().appendingPathComponent(BackupManager.backupFilename)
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

    static func iCloudDocumentsURL() throws -> URL {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            throw BackupManager.ManagerError.iCloudUnavailable
        }
        return container.appendingPathComponent("Documents", isDirectory: true)
    }

    static func writeICloud(_ data: Data) throws {
        let docs = try iCloudDocumentsURL()
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let dst = docs.appendingPathComponent(BackupManager.backupFilename)

        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var writeError: any Error?
        coordinator.coordinate(writingItemAt: dst, options: .forReplacing, error: &coordError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }

    static func readICloud() throws -> Data? {
        let src = try iCloudDocumentsURL().appendingPathComponent(BackupManager.backupFilename)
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

    /// A file read into memory only if it's within the envelope size ceiling,
    /// so a hostile or corrupt `.piruenc` can't exhaust memory before parsing.
    static func boundedContents(of url: URL) throws -> Data {
        try BoundedFileRead.contents(of: url, atMost: BackupCrypto.maxEnvelopeBytes, tooLarge: BackupManager.ManagerError.fileTooLarge)
    }

    /// ``boundedContents(of:)`` off the caller's actor.
    @concurrent
    static func readBounded(_ url: URL) async throws -> Data {
        try boundedContents(of: url)
    }
}
