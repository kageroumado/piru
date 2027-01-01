import Foundation

/// The sealed automatic backup in the app's own Documents, which every device backup carries:
/// where it lies and the record of what it holds. ``BackupManager`` seals the journal and writes
/// the file; ``DeviceBackups`` reads this record to decide whether the journal may leave device
/// backups.
///
/// The record lives in the defaults alone, and no screen shows it, so nothing here is observed.
@MainActor
final class LocalBackupCopy {
    /// Where the sealed file lies, `nil` when the app has no Documents.
    let url: URL?

    private let defaults: UserDefaults

    /// `defaults` holds the record; `url` is where the file is written
    /// (``BackupManager/localBackupURL``, or a test's own).
    init(defaults: UserDefaults, url: URL?) {
        self.defaults = defaults
        self.url = url
    }

    /// When the journal the sealed file holds was read (`nil` if never): it holds every change
    /// saved before then, and a journal file written after it is a change it may lack.
    private(set) var lastBackupDate: Date? {
        get {
            let time = defaults[.backupLocalLastSuccessDate]
            return time > 0 ? Date(timeIntervalSince1970: time) : nil
        }
        set { defaults[.backupLocalLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0 }
    }

    /// The revision of the journal the sealed file holds (``BackupSnapshot/revision``).
    private var lastRevision: String? {
        get { defaults[.backupLocalLastPlaintextHash] }
        set { defaults[.backupLocalLastPlaintextHash] = newValue }
    }

    /// Whether the last automatic run wrote, or found current, the sealed file.
    private var lastRunSucceeded: Bool {
        get { defaults[.backupLocalLastRunSucceeded] }
        set { defaults[.backupLocalLastRunSucceeded] = newValue }
    }

    /// Names the key that sealed the file (``BackupCrypto/automaticKeyIdentity()``).
    private(set) var keyIdentity: String? {
        get { defaults[.backupLocalKeyIdentity] }
        set { defaults[.backupLocalKeyIdentity] = newValue }
    }

    private var fileExists: Bool {
        url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    // MARK: - What a run asks

    /// When the copy the last run left was taken, `nil` when that run failed or none ran.
    var copyTaken: Date? {
        lastRunSucceeded ? lastBackupDate : nil
    }

    /// The sealed file is the journal at `revision`.
    func holds(_ revision: String) -> Bool {
        revision == lastRevision && fileExists
    }

    /// The time the sealed file is good for, `nil` when it needs a write.
    var currentThrough: Date? {
        guard lastRunSucceeded, let date = lastBackupDate, fileExists else { return nil }
        return date
    }

    /// The journal was read at `date` and is what the sealed file already holds.
    func confirm(readAt date: Date) {
        lastRunSucceeded = true
        lastBackupDate = date
    }

    /// The journal at `revision`, read at `date`, was sealed with the key `keyIdentity` names
    /// and written to the file.
    func record(revision: String, readAt date: Date, keyIdentity: String?) {
        lastRevision = revision
        lastBackupDate = date
        self.keyIdentity = keyIdentity
        lastRunSucceeded = true
    }

    /// The last run did not leave a sealed file to rely on.
    func runFailed() {
        lastRunSucceeded = false
    }

    /// The next run seals the file again whatever the record says: the key changed.
    func forgetCopy() {
        lastRevision = nil
        lastRunSucceeded = false
    }

    /// The sealed file is about to be removed: nothing of it is on record.
    func forget() {
        lastBackupDate = nil
        lastRevision = nil
        keyIdentity = nil
        lastRunSucceeded = false
    }
}
