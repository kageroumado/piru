import SwiftData
import SwiftUI

/// Delete Everything, as a screen: what goes from this device and what stays.
/// The button runs ``DataStorageModel/deleteAllData(context:)``.
struct DeleteEverythingView: View {
    let model: DataStorageModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(.syncEnabled) private var syncOn

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Delete everything on this device?")
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }

                Section {
                    DeleteScopeRow(
                        title: "Your journal, profiles, medications, inventory, and quick-log shortcuts",
                        detail: "Includes Saved Copies and your encrypted iCloud Drive backup. Folder Backup turns off, leaving its last file in the folder. Your Apple Watch clears its copy when it reconnects.",
                    )
                    PublicLinksRow()
                } header: {
                    Text("Deleted on This Device")
                }

                SharingEndsSection()

                NotAffectedSection(otherDevices: OtherDevices.count(syncOn: syncOn))

                Section {
                    Button(role: .destructive) {
                        dismiss()
                        Task { await model.deleteAllData(context: modelContext) }
                    } label: {
                        Text("Delete Everything")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(model.isDeleting)
                    .listRowBackground(CardBackground())
                }
            }
            .themedPage()
            .inlineNavigationTitle()
            .task {
                await OtherDevices.load()
                await SyncPeopleModel.shared.load()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
    }
}

/// The journal's public web links, which are deleted from their servers with it. A server that
/// can't be reached now is asked again later (``PublicShareService/resume(directory:)``).
private struct PublicLinksRow: View {
    @Environment(\.modelContext) private var modelContext
    @State private var count = 0

    var body: some View {
        Group {
            if count > 0 {
                DeleteScopeRow(
                    title: "Your ^[\(count) public web link](inflect: true)",
                    detail: "Deleted from the server too, so they stop opening. A server that can't be reached now is asked again later.",
                )
            }
        }
        .task { count = PublicShareService.shared.links(in: modelContext).count }
    }
}

/// The people sharing ends with when the journal's only device deletes it: those the owner's
/// journal is shared with or offered to, and those whose journals it reads. With other devices
/// on the journal they go on sharing, and the section stays away.
private struct SharingEndsSection: View {
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        let names = names
        if !names.isEmpty {
            Section {
                Text(names.formatted(.list(type: .and)))
                    .listRowBackground(CardBackground())
            } header: {
                Text("Sharing Ends With")
            }
        }
    }

    private var names: [String] {
        let status = SyncPeopleModel.shared.status
        guard directory.showsSyncedOwnerJournal, status.ownerDevices <= 1 else { return [] }
        return Set(status.sharedWith).union(status.pending.keys).union(status.sharers)
            .compactMap { directory.person(id: $0)?.profile.name }
            .sorted()
    }
}

private struct NotAffectedSection: View {
    let otherDevices: Int

    var body: some View {
        Section {
            if otherDevices > 0 {
                DeleteScopeRow(
                    title: "Your ^[\(otherDevices) other device](inflect: true)",
                    detail: "This device stops sending to them first. Exported files, Apple Health records, and Device Backup stay too.",
                )
            } else {
                DeleteScopeRow(
                    title: "Exported files, Apple Health records, and Device Backup",
                    detail: nil,
                )
            }
        } header: {
            Text("Not Affected")
        }
    }
}

private struct DeleteScopeRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if let detail {
                Text(detail).captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// How many devices besides this one hold the owner's journal, as far as the
/// device list last loaded knows: none while Send & Receive Journal is off.
enum OtherDevices {
    /// Reads the device list, which only Your Devices loads otherwise.
    static func load() async {
        guard ProfileDirectory.shared.showsSyncedOwnerJournal, SyncCoordinator.isEnabled else { return }
        await SyncDevicesModel.shared.load()
    }

    /// The journal's other devices. `syncOn` is the switch as the caller observes it
    /// (`@AppStorage(.syncEnabled)`): the defaults it lives in are not observed.
    static func count(syncOn: Bool) -> Int {
        guard ProfileDirectory.shared.showsSyncedOwnerJournal, syncOn else { return 0 }
        return max(SyncDevicesModel.shared.devices.count - 1, 0)
    }
}
