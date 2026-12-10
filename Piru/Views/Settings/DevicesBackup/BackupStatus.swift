import SwiftUI

/// Where the journal is backed up, in one line for the Backup row and a title
/// and a line under it for the Backup screen's first card.
struct BackupSummary {
    enum State {
        /// An encrypted copy is on in iCloud Drive or a folder (`places`), last
        /// written at `last`.
        case encrypted(places: [String], last: Date?)
        /// Device backups carry the journal: `encrypted` when as Piru's
        /// encrypted backup.
        case inDeviceBackup(encrypted: Bool)
        case notBackedUp(otherDevices: Int)
    }

    let state: State

    static func current(_ backups: BackupManager) -> BackupSummary {
        #if os(Android)
            // Android backs up only to the folder FolderBackupManager writes.
            let folderBackups = FolderBackupManager.shared
            guard let folder = folderBackups.folder else {
                return BackupSummary(state: .notBackedUp(otherDevices: OtherDevices.count))
            }
            return BackupSummary(state: .encrypted(places: [folder.name], last: folderBackups.lastBackupDate))
        #else
            return appleSummary(backups)
        #endif
    }

    private static func appleSummary(_ backups: BackupManager) -> BackupSummary {
        var places: [String] = []
        var dates: [Date] = []
        if backups.autoICloudEnabled {
            places.append(String(localized: "iCloud Drive"))
            if let date = backups.lastBackupDate { dates.append(date) }
        }
        if let folder = backups.backupFolderName {
            places.append(folder)
            if let date = backups.lastFolderBackupDate { dates.append(date) }
        }
        if !places.isEmpty {
            return BackupSummary(state: .encrypted(places: places, last: dates.max()))
        }
        // While the decoy journal shows, nothing may say how the real journal is in device backups.
        guard !DecoyJournal.shared.isShowing else {
            return BackupSummary(state: .notBackedUp(otherDevices: OtherDevices.count))
        }
        switch backups.deviceBackupContents {
        case .journal: return BackupSummary(state: .inDeviceBackup(encrypted: false))
        case .encryptedJournal: return BackupSummary(state: .inDeviceBackup(encrypted: true))
        case .nothing, .settingsOnly: return BackupSummary(state: .notBackedUp(otherDevices: OtherDevices.count))
        }
    }

    /// The Backup row's value.
    var short: Text {
        switch state {
        case let .encrypted(_, last):
            guard let last else { return Text("Not backed up yet") }
            return BackupDay.short(last)
        case .inDeviceBackup:
            return Text("In Device Backup")
        case .notBackedUp:
            return Text("Not backed up")
        }
    }

    var title: Text {
        switch state {
        case let .encrypted(_, last):
            guard let last else { return Text("Not backed up yet") }
            return BackupDay.backedUp(last)
        case .inDeviceBackup:
            return Text("Your journal is in Device Backup")
        case .notBackedUp:
            return Text("Your journal is not backed up")
        }
    }

    var detail: Text {
        switch state {
        case let .encrypted(places, _):
            if places.count > 1 {
                return Text("Encrypted in \(places[0]) and \(places[1]).")
            }
            return Text("Encrypted in \(places.first ?? "").")
        case .inDeviceBackup(encrypted: false):
            return Text("It goes wherever this device backs up, and can be read there.")
        case .inDeviceBackup(encrypted: true):
            return Text(BackupKeyCopy.encryptedOpensOnly)
        case let .notBackedUp(otherDevices):
            if otherDevices > 0 {
                return Text("It's on this device and your ^[\(otherDevices) other device](inflect: true).")
            }
            return Text("It's only on this device.")
        }
    }

    var symbol: String {
        switch state {
        case .encrypted: "checkmark"
        case .inDeviceBackup, .notBackedUp: ThisDevice.symbol
        }
    }
}

/// A backup time as the day it fell on and the time: "Today, 9:12 AM".
private enum BackupDay {
    static func short(_ date: Date) -> Text {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return Text("Today, \(time)") }
        if Calendar.current.isDateInYesterday(date) { return Text("Yesterday, \(time)") }
        return Text(date.formatted(date: .abbreviated, time: .shortened))
    }

    static func backedUp(_ date: Date) -> Text {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return Text("Backed up today, \(time)") }
        if Calendar.current.isDateInYesterday(date) { return Text("Backed up yesterday, \(time)") }
        return Text("Backed up \(date.formatted(date: .abbreviated, time: .shortened))")
    }
}

/// What opens an encrypted backup, by the key in use: the Backup Key, or the passphrase that
/// stands in for it.
enum BackupKeyCopy {
    private static var usesPassphrase: Bool {
        BackupManager.shared.automaticKey == .passphrase
    }

    static var opensEncryptedBackups: LocalizedStringKey {
        usesPassphrase ? "Encrypted backups open only with your passphrase." : "Encrypted backups open only with your Backup Key."
    }

    static var encryptedOpensOnly: LocalizedStringKey {
        usesPassphrase ? "Encrypted. Only your passphrase opens it." : "Encrypted. Only your Backup Key opens it."
    }

    static var opensOnly: LocalizedStringKey {
        usesPassphrase ? "Only your passphrase opens it." : "Only your Backup Key opens it."
    }
}

/// The Backup row's value on Devices & Backup.
struct BackupRowValue: View {
    @State private var backups = BackupManager.shared

    /// Reading the status also redraws the value when a backup run ends: the
    /// dates and the iCloud Drive switch live in the defaults, which
    /// Observation does not see.
    var body: some View {
        if backups.status == .running {
            Text("Backing up…")
        } else {
            BackupSummary.current(backups).short
        }
    }
}

/// The Backup screen's first card: what the backups add up to, and a backup
/// that is running or failed.
struct BackupStatusSection: View {
    let summary: BackupSummary
    let status: BackupManager.Status
    let folderFailure: String?

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: summary.symbol)
                    .font(.piru(.title3)).foregroundStyle(Theme.accent).frame(width: IconSize.iconSmall)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    summary.title.foregroundStyle(.primary)
                    summary.detail.captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            switch status {
            case .running:
                Label { Text("Backing up…") } icon: { ProgressView() }
                    .foregroundStyle(Theme.secondaryLabel)
            case let .failed(message):
                BackupFailureRow(message: message)
            case .idle, .success:
                if let folderFailure {
                    BackupFailureRow(message: folderFailure)
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

private struct BackupFailureRow: View {
    let message: String

    var body: some View {
        Label { Text("Last backup failed: \(message)") } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
        }
        .font(.footnote)
    }
}
