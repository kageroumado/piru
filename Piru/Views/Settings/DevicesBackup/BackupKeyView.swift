import SwiftData
import SwiftUI

/// What can be done to the backup key. With App Lock on, each one asks for the
/// Piru passcode first: whoever sees the key, or swaps in a key or passphrase
/// of their own, can open every backup Piru makes.
enum BackupKeyAction: Equatable {
    case show
    case enter
    case usePassphrase
    case useDeviceKey
}

extension View {
    /// Carries out the backup-key action `request` names, behind the Piru
    /// passcode when App Lock is on, and clears it.
    func backupKeyFlows(_ request: Binding<BackupKeyAction?>) -> some View {
        modifier(BackupKeyFlows(request: request))
    }
}

/// Backup ▸ Backup Key: seeing the key Piru's encrypted backups use, entering
/// another device's, and trading it for a passphrase.
struct BackupKeyView: View {
    @State private var backups = BackupManager.shared
    @State private var request: BackupKeyAction?

    var body: some View {
        List {
            BackupKeySection(
                key: backups.automaticKey,
                show: { request = .show },
                enter: { request = .enter },
                usePassphrase: { request = .usePassphrase },
                useDeviceKey: { request = .useDeviceKey },
            )
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Backup Key")
        .inlineNavigationTitle()
        .backupKeyFlows($request)
    }
}

private struct BackupKeyFlows: ViewModifier {
    private enum Sheet: Identifiable {
        case passphrase
        case passcode(BackupKeyAction)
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

    @Binding var request: BackupKeyAction?

    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var sheet: Sheet?
    /// The action the passcode sheet let through, carried out once that
    /// sheet has closed.
    @State private var confirmed: BackupKeyAction?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, action in
                guard let action else { return }
                request = nil
                begin(action)
            }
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
            .alert("Couldn't Change the Backup Key", isPresented: Binding(
                get: { failure != nil },
                set: { if !$0 { failure = nil } },
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func begin(_ action: BackupKeyAction) {
        if AppLockStore.shared.isEnabled {
            sheet = .passcode(action)
        } else {
            perform(action)
        }
    }

    private func perform(_ action: BackupKeyAction) {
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
            Task(name: "Encrypt automatic backup with device key") {
                await run { try await backups.setAutomaticPassphrase(nil, context: modelContext) }
            }
        }
    }

    private func sheetClosed() {
        guard let action = confirmed else { return }
        confirmed = nil
        perform(action)
    }

    private func run(_ change: () async throws -> Void) async {
        do {
            try await change()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The key Piru's encrypted backups use: seeing it, entering another
/// device's, and trading it for a passphrase.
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

/// Shown after a device restore, while the journal still waits in the
/// encrypted backup.
struct PendingRestoreSection: View {
    let pending: BackupManager.PendingRestore
    let enterKey: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var enteringPassphrase = false
    @State private var typedPassphrase = ""

    var body: some View {
        Section {
            switch pending {
            case .waitingForKey:
                Label("Waiting for iCloud Keychain", systemImage: "key.icloud")
                Button("Enter the Backup Key", action: enterKey)
            case .needsPassphrase:
                Button("Restore Your Journal") { enteringPassphrase = true }
            case .importFailed:
                Button("Try Again") {
                    Task(name: "Try the encrypted backup again") {
                        await backups.restoreAfterDeviceRestoreIfNeeded(container: modelContext.container)
                    }
                }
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
        .listRowBackground(CardBackground())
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
    }
}
