import SwiftData
import SwiftUI

/// Settings ▸ Privacy ▸ Device Backups: whether device backups carry the
/// journal, Piru's encrypted backup of it or nothing, and the key that
/// backup is sealed with.
struct DeviceBackupsView: View {
    /// What can be done to the backup key. With App Lock on, each one asks
    /// for the Piru passcode first: whoever sees the key, or swaps in a key
    /// or passphrase of their own, can open every backup Piru makes.
    private enum KeyAction {
        case show
        case enter
        case usePassphrase
        case useDeviceKey
    }

    private enum Sheet: Identifiable {
        case passphrase
        case passcode(KeyAction)
        case key(String)
        case enterKey

        var id: String {
            switch self {
            case .passphrase: "passphrase"
            case .passcode: "passcode"
            case .key: "key"
            case .enterKey: "enterKey"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var sheet: Sheet?
    /// The action the passcode sheet let through, carried out once that
    /// sheet has closed.
    @State private var confirmed: KeyAction?
    @State private var enteringPassphrase = false
    @State private var typedPassphrase = ""
    @State private var failure: String?

    var body: some View {
        List {
            Group {
                DeviceBackupChoiceSection()

                if let pending = backups.pendingRestore {
                    PendingRestoreSection(
                        pending: pending,
                        enterPassphrase: { enteringPassphrase = true },
                        enterKey: { begin(.enter) },
                        tryAgain: {
                            Task(name: "Try the sealed backup again") {
                                await backups.restoreAfterDeviceRestoreIfNeeded(container: modelContext.container)
                            }
                        },
                    )
                } else {
                    BackupKeySection(
                        key: backups.automaticKey,
                        show: { begin(.show) },
                        enter: { begin(.enter) },
                        usePassphrase: { begin(.usePassphrase) },
                        useDeviceKey: { begin(.useDeviceKey) },
                    )
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Device Backups")
        .inlineNavigationTitle()
        .sheet(item: $sheet, onDismiss: sheetClosed) { sheet in
            switch sheet {
            case .passphrase:
                PassphraseSheet { passphrase in
                    self.sheet = nil
                    Task(name: "Protect automatic backup with passphrase") {
                        await run { try await backups.setAutomaticPassphrase(passphrase, context: modelContext) }
                    }
                }
            case let .passcode(action):
                PasscodeSetupView(purpose: .confirm) { _ in confirmed = action }
            case let .key(text):
                BackupKeySheet(key: text)
            case .enterKey:
                EnterBackupKeySheet { text in
                    try await backups.enterDeviceKey(text, context: modelContext)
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

    private func begin(_ action: KeyAction) {
        if AppLockStore.shared.isEnabled {
            sheet = .passcode(action)
        } else {
            perform(action)
        }
    }

    private func perform(_ action: KeyAction) {
        switch action {
        case .show:
            Task(name: "Read backup key") {
                await run {
                    if let text = try await backups.deviceKeyText() { sheet = .key(text) }
                }
            }
        case .enter:
            sheet = .enterKey
        case .usePassphrase:
            sheet = .passphrase
        case .useDeviceKey:
            useDeviceKey()
        }
    }

    private func sheetClosed() {
        guard let action = confirmed else { return }
        confirmed = nil
        perform(action)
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

/// The key Piru's encrypted backups are sealed with: seeing it, entering
/// another device's, and trading it for a passphrase.
private struct BackupKeySection: View {
    let key: BackupCrypto.AutomaticKey
    let show: () -> Void
    let enter: () -> Void
    let usePassphrase: () -> Void
    let useDeviceKey: () -> Void

    var body: some View {
        Section {
            switch key {
            case .deviceKey:
                Button("Show Backup Key", action: show)
                Button("Enter a Backup Key", action: enter)
                Button("Protect with a Passphrase Instead", action: usePassphrase)
            case .passphrase:
                Button("Use iCloud Keychain Instead", action: useDeviceKey)
            }
        } header: {
            Text("Backup Key")
        } footer: {
            switch key {
            case .deviceKey:
                Text("The key opens Piru's encrypted backups. It travels in iCloud Keychain, and a copy of your own opens them where iCloud Keychain doesn't reach.")
            case .passphrase:
                Text("Your passphrase opens Piru's encrypted backups. Without it, they can't be opened.")
            }
        }
    }
}

/// Shown after a device restore, while the journal still waits in the sealed
/// backup.
private struct PendingRestoreSection: View {
    let pending: BackupManager.PendingRestore
    let enterPassphrase: () -> Void
    let enterKey: () -> Void
    let tryAgain: () -> Void

    var body: some View {
        Section {
            switch pending {
            case .waitingForKey:
                Label("Waiting for iCloud Keychain", systemImage: "key.icloud")
                Button("Enter the Backup Key", action: enterKey)
            case .needsPassphrase:
                Button("Restore Your Journal", action: enterPassphrase)
            case .importFailed:
                Button("Try Again", action: tryAgain)
            }
        } footer: {
            switch pending {
            case .waitingForKey:
                Text("Your journal is in Piru's encrypted backup on this device. It opens as soon as iCloud Keychain brings the key, or when you enter the key yourself.")
            case .needsPassphrase:
                Text("Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.")
            case .importFailed:
                Text("Piru couldn't read the backup on this device. It stays as it is, and no new backup replaces it until it opens.")
            }
        }
    }
}
