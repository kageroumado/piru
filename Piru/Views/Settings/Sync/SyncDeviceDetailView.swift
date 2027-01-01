import SwiftUI

/// One of the journal's devices: what it is, when it was added and last sent anything, and
/// Remove. On this device's own page Remove takes it out of the journal's devices, keeping its
/// journal. While the switch is on, its last update moves as the page stays open.
struct SyncDeviceDetailView: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool
    var displayName: String?
    var sharesName = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage(.syncEnabled) private var isOn
    @State private var removing = false
    private let model = SyncDevicesModel.shared

    private var shownName: String {
        displayName ?? member.displayName
    }

    var body: some View {
        List {
            SyncDeviceDetailHeader(symbol: member.symbol, name: shownName, isThisDevice: isThisDevice)

            Section {
                LabeledContent("Added") {
                    if sharesName {
                        Text(member.addedDate.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text(member.addedDate, format: .dateTime.day().month().year())
                    }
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
                        Text("Remove \(shownName)…")
                    }
                }
                .frame(maxWidth: .infinity)
                .disabled(model.isBusy)
            } footer: {
                if model.actionFailed {
                    SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .inlineNavigationTitle()
        // Your Devices' refresh stops while this page covers it: the page keeps its own.
        .task(id: isOn) {
            await model.load()
            if isOn {
                await SyncPeopleModel.shared.refreshWhileVisible()
            }
        }
        .confirmationDialog(
            isThisDevice
                ? String(localized: "Remove this device from your devices?")
                : String(localized: "Remove \(shownName)?"),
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
                Button("Remove \(shownName)", role: .destructive) {
                    Task(name: "Remove a device") {
                        if await model.remove(member.device) {
                            dismiss()
                        }
                    }
                }
            }
        } message: {
            if isThisDevice {
                Text("Nothing is deleted. This device keeps its journal and stops syncing with your other devices. To sync with them again, add it back.")
            } else {
                Text("It stops receiving journal updates. Entries already on it stay there.")
            }
        }
    }
}

/// The device's symbol, disambiguated name, and "This iPhone" caption at the top of its detail page.
private struct SyncDeviceDetailHeader: View {
    let symbol: String
    let name: String
    let isThisDevice: Bool

    var body: some View {
        Section {
            VStack(spacing: Spacing.md) {
                DeviceSymbolTile(symbol: symbol)
                Text(verbatim: name)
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
