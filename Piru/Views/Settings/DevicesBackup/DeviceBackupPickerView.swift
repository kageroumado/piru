import SwiftData
import SwiftUI

extension DeviceBackups.Contents {
    var title: LocalizedStringKey {
        switch self {
        case .nothing: "Nothing"
        case .settingsOnly: "Settings Only"
        case .encryptedJournal: "Encrypted Journal"
        case .journal: "Journal"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .nothing: "Device backups exclude all Piru data."
        case .settingsOnly: "Your preferences, without the journal."
        case .encryptedJournal: BackupKeyCopy.opensOnly
        case .journal: "Anyone with access to the backup can read your journal."
        }
    }
}

/// Backup ▸ Device Backup: what Apple's backup of this device takes from
/// Piru, from the least to the most.
struct DeviceBackupPickerView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared

    var body: some View {
        List {
            Section {
                ForEach(DeviceBackups.Contents.allCases, id: \.self) { contents in
                    DeviceBackupOptionRow(contents: contents, isSelected: backups.deviceBackups.contents == contents) {
                        choose(contents)
                    }
                }
                // A journal waits in the encrypted backup: the choice stays as it was made.
                .disabled(backups.pendingRestore != nil || backups.deviceBackups.isChangingChoice)
            } header: {
                Text("Include in Device Backup")
            } footer: {
                if backups.deviceBackups.choice == .encryptedBackup, !backups.deviceBackups.journalExcluded {
                    Text("Your journal stays in device backups until Piru's encrypted backup can be restored on another device. Sign in to iCloud, or protect the backup with a passphrase.")
                        .wrappingFooter()
                } else {
                    Text("Apple backs up this device to iCloud or to a computer. Apple can read an iCloud backup unless Advanced Data Protection is on.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Device Backup")
        .inlineNavigationTitle()
    }

    private func choose(_ contents: DeviceBackups.Contents) {
        Task(name: "Change what device backups carry") {
            await backups.setDeviceBackupContents(contents, context: modelContext)
        }
    }
}

private struct DeviceBackupOptionRow: View {
    let contents: DeviceBackups.Contents
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(contents.title).foregroundStyle(.primary)
                    Text(contents.detail).captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
