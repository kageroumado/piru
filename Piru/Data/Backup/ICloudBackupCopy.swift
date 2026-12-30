import Foundation

/// The copy of the automatic backup kept in the app's iCloud Drive container: whether it is on,
/// and the journal it last received. ``BackupManager`` seals the journal and writes the file;
/// this keeps the record of it.
///
/// The switch and the last backup's date are kept per journal, so while the decoy journal shows
/// the backup page reads and writes the decoy's own.
@Observable
@MainActor
final class ICloudBackupCopy {
    private let defaults: UserDefaults

    /// Moves whenever the switch or the last backup's date changes: both live in the defaults,
    /// so views reading ``isEnabled`` or ``lastBackupDate`` update through it.
    private var revision = 0

    /// `defaults` holds the record: the App Group's, or a test's own.
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private var choices: any ChoiceStore {
        PrivacySettings.journalChoices(defaults: defaults)
    }

    /// Whether automatic backups are also written to iCloud Drive. Off by default.
    var isEnabled: Bool {
        get {
            _ = revision
            return choices[.backupAutoICloudEnabled]
        }
        set {
            let choices = self.choices
            choices[.backupAutoICloudEnabled] = newValue
            revision += 1
        }
    }

    /// When the journal the iCloud Drive copy holds was read (`nil` if never): it holds every
    /// change saved before then.
    var lastBackupDate: Date? {
        get {
            _ = revision
            let time = choices[.backupICloudLastSuccessDate]
            return time > 0 ? Date(timeIntervalSince1970: time) : nil
        }
        set {
            let choices = self.choices
            choices[.backupICloudLastSuccessDate] = newValue?.timeIntervalSince1970 ?? 0
            revision += 1
        }
    }

    /// The revision of the journal the copy last received (``BackupSnapshot/revision``).
    private var lastRevision: String? {
        get { defaults[.backupICloudLastPlaintextHash] }
        set { defaults[.backupICloudLastPlaintextHash] = newValue }
    }

    /// Whether the user has an iCloud account available. It does not promise the Drive
    /// container is provisioned: that shows when a backup runs.
    static var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    // MARK: - What a run asks

    /// Whether a backup run writes this copy: the switch is on and iCloud is signed in.
    var isWanted: Bool {
        isEnabled && Self.isAvailable
    }

    /// This device wrote a copy, or kept a record of one.
    var wroteCopy: Bool {
        lastBackupDate != nil || lastRevision != nil
    }

    /// The copy is the journal at `revision`.
    func holds(_ revision: String) -> Bool {
        revision == lastRevision && lastBackupDate != nil
    }

    /// The time the copy is good for, `nil` when it needs a write.
    var currentThrough: Date? {
        lastRevision == nil ? nil : lastBackupDate
    }

    /// The journal was read at `date` and is what the copy already holds.
    func confirm(readAt date: Date) {
        lastBackupDate = date
    }

    /// The journal at `revision`, read at `date`, was written to the copy.
    func record(revision: String, readAt date: Date) {
        lastRevision = revision
        lastBackupDate = date
    }

    /// The next run writes the copy whatever the record says.
    func forgetCopy() {
        lastRevision = nil
    }

    // MARK: - The file

    /// Whether an iCloud backup file exists, downloaded or as a cloud-only placeholder. Runs
    /// off the main actor: the iCloud container lookup and the file checks can block.
    @concurrent
    nonisolated static func backupExists() async -> Bool {
        guard PrivacySettings.lens() == .real, let docs = try? BackupCopyIO.iCloudDocumentsURL() else { return false }
        let file = docs.appendingPathComponent(BackupManager.backupFilename)
        if FileManager.default.fileExists(atPath: file.path) { return true }
        let placeholder = docs.appendingPathComponent(".\(BackupManager.backupFilename).icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }
}
