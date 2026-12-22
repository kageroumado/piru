import SwiftUI

/// One of the journal's devices: what it is, when it was added and last sent anything, and
/// Remove. On this device's own page Remove takes it out of the journal's devices, keeping its
/// journal.
struct SyncDeviceDetailView: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var model = SyncDevicesModel.shared

    var body: some View {
        List {
            Section {
                VStack(spacing: Spacing.md) {
                    DeviceSymbolTile(symbol: member.symbol)
                    Text(verbatim: member.displayName)
                        .font(.title3.weight(.semibold))
                    if isThisDevice {
                        Text(ThisDevice.title)
                            .captionSecondary()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.md)
            }
            .listRowBackground(Color.clear)

            Section {
                LabeledContent("Added") {
                    Text(member.addedDate, format: .dateTime.day().month().year())
                }
                if let heard = isThisDevice ? model.lastPass : model.lastHeard[member.device] {
                    LabeledContent("Last Update") {
                        Text(heard, format: .relative(presentation: .named))
                    }
                }
            }
            .listRowBackground(CardBackground())

            Section {
                Button(role: .destructive) {
                    removing = true
                } label: {
                    if isThisDevice {
                        Text("Remove This Device…")
                    } else {
                        Text("Remove \(member.displayName)…")
                    }
                }
                .frame(maxWidth: .infinity)
                .disabled(model.isBusy)
            } footer: {
                if model.actionFailed {
                    SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .inlineNavigationTitle()
        .confirmationDialog(
            isThisDevice
                ? String(localized: "Remove this device from your devices?")
                : String(localized: "Remove \(member.displayName)?"),
            isPresented: $removing, titleVisibility: .visible,
        ) {
            if isThisDevice {
                Button("Remove This Device", role: .destructive) {
                    Task(name: "Remove this device") {
                        if await model.reset() {
                            dismiss()
                        }
                    }
                }
            } else {
                Button("Remove \(member.displayName)", role: .destructive) {
                    Task(name: "Remove a device") {
                        if await model.remove(member.device) {
                            dismiss()
                        }
                    }
                }
            }
        } message: {
            if isThisDevice {
                Text("Nothing is deleted. This device keeps its journal and stops exchanging it with your other devices. To use it with them again, add it back.")
            } else {
                Text("It stops getting changes to your journal. Entries already on it stay there.")
            }
        }
    }
}

/// The device's symbol on a tile in the accent's tint.
private struct DeviceSymbolTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.title.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(width: 64, height: 64)
            .background(Theme.accent.opacity(0.14), in: .rect(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
    }
}
