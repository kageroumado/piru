import SwiftUI

/// Settings ▸ Data & Backup ▸ Sync, while sync is on: this journal's devices, with Remove on each
/// other one, the two ways to bring in another device, and Reset Sync.
struct SyncDevicesSection: View {
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncDevicesModel.shared
    @State private var removing: SyncMembershipRecord.Member?
    @State private var resetting = false
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false

    var body: some View {
        if syncOn {
            devices
        }
    }

    private var devices: some View {
        Section {
            ForEach(model.devices, id: \.device) { member in
                SyncDeviceRow(member: member, isThisDevice: member.device == model.thisDevice)
                    .swipeActions {
                        if member.device != model.thisDevice {
                            Button("Remove", role: .destructive) { removing = member }
                        }
                    }
                    .contextMenu {
                        if member.device != model.thisDevice {
                            Button("Remove", systemImage: "minus.circle", role: .destructive) { removing = member }
                        }
                    }
            }
            Button {
                navigator.present(.syncAddDevice)
            } label: {
                Label("Add a Device", systemImage: "plus.circle")
            }
            Button {
                navigator.present(.syncJoin())
            } label: {
                Label("Join with a Code", systemImage: "keyboard")
            }
            Button(role: .destructive) {
                resetting = true
            } label: {
                Label("Reset Sync", systemImage: "arrow.counterclockwise")
            }
        } header: {
            Text("Devices")
        } footer: {
            if model.unreadable {
                Text("This device can't read its list of devices, so sync is off. Reset Sync starts a new journal from what's on this device.")
            } else {
                Text("A removed device gets no new changes. What it already has stays on it.")
            }
        }
        .listRowBackground(CardBackground())
        .task(id: navigator.sheetStack.count) { await model.load() }
        .confirmationDialog(
            removing.map { String(localized: "Remove \($0.name)?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing,
        ) { member in
            Button("Remove", role: .destructive) {
                Task(name: "Remove a device") { await model.remove(member.device) }
            }
        } message: { _ in
            Text("It stops getting changes from this journal. What's already on it stays there.")
        }
        .confirmationDialog("Reset Sync?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset Sync", role: .destructive) {
                Task(name: "Reset sync") { await model.reset() }
            }
        } message: {
            Text(
                "This device starts a new journal from what's on it. Your other devices will need to join again with a code. Nothing on this device is deleted.",
            )
        }
    }
}

private struct SyncDeviceRow: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: member.name.isEmpty ? member.platform : member.name)
                Group {
                    if isThisDevice {
                        Text("This Device")
                    } else {
                        Text("Added \(Date(timeIntervalSince1970: TimeInterval(member.addedAt) / 1000), format: .dateTime.day().month().year())")
                    }
                }
                .captionSecondary()
            }
        } icon: {
            Image(systemName: Self.symbol(for: member.platform))
        }
    }

    private static func symbol(for platform: String) -> String {
        switch platform {
        case "macOS": "laptopcomputer"
        case "Android": "smartphone"
        default: "iphone"
        }
    }
}
