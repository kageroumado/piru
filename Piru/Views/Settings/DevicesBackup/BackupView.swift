import SwiftUI

/// Devices & Backup ▸ Backup, also opened from Settings ▸ Privacy: where the
/// journal is backed up and the places it can go. Android backs up to a
/// folder of its own grant (FolderBackupSection) and to the user's server, and
/// has no device backup or iCloud Drive to choose.
struct BackupView: View {
    var body: some View {
        list
            .themedPage()
            .navigationTitle("Backup")
            .inlineNavigationTitle()
    }

    @ViewBuilder
    private var list: some View {
        #if os(Android)
            List {
                FolderBackupSection()
                Section { ServerBackupRow() }
                    .listRowBackground(CardBackground())
            }
        #else
            BackupSections()
        #endif
    }
}
