import Foundation
import os

/// Keeps the journal out of device backups (a computer backup, an iCloud
/// device backup), where it would sit as plain SQLite for anyone who can
/// read the backup.
///
/// **Opt-in, and never without a restorable copy.** The journal leaves
/// device backups only when the user asked for that, and only while Piru's
/// own encrypted backup can bring it back: the last automatic backup
/// succeeded, its file is on the device, and its key will reach the next
/// device (``mayExclude(_:)``). In every other state the journal stays in
/// device backups, and Settings says so.
///
/// The flag lives on each file, and SQLite makes the `-wal` and `-shm` files
/// again as it runs, so it is set again at every store open, on every return
/// to the foreground, and after every automatic backup.
nonisolated enum DeviceBackupExclusion {
    /// What decides whether the journal may leave device backups.
    struct RestorableCopy: Equatable, Sendable {
        /// The user turned Keep Journal Out of Device Backups on.
        var optedIn: Bool
        /// The last automatic encrypted backup was written.
        var lastBackupSucceeded: Bool
        /// The sealed file is in the app's Documents, which device backups carry.
        var sealedFileExists: Bool
        var key: BackupCrypto.AutomaticKey
        /// The key that sealed the file is the one this device holds now.
        var keyReadable: Bool
        /// An Apple Account is signed in to iCloud, which iCloud Keychain needs.
        var iCloudSignedIn: Bool
    }

    /// Whether the journal may be excluded from device backups.
    ///
    /// A passphrase key travels in the user's head. The device key travels in
    /// iCloud Keychain, so without an Apple Account it reaches no other
    /// device and the journal stays in the device backup.
    static func mayExclude(_ copy: RestorableCopy) -> Bool {
        guard copy.optedIn, copy.lastBackupSucceeded, copy.sealedFileExists, copy.keyReadable else { return false }
        switch copy.key {
        case .passphrase: return true
        case .deviceKey: return copy.iCloudSignedIn
        }
    }

    /// The derived caches in the app's Application Support: each holds
    /// substance names and amounts drawn from the journal.
    static let cacheFilePrefixes = ["timeline-strip.", "journal-derive.", "body-levels."]

    /// Set or clear the flag on every file of `storeFileNames` in `container`
    /// (each store, its `-wal` and `-shm`, and the copies recovery set aside
    /// beside it) and on the derived caches in `caches`.
    ///
    /// A store left out of `storeFileNames` is not touched: it stays in the
    /// device backup.
    static func apply(excluded: Bool, storeFileNames: [String], container: URL, caches: URL?) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: container.path)) ?? []
            where storeFileNames.contains(where: { name == $0 || name.hasPrefix($0 + "-") || name.hasPrefix($0 + ".") }) {
            set(excluded, on: container.appendingPathComponent(name))
        }
        guard let caches else { return }
        for name in (try? fm.contentsOfDirectory(atPath: caches.path)) ?? []
            where cacheFilePrefixes.contains(where: name.hasPrefix) {
            set(excluded, on: caches.appendingPathComponent(name))
        }
    }

    static func isExcluded(_ url: URL) -> Bool {
        // A URL keeps the resource values it read; ask the file each time.
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? false
    }

    private static func set(_ excluded: Bool, on url: URL) {
        guard isExcluded(url) != excluded else { return }
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        do {
            try url.setResourceValues(values)
        } catch {
            Logger.backupManager.error("Backup flag not set on \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
