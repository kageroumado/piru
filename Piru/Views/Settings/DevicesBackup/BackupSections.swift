import os
import SwiftData
import SwiftUI

/// The Backup screen's list on Apple platforms: what the backups add up to, the
/// places a backup can go, and, while an encrypted one is on, Back Up
/// Now and the Backup Key, and Restore from iCloud Drive… while a backup is there.
struct BackupSections: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var iCloud = ICloudBackupModel()
    /// The restore of the latest iCloud Drive backup, and its result.
    @State private var restore = DataStorageModel()
    @State private var showingStrategyDialog = false
    /// The iCloud Drive backup this device could not open by itself: it asks for its passphrase or
    /// backup key before the merge-or-replace choice.
    @State private var lockedBackup: BackupFileImport.LockedBackup?
    @State private var keyFlow = BackupKeyFlow()
    @State private var decoy = DecoyJournal.shared
    @AppStorage(.syncEnabled) private var syncOn

    var body: some View {
        let encryptedOn = iCloud.isOn || backups.folder.name != nil || backups.server.server != nil
        // While the decoy journal shows, the screen holds nothing that reaches the real
        // journal's device backup or the key that opens it.
        let showsKey = !decoy.isShowing
        // A journal waiting in the encrypted backup has the key's actions refused until it is in.
        let keyOpens = showsKey && backups.pendingRestore == nil
        List {
            BackupStatusSection(
                summary: BackupSummary.current(backups, syncOn: syncOn),
                status: backups.status,
                isSending: backups.server.isSending,
                copyFailures: [backups.folder.failure, backups.server.failure].compactMap(\.self),
            )
            if showsKey, let pending = backups.pendingRestore {
                PendingRestoreSection(pending: pending, enterKey: { keyFlow.begin(.enter, context: modelContext) })
            }
            BackupPlacesSection(iCloud: iCloud)
            EncryptInDeviceBackupSection()
            if iCloud.existingBackupFound {
                ExistingICloudBackupSection(model: iCloud)
            }
            if encryptedOn || iCloud.backupExists || (keyOpens && backups.deviceBackups.contents == .encryptedJournal) {
                BackupActionsSection(
                    showsKey: keyOpens && (encryptedOn || backups.deviceBackups.contents == .encryptedJournal),
                    showsBackUp: encryptedOn,
                    showsRestore: iCloud.backupExists,
                    isRunning: backups.status == .running,
                    isOpeningBackup: restore.isOpeningICloudBackup,
                    onBackUpNow: backUpNow,
                    onRestore: restoreFromICloud,
                )
            }
        }
        .task {
            await iCloud.check()
            await OtherDevices.load()
        }
        .restoreStrategyDialog(isPresented: $showingStrategyDialog, model: restore)
        .backupPassphraseAlert(for: $lockedBackup) { plaintext in
            restore.prepareRestore(plaintext: plaintext)
            showingStrategyDialog = true
        }
        .noticeAlert(restore)
        .backupKeyFlows(keyFlow)
    }

    /// Downloads and opens the latest iCloud Drive backup, then offers the merge-or-replace
    /// choice. A backup this device can't open goes through the same unlock as a picked file first.
    private func restoreFromICloud() {
        guard !restore.isOpeningICloudBackup else { return }
        // Immediate, so the busy flag is set before a second tap can pass the guard.
        Task.immediate(name: "Open iCloud backup for restore") {
            switch await restore.prepareICloudRestore() {
            case .ready: showingStrategyDialog = true
            case let .locked(backup): lockedBackup = backup
            case .failed: break
            }
        }
    }

    private func backUpNow() {
        Task(name: "Back up now") { await backups.backUpNow(context: modelContext) }
    }
}

// MARK: - iCloud Drive

/// The encrypted copy in iCloud Drive: whether it is on, and whether a backup is already there.
@Observable
@MainActor
final class ICloudBackupModel {
    /// iCloud Drive holds a backup of Piru's.
    private(set) var backupExists = false
    /// A backup was in iCloud Drive with the switch off when the screen looked: it is merged or
    /// removed before the switch can turn on, since the next backup replaces it. A backup this
    /// visit's switch wrote is none of that.
    private(set) var existingBackupFound = false
    var mergeFailure: String?

    /// The switch, kept by ``ICloudBackupCopy``, which keeps it observed.
    var isOn: Bool {
        get { BackupManager.shared.iCloud.isEnabled }
        set { BackupManager.shared.iCloud.isEnabled = newValue }
    }

    var isAvailable: Bool {
        ICloudBackupCopy.isAvailable
    }

    /// The Restore Failed alert is up; dismissing it clears ``mergeFailure``.
    var showsMergeFailure: Bool {
        get { mergeFailure != nil }
        set { if !newValue { mergeFailure = nil } }
    }

    func check() async {
        guard isAvailable else { return }
        backupExists = await ICloudBackupCopy.backupExists()
        existingBackupFound = !isOn && backupExists
    }

    /// A removal that fails leaves the row as it was, so the backup still reads as there.
    func remove() async {
        do {
            try await BackupManager.shared.removeICloudBackup()
        } catch {
            Logger.backupManager.error("Removing the iCloud backup failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        backupExists = false
        existingBackupFound = false
    }

    /// Automatic backups turn on only once the backup found in iCloud is in
    /// the journal: the next one replaces that file.
    func merge(context: ModelContext) async {
        do {
            guard try await BackupManager.shared.restoreFromICloud(passphrase: nil, strategy: .merge, context: context)
            else { return }
            BackupManager.shared.iCloud.isEnabled = true
            existingBackupFound = false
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
                DeviceBackupRow(contents: backups.deviceBackups.contents)
            }
            ICloudBackupToggle(model: iCloud)
            FolderBackupRow()
            ServerBackupRow()
        } header: {
            Text("Back Up To")
        } footer: {
            Text(BackupKeyCopy.opensEncryptedBackups)
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}

private struct DeviceBackupRow: View {
    let contents: DeviceBackups.Contents

    var body: some View {
        NavigationLink {
            DeviceBackupPickerView()
        } label: {
            LabeledContent {
                Text(contents.title)
            } label: {
                Label {
                    Text("Device Backup")
                } icon: {
                    Image(systemName: ThisDevice.symbol)
                }
            }
        }
    }
}

/// The iCloud Drive switch. Turned on, by hand or by a merge of the backup found there, it backs
/// up at once.
private struct ICloudBackupToggle: View {
    @Bindable var model: ICloudBackupModel

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Toggle(isOn: $model.isOn) {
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
        .onChange(of: model.isOn) { _, on in
            if on {
                Task(name: "Back up after turning on iCloud Drive") {
                    await BackupManager.shared.runAutomaticBackup(context: modelContext)
                }
            }
        }
    }
}

/// Offered while device backups carry the journal unencrypted.
private struct EncryptInDeviceBackupSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var backups = BackupManager.shared
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        if backups.deviceBackups.contents == .journal, !decoy.isShowing {
            Section {
                Button {
                    Task(name: "Encrypt the journal in device backups") {
                        await backups.setDeviceBackupContents(.encryptedJournal, context: modelContext)
                    }
                } label: {
                    Text("Encrypt It in Device Backup")
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(backups.pendingRestore != nil || backups.deviceBackups.isChangingChoice)
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// A backup already in iCloud Drive while the switch is off: merge it into
/// the journal, or remove it to start fresh.
private struct ExistingICloudBackupSection: View {
    @Bindable var model: ICloudBackupModel

    @Environment(\.modelContext) private var modelContext
    @State private var showingRemoveConfirmation = false
    @State private var showingMergeConfirmation = false

    var body: some View {
        Section {
            Label {
                Text("A backup is already in iCloud Drive")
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
            .confirmationDialog("Merge Backup", isPresented: $showingMergeConfirmation, titleVisibility: .visible) {
                Button("Merge With Current Data") {
                    Task(name: "Merge iCloud backup") { await model.merge(context: modelContext) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Entries from the backup will be added to your current data. Duplicates are skipped. Automatic backups will be turned on.")
            }
            .alert("Restore Failed", isPresented: $model.showsMergeFailure) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.mergeFailure ?? "")
            }

            Button(role: .destructive) {
                showingRemoveConfirmation = true
            } label: {
                Label("Remove Existing Backup", systemImage: "trash")
            }
            .alert("Remove Backup?", isPresented: $showingRemoveConfirmation) {
                Button("Remove", role: .destructive) {
                    Task { await model.remove() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The backup in iCloud Drive will be permanently deleted. This cannot be undone.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Actions

private struct BackupActionsSection: View {
    let showsKey: Bool
    let showsBackUp: Bool
    let showsRestore: Bool
    let isRunning: Bool
    /// The iCloud Drive backup is downloading and opening for a restore.
    let isOpeningBackup: Bool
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
                    HStack {
                        Label("Restore from iCloud Drive…", systemImage: "square.and.arrow.down")
                        if isOpeningBackup {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isOpeningBackup)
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
