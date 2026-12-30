import Foundation

/// What backups of this device carry of Piru, and the pass that flags each file to match: the
/// journal as it is, Piru's encrypted backup of it, or nothing at all, with or without the
/// settings. ``BackupManager`` changes the choice, since a change writes or removes the sealed
/// file; this keeps it and runs the exclusion pass.
@Observable
@MainActor
final class DeviceBackups {
    /// What backups of this device carry of Piru. An install that never chose carries the
    /// journal; a fresh one starts with ``Contents/settingsOnly`` (``startFreshInstall()``).
    enum Choice: String, CaseIterable, Sendable {
        case journal
        /// The sealed backup in Documents, in place of the journal whenever
        /// that copy can restore it (``DeviceBackupExclusion/mayExclude(_:)``).
        case encryptedBackup
        /// No journal, no paired person, no sealed copy, no other file of
        /// Piru's: a lost or erased device brings nothing of Piru back from
        /// its backups, or only its settings (``keepsSettings``).
        case nothing
    }

    /// ``Choice`` and ``keepsSettings`` as one choice of four, from the least a device backup
    /// can hold of Piru to the most.
    enum Contents: String, CaseIterable, Sendable {
        case nothing
        case settingsOnly
        /// Piru's encrypted backup in place of the journal.
        case encryptedJournal
        case journal
    }

    private let defaults: UserDefaults
    private let directoryOverride: ProfileDirectory?
    private let local: LocalBackupCopy
    private let folder: FolderBackupCopy
    /// The app's own `Documents` and `Library`, whose files leave device
    /// backups with ``Choice/nothing`` as the App Group's do.
    private let appFolders: [URL]
    private let sealer: BackupManager.AutomaticSealer

    private(set) var choice: Choice
    /// With ``Choice/nothing``, device backups still carry the settings.
    private(set) var keepsSettings: Bool
    /// A change of ``choice`` is under way; the next waits for it.
    private(set) var isChangingChoice = false
    /// The journal is out of device backups: restorable from Piru's own
    /// sealed backup, or, with ``Choice/nothing``, not restorable
    /// from them at all. `false` means device backups carry it.
    private(set) var journalExcluded = false
    /// The key automatic backups are sealed with.
    private(set) var automaticKey: BackupCrypto.AutomaticKey = .deviceKey

    /// The exclusion pass in flight; passes run one after another.
    @ObservationIgnored private var exclusionPass: Task<Void, Never>?

    /// `local` and `folder` are the copies whose files the pass flags beside the journals'.
    init(
        defaults: UserDefaults, directory: ProfileDirectory?, local: LocalBackupCopy, folder: FolderBackupCopy,
        appFolders: [URL], sealer: BackupManager.AutomaticSealer,
    ) {
        self.defaults = defaults
        directoryOverride = directory
        self.local = local
        self.folder = folder
        self.appFolders = appFolders
        self.sealer = sealer
        choice = Self.choice(in: defaults)
        keepsSettings = defaults[.backupKeepsSettingsInDeviceBackups]
    }

    private static func choice(in defaults: UserDefaults) -> Choice {
        if defaults[.backupLeavesEverythingOutOfDeviceBackups] { return .nothing }
        return defaults[.backupKeepsJournalOutOfDeviceBackups] ? .encryptedBackup : .journal
    }

    private var directory: ProfileDirectory {
        directoryOverride ?? .shared
    }

    /// The user's own journal is showing. While the decoy shows, nothing here changes what the
    /// real journal's device backups carry.
    private var showsOwnJournal: Bool {
        PrivacySettings.lens(defaults: defaults) == .real
    }

    var contents: Contents {
        switch choice {
        case .nothing: keepsSettings ? .settingsOnly : .nothing
        case .encryptedBackup: .encryptedJournal
        case .journal: .journal
        }
    }

    /// Device backups carry the sealed backup in place of the journal.
    var keepsJournalOut: Bool {
        choice == .encryptedBackup
    }

    /// Read the choice again: what ``init`` read came from files that could not be read yet
    /// (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reload() {
        choice = Self.choice(in: defaults)
        keepsSettings = defaults[.backupKeepsSettingsInDeviceBackups]
    }

    // MARK: - Choosing

    /// Keep the settings in device backups while they carry nothing else of Piru.
    func setKeepsSettings(_ keeps: Bool) {
        guard showsOwnJournal, keeps != keepsSettings else { return }
        keepsSettings = keeps
        defaults[.backupKeepsSettingsInDeviceBackups] = keeps
        refreshExclusion()
    }

    /// A fresh install starts with device backups carrying Piru's settings
    /// and no journal. Does nothing once any of the three choices is on
    /// file, so it never changes what an install already has.
    func startFreshInstall() {
        guard showsOwnJournal, !defaults.contains(.backupKeepsJournalOutOfDeviceBackups),
              !defaults.contains(.backupLeavesEverythingOutOfDeviceBackups),
              !defaults.contains(.backupKeepsSettingsInDeviceBackups) else { return }
        defaults[.backupLeavesEverythingOutOfDeviceBackups] = true
        defaults[.backupKeepsSettingsInDeviceBackups] = true
        choice = .nothing
        keepsSettings = true
        refreshExclusion()
    }

    /// Takes `choice` and keeps it, and marks a change under way until ``endChange()``. The
    /// caller writes or removes the sealed file between the two
    /// (``BackupManager/setDeviceBackupChoice(_:context:)``).
    func beginChange(to choice: Choice) {
        isChangingChoice = true
        self.choice = choice
        defaults[.backupKeepsJournalOutOfDeviceBackups] = choice == .encryptedBackup
        defaults[.backupLeavesEverythingOutOfDeviceBackups] = choice == .nothing
    }

    /// The change ``beginChange(to:)`` started is done.
    func endChange() {
        isChangingChoice = false
    }

    // MARK: - The exclusion pass

    /// Set or clear the device-backup exclusion on every journal file, by
    /// whether Piru's own backup can restore it now
    /// (``DeviceBackupExclusion/mayExclude(_:)``). Cheap enough to ask for
    /// at every store open and every return to the foreground; the Keychain
    /// read and the file flags run off the main actor.
    func refreshExclusion() {
        let stores = directory.backedUpStoreFileNames
        let pairedStores = directory.pairedStoreFileNames
        let decoyStores = directory.decoyStoreFileNames
        let container = directory.containerURL
        let sealedFile = local.url
        let sealer = sealer
        let ownFolders = [container, container.appendingPathComponent("Library")] + appFolders
        let previous = exclusionPass
        exclusionPass = Task(name: "Device backup exclusion") {
            await previous?.value
            // Read after the pass before this one: it may have found the
            // sealed file stale.
            let choice = self.choice
            let asked = choice == .encryptedBackup
            let copyTaken = local.copyTaken
            let succeeded = copyTaken != nil
            let sealedWith = local.keyIdentity
            // Every other file first: the journals' own flags are set after it.
            await DeviceBackupExclusionPass.leaveOutOwnFiles(
                everything: choice == .nothing, keepingSettings: keepsSettings, in: ownFolders,
            )
            let result = await DeviceBackupExclusionPass.applyExclusion(
                choice: choice, copyTaken: copyTaken, sealedWith: sealedWith, iCloudSignedIn: ICloudBackupCopy.isAvailable,
                files: DeviceBackupExclusionPass.JournalFiles(
                    stores: stores, pairedStores: pairedStores, container: container, sealedFile: sealedFile,
                    folderBookmark: folder.bookmark,
                ),
                sealer: sealer,
            )
            await DeviceBackupExclusionPass.excludeDecoyStores(decoyStores, in: container)
            // The decoy's backup pages say nothing of how the real one is keyed.
            automaticKey = showsOwnJournal ? result.key : .deviceKey
            journalExcluded = result.excluded
            if asked, succeeded, let current = result.keyIdentity, current != sealedWith {
                // Another key took this one's place (entered by hand on
                // another device, say): the next run seals the file again.
                local.forgetCopy()
            }
        }
    }

    /// Waits for the exclusion passes asked for so far.
    func exclusionSettled() async {
        await exclusionPass?.value
    }
}
