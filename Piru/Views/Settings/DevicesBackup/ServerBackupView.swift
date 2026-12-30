import SwiftData
import SwiftUI

/// Backup ▸ Encrypted on Your Server: opens ``ServerBackupView``, valued by the server in use.
struct ServerBackupRow: View {
    @State private var backup = BackupManager.shared.server

    var body: some View {
        NavigationLink {
            ServerBackupView()
        } label: {
            LabeledContent {
                if let server = backup.server {
                    Text(verbatim: server.name)
                } else {
                    Text("Off")
                }
            } label: {
                Label("Encrypted on Your Server", systemImage: "server.rack")
            }
        }
    }
}

/// The server backup's own screen: connecting to a server, and once connected its last backup,
/// restoring from it, and turning it off.
struct ServerBackupView: View {
    @State private var backup = BackupManager.shared.server
    @State private var setup = ServerBackupSetup()

    var body: some View {
        List {
            if let server = backup.server, !setup.isChanging {
                ConnectedServerSection(backup: backup, server: server, onChange: { setup.change(server) })
            } else {
                ServerAddressSection(setup: setup)
            }
        }
        .themedPage()
        .navigationTitle("Encrypted on Your Server")
        .inlineNavigationTitle()
        .serverBackupSetup(setup)
    }
}

// MARK: - Connecting

/// The address and sign-in being typed, and the server they lead to until a backup already there
/// is settled.
@Observable
@MainActor
final class ServerBackupSetup {
    var address = ""
    var user = ""
    var password = ""
    /// The form shows although a server is connected.
    private(set) var isChanging = false
    private(set) var isWorking = false
    private(set) var problem: String?
    /// A server that already holds a backup: the user says what happens to it.
    var occupied: ServerBackup.Found?
    /// A server ready to be backed up to.
    private(set) var ready: ServerBackup.Found?

    var canConnect: Bool {
        !isWorking && ![address, user, password].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    func change(_ server: BackupServer) {
        address = server.folder.absoluteString
        user = server.user
        password = ""
        problem = nil
        isChanging = true
    }

    /// Back to the connected server, as it was.
    func keepServer() {
        password = ""
        problem = nil
        isChanging = false
    }

    func connect() {
        guard canConnect else { return }
        problem = nil
        isWorking = true
        Task(name: "Connect to the backup server") {
            defer { isWorking = false }
            do {
                let found = try await BackupManager.shared.server.find(
                    address: address, user: user.trimmingCharacters(in: .whitespaces), password: password,
                )
                if found.backup == nil { ready = found } else { occupied = found }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// The backup that was there is merged, or is to be replaced.
    func settle(_ found: ServerBackup.Found) {
        occupied = nil
        ready = found
    }

    /// Backs up to the server from now on, and writes the first backup.
    func start(_ found: ServerBackup.Found, passphrase: String?, context: ModelContext) async {
        ready = nil
        do {
            #if os(Android)
                if let passphrase { try FolderBackupManager.shared.setPassphrase(passphrase) }
            #endif
            try BackupManager.shared.server.use(found)
        } catch {
            problem = error.localizedDescription
            return
        }
        password = ""
        isChanging = false
        await ServerBackupRun.now(context: context)
    }

    func abandon() {
        ready = nil
        occupied = nil
    }

    func fail(_ message: String) {
        problem = message
    }
}

/// A backup run asked for by hand, by the manager that seals this platform's backups.
@MainActor
private enum ServerBackupRun {
    static func now(context: ModelContext) async {
        #if os(Android)
            await FolderBackupManager.shared.run(context: context, force: true)
        #else
            await BackupManager.shared.backUpNow(context: context)
        #endif
    }

    static var isSealing: Bool {
        #if os(Android)
            FolderBackupManager.shared.status == .running
        #else
            BackupManager.shared.status == .running
        #endif
    }

    /// Why the last run had nothing to send.
    static var sealFailure: String? {
        #if os(Android)
            FolderBackupManager.shared.sealFailure
        #else
            if case let .failed(message) = BackupManager.shared.status { message } else { nil }
        #endif
    }

    /// Backups here are sealed with a passphrase, and none is set yet.
    static var needsPassphrase: Bool {
        #if os(Android)
            FolderBackupManager.shared.needsPassphrase
        #else
            false
        #endif
    }
}

private struct ServerAddressSection: View {
    @Bindable var setup: ServerBackupSetup

    var body: some View {
        Section {
            TextField(text: $setup.address, prompt: Text(verbatim: "backup.example.org")) {
                Text("Address")
            }
            .accessibilityLabel(Text("Address"))
            .accessibilityIdentifier("serverBackup.address")
            .neverAutocapitalize()
            .autocorrectionDisabled()
            #if os(iOS)
                .keyboardType(.URL)
                .textContentType(.URL)
            #endif
            TextField("Username", text: $setup.user)
                .accessibilityLabel(Text("Username"))
                .accessibilityIdentifier("serverBackup.username")
                .neverAutocapitalize()
                .autocorrectionDisabled()
            #if os(iOS)
                .textContentType(.username)
            #endif
            SecureField("Password", text: $setup.password)
                .accessibilityLabel(Text("Password"))
                .accessibilityIdentifier("serverBackup.password")
            #if os(iOS)
                .textContentType(.password)
            #endif
                .submitLabel(.go)
                .onSubmit { setup.connect() }
        } footer: {
            Text("Any WebDAV server works: Nextcloud, a NAS, or [piru-backup](https://github.com/kageroumado/piru-backup), which you can run yourself. Your journal is encrypted before it leaves this device, and the server can't read it.")
                .wrappingFooter()
        }
        .disabled(setup.isWorking)
        .listRowBackground(CardBackground())

        Section {
            Button {
                setup.connect()
            } label: {
                if setup.isWorking {
                    Label { Text("Checking…") } icon: { ProgressView() }
                } else {
                    Text("Connect")
                }
            }
            .disabled(!setup.canConnect)
            if setup.isChanging {
                Button("Cancel", role: .cancel) { setup.keepServer() }
            }
        } footer: {
            if let problem = setup.problem {
                Text(problem).foregroundStyle(.red)
                    .wrappingFooter()
            }
        }
        .disabled(setup.isWorking)
        .listRowBackground(CardBackground())
    }
}

private extension View {
    /// What connecting asks: what happens to a backup already on the server, what opens it, and
    /// the passphrase to seal backups with where there is no backup key.
    func serverBackupSetup(_ setup: ServerBackupSetup) -> some View {
        modifier(ServerBackupQuestions(setup: setup))
    }
}

private struct ServerBackupQuestions: ViewModifier {
    @Bindable var setup: ServerBackupSetup

    @Environment(\.modelContext) private var modelContext
    /// The server's backup, until the passphrase or key that opens it is in.
    @State private var lockedBackup: BackupFileImport.LockedBackup?
    /// The server whose backup is being merged.
    @State private var merging: ServerBackup.Found?
    @State private var showingPassphraseSheet = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "This Server Holds a Piru Backup", isPresented: occupiedBinding, titleVisibility: .visible,
                presenting: setup.occupied,
            ) { found in
                Button("Merge It, Then Back Up Here") { merge(found) }
                Button("Replace It", role: .destructive) { setup.settle(found) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Backing up here replaces the existing backup. Merge first to keep entries that are only in the backup. If another device backs up here, use a separate folder or account for this device.")
            }
            .backupPassphraseAlert(for: $lockedBackup) { unlocked in
                Task(name: "Merge the server's backup") { await merge(unlocked) }
            }
            .onChange(of: setup.ready?.server) { _, server in
                guard server != nil, let found = setup.ready else { return }
                if ServerBackupRun.needsPassphrase {
                    showingPassphraseSheet = true
                } else {
                    start(found, passphrase: nil)
                }
            }
            .sheet(isPresented: $showingPassphraseSheet, onDismiss: { setup.abandon() }, content: {
                PassphraseSheet { passphrase in
                    if let found = setup.ready { start(found, passphrase: passphrase) }
                    showingPassphraseSheet = false
                }
            })
    }

    private var occupiedBinding: Binding<Bool> {
        Binding(get: { setup.occupied != nil }, set: { if !$0 { setup.occupied = nil } })
    }

    private func start(_ found: ServerBackup.Found, passphrase: String?) {
        Task(name: "Start backing up to the server") {
            await setup.start(found, passphrase: passphrase, context: modelContext)
        }
    }

    private func merge(_ found: ServerBackup.Found) {
        guard let envelope = found.backup else { return }
        do {
            let kind = try BackupCrypto.inspect(envelope).kind
            merging = found
            lockedBackup = BackupFileImport.LockedBackup(envelope: envelope, needsPassphrase: kind == .passphrase)
        } catch {
            setup.fail(error.localizedDescription)
        }
    }

    /// The server's backup joins the journal before this device's copy replaces it.
    private func merge(_ unlocked: BackupFileImport.Unlocked) async {
        guard let found = merging else { return }
        merging = nil
        do {
            guard try await BackupRestore.restore(
                plaintext: unlocked.plaintext, strategy: .merge, context: modelContext,
                sealedWithOwnKey: unlocked.sealedWithOwnKey,
            ) else { return }
            DataExportImport.refreshLiveStores(container: modelContext.container)
            setup.settle(found)
        } catch {
            setup.fail(DataExportImport.importErrorMessage(for: error))
        }
    }
}

// MARK: - Connected

private struct ConnectedServerSection: View {
    let backup: ServerBackup
    let server: BackupServer
    let onChange: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var restore = DataStorageModel()
    @State private var lockedBackup: BackupFileImport.LockedBackup?
    @State private var showingStrategyDialog = false
    @State private var isOpening = false

    private var isRunning: Bool {
        backup.isSending || ServerBackupRun.isSealing
    }

    var body: some View {
        Section {
            LabeledContent {
                Text(verbatim: server.name).foregroundStyle(Theme.secondaryLabel)
            } label: {
                Label("Server", systemImage: "server.rack")
            }

            BackupCopyStatusRow(
                isRunning: isRunning, failure: backup.failure ?? ServerBackupRun.sealFailure, last: backup.lastBackupDate,
            )

            Button {
                Task(name: "Back up to the server now") { await ServerBackupRun.now(context: modelContext) }
            } label: {
                Label("Back Up Now", systemImage: "arrow.clockwise")
            }
            .disabled(isRunning)

            Button(action: openBackup) {
                HStack {
                    Label("Restore from Your Server…", systemImage: "square.and.arrow.down")
                    if isOpening {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isOpening)
            // On one row, never on the section: a presentation on a `Section` is made once per
            // row, and the copies collide.
            .backupPassphraseAlert(for: $lockedBackup) { unlocked in
                restore.prepareRestore(unlocked)
                showingStrategyDialog = true
            }
            .restoreStrategyDialog(isPresented: $showingStrategyDialog, model: restore)
            .noticeAlert(restore)

            Button(action: onChange) {
                Label("Change Server…", systemImage: "pencil")
            }

            Button(role: .destructive) {
                backup.forget()
                #if os(Android)
                    FolderBackupManager.shared.destinationTurnedOff()
                #endif
            } label: {
                Label("Turn Off Server Backup", systemImage: "xmark.circle")
            }
        } footer: {
            Text("Saved each time you leave the app, encrypted on this device first. Turning this off leaves the last backup on the server.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }

    private func openBackup() {
        guard !isOpening else { return }
        isOpening = true
        Task(name: "Open the server's backup") {
            defer { isOpening = false }
            do {
                let envelope = try await backup.backupOnServer()
                let kind = try BackupCrypto.inspect(envelope).kind
                lockedBackup = BackupFileImport.LockedBackup(envelope: envelope, needsPassphrase: kind == .passphrase)
            } catch {
                restore.notice = DataStorageModel.Notice(
                    title: String(localized: "Restore Failed"), message: error.localizedDescription,
                )
            }
        }
    }
}
