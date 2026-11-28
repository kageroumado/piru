import SwiftData
import SwiftUI

/// Settings ▸ Privacy ▸ Device Backups: whether device backups carry the
/// journal, and which key seals Piru's own backup of it.
struct DeviceBackupsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var settingPassphrase = false
    @State private var enteringPassphrase = false
    @State private var typedPassphrase = ""
    @State private var failure: String?

    var body: some View {
        List {
            Group {
                Section {
                    HStack {
                        Label("Journal in Device Backups", systemImage: "externaldrive.badge.icloud")
                        Spacer()
                        Text(backups.journalExcludedFromDeviceBackups ? "Left Out" : "Included")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                } footer: {
                    statusNote
                }

                Section {
                    switch backups.automaticKey {
                    case .deviceKey:
                        Button("Protect with a Passphrase Instead") { settingPassphrase = true }
                    case .passphrase:
                        Button("Use iCloud Keychain Instead") { useDeviceKey() }
                    }
                } footer: {
                    Text("A passphrase keeps the key nowhere but your head. Without it, the backup can't be opened.")
                }

                if let pending = backups.pendingRestore {
                    PendingRestoreSection(pending: pending) { enteringPassphrase = true }
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Device Backups")
        .inlineNavigationTitle()
        .sheet(isPresented: $settingPassphrase) {
            PassphraseSheet { passphrase in
                settingPassphrase = false
                Task(name: "Protect automatic backup with passphrase") {
                    await run { try await backups.setAutomaticPassphrase(passphrase, context: modelContext) }
                }
            }
        }
        .alert("Enter Passphrase", isPresented: $enteringPassphrase) {
            SecureField("Passphrase", text: $typedPassphrase)
            Button("Restore") {
                let passphrase = typedPassphrase
                typedPassphrase = ""
                Task(name: "Restore journal with passphrase") {
                    await backups.restoreAfterDeviceRestoreIfNeeded(
                        container: modelContext.container, passphrase: passphrase,
                    )
                }
            }
            Button("Cancel", role: .cancel) { typedPassphrase = "" }
        }
        .alert("Couldn't Change the Backup Key", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var statusNote: Text {
        switch (backups.journalExcludedFromDeviceBackups, backups.automaticKey) {
        case (true, .deviceKey):
            Text("Device and iCloud backups leave your journal out. Piru's own encrypted backup restores it, and its key travels in iCloud Keychain.")
        case (true, .passphrase):
            Text("Device and iCloud backups leave your journal out. Piru's own encrypted backup restores it with your passphrase.")
        case (false, _):
            Text("Device and iCloud backups include your journal, because Piru's own encrypted backup can't restore it on another device yet. Sign in to iCloud, or protect the backup with a passphrase.")
        }
    }

    private func useDeviceKey() {
        Task(name: "Seal automatic backup with device key") {
            await run { try await backups.setAutomaticPassphrase(nil, context: modelContext) }
        }
    }

    private func run(_ change: () async throws -> Void) async {
        do {
            try await change()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Shown after a device restore, while the journal still waits in the sealed
/// backup.
private struct PendingRestoreSection: View {
    let pending: BackupManager.PendingRestore
    let enterPassphrase: () -> Void

    var body: some View {
        Section {
            switch pending {
            case .waitingForKey:
                Label("Waiting for iCloud Keychain", systemImage: "key.icloud")
            case .needsPassphrase:
                Button("Restore Your Journal", action: enterPassphrase)
            }
        } footer: {
            switch pending {
            case .waitingForKey:
                Text("Your journal is in Piru's encrypted backup on this device. It opens as soon as iCloud Keychain brings the key.")
            case .needsPassphrase:
                Text("Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.")
            }
        }
    }
}
