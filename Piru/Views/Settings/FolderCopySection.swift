import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Data & Backup's folder copy: the automatic backup written into a folder the
/// user picks as well, Piru's own in Files or a cloud app's, for a shortcut or
/// that app to carry further. Android backs up to a folder its own way
/// (FolderBackupSection) and shows this section nowhere.
struct FolderCopySection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var manager = BackupManager.shared
    @State private var showingPicker = false
    /// A picked folder that already holds a backup, until the user says what
    /// happens to it.
    @State private var pendingFolder: PickedFolder?
    @State private var failure: String?

    struct PickedFolder {
        let url: URL
        let bookmark: Data
        let name: String
        let contents: BackupManager.FolderContents
    }

    var body: some View {
        Section {
            if let name = manager.backupFolderName {
                LabeledContent {
                    Text(name).foregroundStyle(Theme.secondaryLabel)
                } label: {
                    Label("Folder", systemImage: "folder")
                }
                .listRowBackground(CardBackground())

                FolderCopyStatusRow(manager: manager).listRowBackground(CardBackground())

                Button {
                    Task(name: "Back up to the folder now") { await manager.backUpNow(context: modelContext) }
                } label: {
                    Label("Back Up Now", systemImage: "arrow.clockwise")
                }
                .disabled(manager.status == .running)
                .listRowBackground(CardBackground())

                Button { showingPicker = true } label: {
                    Label("Choose Another Folder…", systemImage: "folder.badge.plus")
                }
                .listRowBackground(CardBackground())

                Button(role: .destructive) { manager.forgetBackupFolder() } label: {
                    Label("Turn Off Folder Backup", systemImage: "xmark.circle")
                }
                .listRowBackground(CardBackground())
            } else {
                Button { showingPicker = true } label: {
                    Label("Back Up to a Folder…", systemImage: "folder.badge.plus")
                }
                .listRowBackground(CardBackground())
            }
        } footer: {
            if manager.backupFolderName == nil {
                Text("Piru can also save the same encrypted backup to a folder you pick, in Files or a cloud app like Nextcloud or Dropbox, each time you leave the app. The **Back Up Piru** shortcut makes the same file for an automation.")
            } else {
                Text("Saved each time you leave the app, sealed with the same key as your iCloud backup. Turning this off leaves the last backup in the folder.")
            }
        }
        .fileImporter(isPresented: $showingPicker, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }
            Task(name: "Pick a backup folder") { await picked(url) }
        }
        .confirmationDialog(
            "This Folder Holds a Piru Backup",
            isPresented: pendingBinding,
            titleVisibility: .visible,
            presenting: pendingFolder,
        ) { folder in
            if folder.contents == .ownBackup {
                Button("Merge It, Then Back Up Here") {
                    Task(name: "Merge the folder's backup") { await merge(folder) }
                }
            }
            Button("Replace It", role: .destructive) {
                Task(name: "Back up to the picked folder") { await use(folder) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { folder in
            if folder.contents == .ownBackup {
                Text("Backing up here replaces it. Merge it first to keep entries it has and your journal lacks.")
            } else {
                Text("This device's key doesn't open it, and backing up here replaces it. To keep its entries, import it first with Import….")
            }
        }
        .alert("Backup", isPresented: failureBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var pendingBinding: Binding<Bool> {
        Binding(get: { pendingFolder != nil }, set: { if !$0 { pendingFolder = nil } })
    }

    private var failureBinding: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    /// The picker's grant lasts while the URL's access is open: the bookmark is
    /// made and the folder read inside it.
    private func picked(_ url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark: Data
        do {
            bookmark = try BackupManager.bookmark(for: url)
        } catch {
            failure = error.localizedDescription
            return
        }
        // While the decoy shows, nothing is written to the folder and nothing
        // in it is read: it may hold the user's own backup.
        let contents: BackupManager.FolderContents = manager.writesBackupFolder ? await BackupManager.contents(of: url) : .empty
        let folder = PickedFolder(url: url, bookmark: bookmark, name: BackupManager.folderName(of: url), contents: contents)
        if folder.contents == .empty {
            await use(folder)
        } else {
            pendingFolder = folder
        }
    }

    private func use(_ folder: PickedFolder) async {
        await manager.setBackupFolder(bookmark: folder.bookmark, name: folder.name, context: modelContext)
    }

    /// The folder's backup joins the journal before this device's copy replaces it.
    private func merge(_ folder: PickedFolder) async {
        let accessing = folder.url.startAccessingSecurityScopedResource()
        defer { if accessing { folder.url.stopAccessingSecurityScopedResource() } }
        do {
            let file = folder.url.appendingPathComponent(BackupManager.backupFilename)
            guard try await manager.restore(fromFileAt: file, passphrase: nil, strategy: .merge, context: modelContext) else { return }
            DataExportImport.refreshLiveStores(container: modelContext.container)
        } catch {
            failure = error.localizedDescription
            return
        }
        await use(folder)
    }
}

private struct FolderCopyStatusRow: View {
    let manager: BackupManager

    var body: some View {
        if manager.status == .running {
            Label { Text("Backing up…") } icon: { ProgressView() }
                .foregroundStyle(Theme.secondaryLabel)
        } else if let failure = manager.folderFailure {
            Label { Text("Last backup failed: \(failure)") } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
            }
            .font(.footnote)
        } else {
            LabeledContent {
                if let date = manager.lastFolderBackupDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("Never").foregroundStyle(Theme.secondaryLabel)
                }
            } label: {
                Label("Last Backup", systemImage: "clock.arrow.circlepath")
            }
        }
    }
}
