import SwiftData
import SwiftUI

/// What backups of this device carry of Piru: the journal, Piru's encrypted
/// backup of it, or nothing. Shown on Settings ▸ Privacy ▸ Device Backups and
/// on Data & Backup; both read and change ``BackupManager`` directly.
struct DeviceBackupChoiceSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        // While the decoy journal shows, nothing here may say how the real
        // journal is backed up.
        if !decoy.isShowing {
            section
        }
    }

    private var section: some View {
        Section {
            Picker(selection: Binding(get: { backups.deviceBackupChoice }, set: { change($0) })) {
                Label("Your Journal", systemImage: "book.closed").tag(BackupManager.DeviceBackupChoice.journal)
                Label("Encrypted Backup", systemImage: "lock.doc").tag(BackupManager.DeviceBackupChoice.encryptedBackup)
                Label("Nothing", systemImage: "externaldrive.badge.xmark").tag(BackupManager.DeviceBackupChoice.nothing)
            } label: {
                Text("Device Backups Carry")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            // A journal waits in the sealed backup: the choice stays as it was made.
            .disabled(backups.pendingRestore != nil || backups.isChangingDeviceBackupChoice)
            .listRowBackground(CardBackground())
        } header: {
            Text("Device Backups Carry")
        } footer: {
            DeviceBackupChoiceNote(
                choice: backups.deviceBackupChoice,
                excluded: backups.journalExcludedFromDeviceBackups,
                key: backups.automaticKey,
                hasOtherCopy: backups.journalHasCopyOffDevice,
            )
        }
    }

    private func change(_ choice: BackupManager.DeviceBackupChoice) {
        Task(name: "Change what device backups carry") {
            await backups.setDeviceBackupChoice(choice, context: modelContext)
        }
    }
}

/// What device backups carry now, under the choice.
private struct DeviceBackupChoiceNote: View {
    let choice: BackupManager.DeviceBackupChoice
    let excluded: Bool
    let key: BackupCrypto.AutomaticKey
    /// iCloud Backup, or a backup folder off this device, holds the journal as well.
    let hasOtherCopy: Bool

    var body: some View {
        switch (choice, excluded, key) {
        case (.journal, _, _):
            Text("Backups of this device carry your journal as it is.")
        case (.encryptedBackup, true, .deviceKey):
            Text("Backups of this device carry Piru's encrypted backup in place of your journal. Its key travels in iCloud Keychain. With iCloud Keychain off, keep a copy of the key.")
        case (.encryptedBackup, true, .passphrase):
            Text("Backups of this device carry Piru's encrypted backup in place of your journal. Your passphrase opens it.")
        case (.encryptedBackup, false, _):
            Text("Your journal stays in backups of this device until Piru's encrypted backup can restore it on another one. Sign in to iCloud, or protect the backup with a passphrase.")
        case (.nothing, _, _):
            if hasOtherCopy {
                Text("Backups of this device carry none of your journal. If you lose this device or erase it, only iCloud Backup or your backup folder can bring it back.")
            } else {
                Text("Backups of this device carry none of your journal. If you lose this device or erase it, none of it will be restored.")
            }
        }
    }
}
