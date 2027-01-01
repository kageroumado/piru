import Observation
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
    /// Presents what the backup-key `flow` holds: the passcode, the key, a passphrase or a key to
    /// enter, and why a change failed.
    func backupKeyFlows(_ flow: BackupKeyFlow) -> some View {
        modifier(BackupKeyFlows(flow: flow))
    }
}

/// Backup ▸ Backup Key: seeing the key Piru's encrypted backups use, entering
/// another device's, and trading it for a passphrase.
struct BackupKeyView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var keyFlow = BackupKeyFlow()

    var body: some View {
        List {
            BackupKeySection(
                key: backups.deviceBackups.automaticKey,
                show: { keyFlow.begin(.show, context: modelContext) },
                enter: { keyFlow.begin(.enter, context: modelContext) },
                usePassphrase: { keyFlow.begin(.usePassphrase, context: modelContext) },
                useDeviceKey: { keyFlow.begin(.useDeviceKey, context: modelContext) },
            )
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Backup Key")
        .inlineNavigationTitle()
        .backupKeyFlows(keyFlow)
    }
}

/// One backup-key action from the tap to its end: the Piru passcode first while App Lock is on,
/// then, once that sheet has closed, the action itself and the sheet it shows.
@Observable
@MainActor
final class BackupKeyFlow {
    enum Sheet: Identifiable {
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

    var sheet: Sheet?
    /// Why the last change failed.
    var failure: String?
    /// The action the passcode sheet let through, carried out once that
    /// sheet has closed.
    @ObservationIgnored private var confirmed: BackupKeyAction?
    private let backups: BackupManager

    init(backups: BackupManager = .shared) {
        self.backups = backups
    }

    /// The failure alert is up; dismissing it clears ``failure``.
    var showsFailure: Bool {
        get { failure != nil }
        set { if !newValue { failure = nil } }
    }

    func begin(_ action: BackupKeyAction, context: ModelContext) {
        if AppLockStore.shared.isEnabled {
            sheet = .passcode(action)
        } else {
            perform(action, context: context)
        }
    }

    /// The passcode sheet let `action` through.
    func confirm(_ action: BackupKeyAction) {
        confirmed = action
    }

    /// A sheet closed: the action its passcode let through runs now.
    func sheetClosed(context: ModelContext) {
        guard let action = confirmed else { return }
        confirmed = nil
        perform(action, context: context)
    }

    func protect(with passphrase: String, context: ModelContext) {
        sheet = nil
        Task(name: "Protect automatic backup with passphrase") {
            await run { try await backups.setAutomaticPassphrase(passphrase, context: context) }
        }
    }

    func enterKey(_ text: String, context: ModelContext) async throws {
        try await backups.enterDeviceKey(text, context: context)
    }

    private func perform(_ action: BackupKeyAction, context: ModelContext) {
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
                await run { try await backups.setAutomaticPassphrase(nil, context: context) }
            }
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

private struct BackupKeyFlows: ViewModifier {
    @Bindable var flow: BackupKeyFlow

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content
            .sheet(item: $flow.sheet, onDismiss: { flow.sheetClosed(context: modelContext) }) { sheet in
                switch sheet {
                case .passphrase:
                    PassphraseSheet { passphrase in flow.protect(with: passphrase, context: modelContext) }
                case let .passcode(action):
                    PasscodeSetupView(purpose: .confirm) { _ in flow.confirm(action) }
                case let .key(text):
                    BackupKeySheet(key: text)
                case .enterKey:
                    EnterBackupKeySheet { text in
                        try await flow.enterKey(text, context: modelContext)
                    }
                }
            }
            .alert("Couldn't Change the Backup Key", isPresented: $flow.showsFailure) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(flow.failure ?? "")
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
                Text("This key opens Piru's encrypted backups. It syncs through iCloud Keychain; keeping your own copy lets you open backups on devices without iCloud Keychain.")
                    .wrappingFooter()
            case .passphrase:
                Text("Your passphrase opens Piru's encrypted backups. Without it, they can't be opened.")
                    .wrappingFooter()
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
                Text("Your journal is in Piru's encrypted backup on this device. It opens once iCloud Keychain syncs the key, or when you enter the key manually.")
                    .wrappingFooter()
            case .needsPassphrase:
                Text("Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.")
                    .wrappingFooter()
            case .importFailed:
                Text("Piru couldn't read the backup on this device. It remains unchanged, and no new backup will replace it until it can be opened.")
                    .wrappingFooter()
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
