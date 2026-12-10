import SwiftData
import SwiftUI

/// The Backup screen's list on Apple platforms: what the backups add up to, the
/// three places a backup can go, and, while an encrypted one is on, Back Up
/// Now, Restore Latest Backup… and the Backup Key.
struct BackupSections: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var iCloud = ICloudBackupModel()
    /// The restore of the latest iCloud Drive backup, and its result.
    @State private var restore = DataStorageModel()
    @State private var showingStrategyDialog = false
    @State private var keyRequest: BackupKeyAction?
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        let encryptedOn = iCloud.isOn || backups.backupFolderName != nil
        // While the decoy journal shows, the screen holds nothing that reaches the real
        // journal's device backup or the key that opens it.
        let showsKey = !decoy.isShowing
        List {
            BackupStatusSection(
                summary: BackupSummary.current(backups),
                status: backups.status,
                folderFailure: backups.folderFailure,
            )
            if showsKey, let pending = backups.pendingRestore {
                PendingRestoreSection(pending: pending, enterKey: { keyRequest = .enter })
            }
            BackupPlacesSection(iCloud: iCloud)
            EncryptInDeviceBackupSection()
            if iCloud.existingBackupFound {
                ExistingICloudBackupSection(model: iCloud)
            }
            if encryptedOn || (showsKey && backups.deviceBackupContents == .encryptedJournal) {
                BackupActionsSection(
                    showsKey: showsKey,
                    showsBackUp: encryptedOn,
                    showsRestore: encryptedOn && iCloud.backupExists,
                    isRunning: backups.status == .running,
                    onBackUpNow: backUpNow,
                    onRestore: {
                        restore.prepareICloudRestore()
                        showingStrategyDialog = true
                    },
                )
            }
        }
        .task { await iCloud.check() }
        .restoreStrategyDialog(isPresented: $showingStrategyDialog, model: restore)
        .noticeAlert(restore)
        .backupKeyFlows($keyRequest)
    }

    private func backUpNow() {
        Task(name: "Back up now") { await backups.backUpNow(context: modelContext) }
    }
}

// MARK: - iCloud Drive

/// The encrypted copy in iCloud Drive: whether it is on, and whether a backup
/// is already there. The switch's state is kept here as well as in the
/// defaults, so the screen redraws when it moves.
@Observable
@MainActor
final class ICloudBackupModel {
    private(set) var isOn: Bool
    /// iCloud Drive holds a backup of Piru's.
    private(set) var backupExists = false
    var mergeFailure: String?

    init() {
        isOn = BackupManager.shared.autoICloudEnabled
    }

    var isAvailable: Bool {
        BackupManager.shared.iCloudAvailable
    }

    /// A backup is in iCloud Drive while the switch is off: it is merged or
    /// removed before the switch can turn on, since the next backup replaces it.
    var existingBackupFound: Bool {
        !isOn && backupExists
    }

    func check() async {
        guard isAvailable else { return }
        backupExists = await BackupManager.iCloudBackupExists()
    }

    func setOn(_ on: Bool, context: ModelContext) {
        BackupManager.shared.autoICloudEnabled = on
        isOn = on
        if on { Task { await BackupManager.shared.runAutomaticBackup(context: context) } }
    }

    func remove() async {
        try? await BackupManager.shared.removeICloudBackup()
        backupExists = false
    }

    /// Automatic backups turn on only once the backup found in iCloud is in
    /// the journal: the next one replaces that file.
    func merge(context: ModelContext) async {
        do {
            guard try await BackupManager.shared.restoreFromICloud(passphrase: nil, strategy: .merge, context: context)
            else { return }
            BackupManager.shared.autoICloudEnabled = true
            isOn = true
        } catch {
            mergeFailure = error.localizedDescription
        }
    }
}

// MARK: - Back Up To

private struct BackupPlacesSection: View {
    let iCloud: ICloudBackupModel

    @State private var backups = BackupManager.shared
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        Section {
            // While the decoy journal shows, nothing here may say how the
            // real journal is in device backups.
            if !decoy.isShowing {
                DeviceBackupRow(contents: backups.deviceBackupContents)
            }
            ICloudBackupToggle(model: iCloud)
            FolderBackupRow()
        } header: {
            Text("Back Up To")
        } footer: {
            Text("Encrypted backups open only with your Backup Key.")
        }
        .listRowBackground(CardBackground())
    }
}

private struct DeviceBackupRow: View {
    let contents: BackupManager.DeviceBackupContents

    var body: some View {
        NavigationLink {
            DeviceBackupPickerView()
        } label: {
            LabeledContent {
                Text(contents.title)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Device Backup")
                        if contents == .journal {
                            Text("Apple can read it in iCloud unless Advanced Data Protection is on.")
                                .captionSecondary()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } icon: {
                    Image(systemName: ThisDevice.symbol)
                }
            }
        }
    }
}

private struct ICloudBackupToggle: View {
    let model: ICloudBackupModel

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Toggle(isOn: Binding(get: { model.isOn }, set: { model.setOn($0, context: modelContext) })) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Encrypted in iCloud Drive")
                    if !model.isAvailable {
                        Text("Sign in to iCloud and turn on iCloud Drive to enable automatic encrypted backups.")
                            .captionSecondary()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: "icloud")
            }
        }
        .tint(Theme.accent)
        .disabled(!model.isAvailable || model.existingBackupFound)
    }
}

/// Offered while device backups carry the journal unencrypted.
private struct EncryptInDeviceBackupSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        if backups.deviceBackupContents == .journal, !decoy.isShowing {
            Section {
                Button {
                    Task(name: "Encrypt the journal in device backups") {
                        await backups.setDeviceBackupContents(.encryptedJournal, context: modelContext)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Encrypt It in Device Backup").foregroundStyle(Theme.accent)
                        Text("Same backup. Only your Backup Key opens it.").captionSecondary()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(backups.pendingRestore != nil || backups.isChangingDeviceBackupChoice)
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// A backup already in iCloud Drive while the switch is off: merge it into
/// the journal, or remove it to start fresh.
private struct ExistingICloudBackupSection: View {
    let model: ICloudBackupModel

    @Environment(\.modelContext) private var modelContext
    @State private var showingRemoveConfirmation = false
    @State private var showingMergeConfirmation = false

    var body: some View {
        Section {
            Label {
                Text("An existing iCloud backup was found")
            } icon: {
                Image(systemName: "icloud.fill")
                    .foregroundStyle(Theme.accent)
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)

            Button {
                showingMergeConfirmation = true
            } label: {
                Label("Merge With Current Data", systemImage: "arrow.triangle.merge")
            }

            Button(role: .destructive) {
                showingRemoveConfirmation = true
            } label: {
                Label("Remove Existing Backup", systemImage: "trash")
            }
        }
        .listRowBackground(CardBackground())
        .alert("Remove Backup?", isPresented: $showingRemoveConfirmation) {
            Button("Remove", role: .destructive) {
                Task { await model.remove() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The existing iCloud backup will be permanently deleted. This cannot be undone.")
        }
        .confirmationDialog("Merge Backup", isPresented: $showingMergeConfirmation, titleVisibility: .visible) {
            Button("Merge With Current Data") {
                Task(name: "Merge iCloud backup") { await model.merge(context: modelContext) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Entries from the backup will be added to your current data. Duplicates are skipped. Automatic backups will be turned on.")
        }
        .alert("Restore Failed", isPresented: Binding(
            get: { model.mergeFailure != nil },
            set: { if !$0 { model.mergeFailure = nil } },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.mergeFailure ?? "")
        }
    }
}

// MARK: - Actions

private struct BackupActionsSection: View {
    let showsKey: Bool
    let showsBackUp: Bool
    let showsRestore: Bool
    let isRunning: Bool
    let onBackUpNow: () -> Void
    let onRestore: () -> Void

    var body: some View {
        Section {
            if showsBackUp {
                Button(action: onBackUpNow) {
                    Label("Back Up Now", systemImage: "clock.arrow.circlepath")
                }
                .disabled(isRunning)
            }
            if showsRestore {
                Button(action: onRestore) {
                    Label("Restore Latest Backup…", systemImage: "square.and.arrow.down")
                }
            }
            if showsKey {
                NavigationLink {
                    BackupKeyView()
                } label: {
                    Label("Backup Key", systemImage: "key.horizontal")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}
