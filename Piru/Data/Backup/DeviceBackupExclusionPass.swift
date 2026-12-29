import Foundation

/// One device-backup exclusion pass's file work, run off the main actor: Piru's other files, the
/// journals' own flags by whether Piru's backup can restore them now, and the decoy's stores.
nonisolated enum DeviceBackupExclusionPass {
    /// The files an exclusion pass flags.
    struct JournalFiles {
        /// The user's own journals' stores (``ProfileDirectory/backedUpStoreFileNames``).
        var stores: [String]
        var pairedStores: [String]
        var container: URL
        /// The sealed backup in Documents.
        var sealedFile: URL?
        /// The backup folder, which may lie in Piru's own Documents.
        var folderBookmark: Data?
    }

    struct ExclusionResult {
        var key: BackupCrypto.AutomaticKey
        var excluded: Bool
        /// The key automatic backups are sealed with now, when the pass read it.
        var keyIdentity: String?
    }

    /// `copyTaken` is when the sealed file's copy was taken, `nil` when the
    /// last automatic run failed or none ran.
    @concurrent
    static func applyExclusion(
        choice: BackupManager.DeviceBackupChoice, copyTaken: Date?, sealedWith: String?, iCloudSignedIn: Bool, files: JournalFiles,
        sealer: BackupManager.AutomaticSealer,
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
        for copy in Set([sealedFile, BackupCopyIO.ownFolderCopy(files.folderBookmark)].compactMap(\.self))
            where FileManager.default.fileExists(atPath: copy.path) {
            DeviceBackupExclusion.setExcluded(leavesEverythingOut, on: copy)
        }
        return ExclusionResult(key: key, excluded: excluded, keyIdentity: keyIdentity)
    }

    @concurrent
    static func leaveOutOwnFiles(everything: Bool, keepingSettings: Bool, in folders: [URL]) async {
        DeviceBackupExclusion.leaveOut(everything: everything, keepingSettings: keepingSettings, in: folders)
    }

    /// Whatever device backups are to carry: the decoy's stores
    /// are never in a device backup (``ProfileDirectory/decoyStoreFileNames``).
    @concurrent
    static func excludeDecoyStores(_ names: [String], in container: URL) async {
        DeviceBackupExclusion.apply(excluded: true, storeFileNames: names, container: container, caches: nil)
    }
}
