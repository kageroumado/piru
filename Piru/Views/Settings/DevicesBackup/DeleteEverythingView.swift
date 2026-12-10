import SwiftData
import SwiftUI

/// Delete Everything, as a screen: what goes from this device and what stays.
/// The button runs ``DataStorageModel/deleteAllData(context:)``.
struct DeleteEverythingView: View {
    let model: DataStorageModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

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
                        detail: "Also Saved Copies and the encrypted backup in iCloud Drive. Encrypted in a Folder turns off, and its last file stays in the folder. Your Watch clears its copy when it reconnects.",
                    )
                } header: {
                    Text("Deleted on This Device")
                }

                NotAffectedSection(otherDevices: OtherDevices.count)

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
        guard ProfileDirectory.shared.offersSync, SyncCoordinator.isEnabled else { return }
        await SyncDevicesModel.shared.load()
    }

    static var count: Int {
        guard ProfileDirectory.shared.offersSync, SyncCoordinator.isEnabled else { return 0 }
        return max(SyncDevicesModel.shared.devices.count - 1, 0)
    }
}
