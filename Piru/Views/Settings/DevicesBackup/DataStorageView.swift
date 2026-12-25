import SwiftData
import SwiftUI

/// Devices & Backup: where the journal is (this device, the owner's other
/// devices, a backup), the files that carry it in and out, the copies Piru
/// set aside, and Delete Everything.
///
/// The first group answers "where is my journal?", each row with its state. The work that takes time or
/// can fail lives in ``DataStorageModel``.
struct DataStorageView: View {
    @Environment(\.profileDirectory) private var directory
    @State private var model = DataStorageModel()
    @State private var storage = StoredCountsModel()
    @State private var showingDelete = false

    var body: some View {
        List {
            OtherPlatformsTipSection()
            SyncAccountOfferSection()
            WhereSection(storage: storage, offersSync: directory.showsSyncedOwnerJournal)
            JournalFilesSection(model: model)
            ProtectionSection(model: model, offersServer: directory.showsSyncedOwnerJournal && SyncCoordinator.relayShips)
            DeleteEverythingRow(onDelete: { showingDelete = true })
                .disabled(model.isDeleting || model.isGenerating)
        }
        .themedPage()
        .navigationTitle("Devices & Backup")
        .inlineNavigationTitle()
        .task { await model.loadRecoverable() }
        .sheet(isPresented: $showingDelete) {
            DeleteEverythingView(model: model)
        }
        .noticeAlert(model)
    }
}

/// Contextual first-moment tip (discoverability.md #4): surfaces piruapp.com
/// and Android/Mac downloads inside Devices & Backup before other devices sync.
private struct OtherPlatformsTipSection: View {
    @Environment(\.openURL) private var openURL
    @State private var tips = ContextualTipStore.shared
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        let hasOtherDevice = !devices.otherDevices.isEmpty || devices.accountDevices > 0
        if tips.shouldShowOtherPlatformsLink(hasSyncedOtherDevice: hasOtherDevice) {
            Section {
                ContextualTipBanner(
                    tip: .otherPlatformsLink,
                    onAction: {
                        tips.dismiss(.otherPlatformsLink)
                        if let url = URL(string: "https://piruapp.com/") {
                            openURL(url)
                        }
                    },
                    onDismiss: {
                        tips.dismiss(.otherPlatformsLink)
                    },
                )
            }
            .listRowBackground(CardBackground())
        }
    }
}

// MARK: - Where the journal is

/// This device, the owner's other devices, and the backup, each valued by
/// its state.
private struct WhereSection: View {
    let storage: StoredCountsModel
    let offersSync: Bool

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Section {
            NavigationLink {
                ThisDeviceStorageView(storage: storage)
            } label: {
                LabeledContent {
                    Text("^[\(storage.counts.doses) entry](inflect: true)")
                        // Counted on appearance and after each dose-log commit (an import, a
                        // restore or Delete Everything moves it). On the row's own view, since
                        // Android runs no task attached to a section.
                        .task(id: DoseLogService.shared.revision) {
                            storage.refresh(context: modelContext)
                        }
                } label: {
                    Label { Text(ThisDevice.title) } icon: { Image(systemName: ThisDevice.symbol) }
                }
            }

            if offersSync {
                YourDevicesLink()
            }

            NavigationLink {
                BackupView()
            } label: {
                LabeledContent {
                    BackupRowValue()
                } label: {
                    Label("Backup", systemImage: "icloud")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Saved copies and protection

private struct ProtectionSection: View {
    let model: DataStorageModel
    /// The owner's synced journal is on screen, so the server it syncs through is theirs to choose.
    let offersServer: Bool

    var body: some View {
        Section {
            NavigationLink {
                SavedCopiesView(model: model)
            } label: {
                LabeledContent {
                    if !model.loadingRecoverable {
                        Text("\(model.recoverable.count)")
                    }
                } label: {
                    Label("Saved Copies", systemImage: "clock.arrow.circlepath")
                }
            }

            NavigationLink {
                JournalProtectionView()
            } label: {
                Label("How Your Journal Is Protected", systemImage: "lock.shield")
            }

            if offersServer {
                SyncServerLink()
            }
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Delete

private struct DeleteEverythingRow: View {
    let onDelete: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: onDelete) {
                Label {
                    Text("Delete Everything…")
                } icon: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
            }
            .listRowBackground(CardBackground())
        }
    }
}
