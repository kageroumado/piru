import SwiftUI

/// Devices & Backup ▸ Your Devices: the picture of where this device's journal goes, the switch,
/// the journal's devices, and Connect with a Code.
struct YourDevicesView: View {
    @AppStorage(SyncCoordinator.enabledKey) private var isOn = false
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var model = SyncDevicesModel.shared
    @State private var people = SyncPeopleModel.shared
    @State private var waitedFor: Double = 0
    @State private var turningOff = false

    var body: some View {
        List {
            if model.needsRestart {
                SyncRestartSection()
            } else {
                SyncRemovedSection()
                if let merge = model.accountMerge {
                    SyncAccountJournalSection(merge: merge, model: model)
                }
                if let device = model.mergeUndoneBy {
                    SyncMergeUndoneSection(device: device, model: model)
                }
                // While the account's question waits, the switch is on and nothing is exchanged:
                // the picture is the one for off.
                SyncWireCard(
                    isOn: isOn && model.accountMerge == nil, devices: model.otherDevices, people: people.wirePeople,
                    isBusy: model.isBusy, toggle: toggle,
                )
                if isOn, since > 0, waitedFor == since {
                    SyncWaitingSection()
                }
                if let merge = model.mergeUndo, merge.undoneBy == nil {
                    SyncMergeUndoSection(merge: merge, model: model)
                }
                if isOn, !model.devices.isEmpty {
                    SyncDevicesSection(model: model)
                }
                if model.unreadable {
                    SyncUnreadableSection(model: model)
                }
                if isOn, model.joiningPaused {
                    SyncJoiningPausedSection(model: model)
                }
                if model.accountMerge == nil {
                    SyncConnectSection(isOn: isOn)
                    SyncRelaySection(locked: isOn || model.isBusy)
                }
            }
        }
        .themedPage()
        .navigationTitle("Your Devices")
        .inlineNavigationTitle()
        .confirmationDialog(
            "Turn off Send & Receive Journal?", isPresented: $turningOff, titleVisibility: .visible,
        ) {
            Button("Turn Off", role: .destructive) {
                Task(name: "Turn off sending and receiving") { await model.turnOff() }
            }
        } message: {
            let names = model.otherDevices.map(\.displayName) + people.wirePeople.map(\.profile.name)
            Text("This device stops exchanging journals with \(names.formatted(.list(type: .and))). Nothing is deleted. Turn it back on anytime to catch up.")
        }
        // Loaded on arrival and whenever the switch moves. The flows behind Connect with a Code
        // reload the device list when they finish; while the switch is on, a device another one
        // added or removed, and a person's share or answer, show as the screen stays open.
        .task(id: isOn) {
            await model.load()
            if isOn {
                await people.refreshWhileVisible()
            } else {
                await people.load()
            }
        }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
    }

    /// On: joins the account's journal when it has one; a device with entries of its own gets
    /// the question at the top of this screen first. Off: at once when nothing is exchanged, and after a question otherwise.
    private func toggle(_ on: Bool) {
        if on {
            Task(name: "Turn on sending and receiving") { await model.turnOn() }
        } else if !model.turnOffNeedsAsking {
            Task(name: "Turn off sending and receiving") { await model.turnOff() }
        } else {
            turningOff = true
        }
    }
}

/// That another device removed this one, until it sends and receives again.
private struct SyncRemovedSection: View {
    @AppStorage(SyncCoordinator.removedFromKey) private var remover: String?
    @AppStorage(SyncCoordinator.removedMutuallyKey) private var mutual = false

    var body: some View {
        if let remover {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        if mutual {
                            Text("The device you removed also removed this one")
                        } else if remover.isEmpty {
                            Text("This device was removed from your devices")
                        } else {
                            Text("\(remover) removed this device")
                        }
                        Text("Your entries are still here, and new ones stay on this device.")
                            .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "minus.circle")
                }
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// The journal's devices; each opens to its page.
private struct SyncDevicesSection: View {
    let model: SyncDevicesModel

    var body: some View {
        Section {
            ForEach(model.devices, id: \.device) { member in
                let isThisDevice = member.device == model.thisDevice
                NavigationLink {
                    SyncDeviceDetailView(member: member, isThisDevice: isThisDevice)
                } label: {
                    SyncDeviceRow(
                        member: member, isThisDevice: isThisDevice, lastHeard: model.lastHeard[member.device],
                    )
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// A device: its name, and that it is this one or when it last sent anything.
struct SyncDeviceRow: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool
    /// When the device was last heard from.
    let lastHeard: Date?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: member.displayName)
                Group {
                    if isThisDevice {
                        Text(ThisDevice.title)
                    } else if let heard = lastHeard {
                        Text("Updated \(heard, format: .relative(presentation: .named))")
                    } else {
                        Text("Added \(member.addedDate, format: .dateTime.day().month().year())")
                    }
                }
                .captionSecondary()
            }
        } icon: {
            Image(systemName: member.symbol)
        }
    }
}

/// This device cannot read its list of devices, so nothing is exchanged: what that means, and
/// the way out, which starts a journal of this device's own from what is on it.
private struct SyncUnreadableSection: View {
    let model: SyncDevicesModel
    @State private var asking = false

    var body: some View {
        Section {
            Label {
                Text("This device can't read its list of devices, so nothing is sent or received.")
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            Button("Start Over on This Device…", role: .destructive) { asking = true }
                .disabled(model.isBusy)
                .confirmationDialog("Start over on this device?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Start Over", role: .destructive) {
                        Task(name: "Start over on this device") { await model.reset() }
                    }
                } message: {
                    Text("Nothing is deleted. This device keeps its journal, and your other devices are added back with a code.")
                }
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// A removal stopped the account's devices from being added by themselves: why, and the button
/// that lets them again.
private struct SyncJoiningPausedSection: View {
    let model: SyncDevicesModel

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("New devices need a code for now")
                Text("Since a device was removed, devices on your Apple Account are no longer added automatically.")
                    .captionSecondary()
            }
            Button {
                Task(name: "Add devices automatically again") { await model.resumeJoining() }
            } label: {
                SyncActionLabel(title: "Add Them Automatically Again", isWorking: model.isBusy)
            }
            .disabled(model.isBusy)
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Connect with a Code, and while nothing is sent, the add screen for someone who came here to
/// show their journal to another person.
private struct SyncConnectSection: View {
    let isOn: Bool
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Section {
            Button {
                navigator.present(.syncAddDevice)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Connect with a Code")
                        Group {
                            if ThisDevice.kind == .phone {
                                Text("For another phone, a tablet, or a computer of yours.")
                            } else {
                                Text("For an Android phone, or a device on another Apple Account.")
                            }
                        }
                        .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "keyboard")
                }
            }
        }
        .listRowBackground(CardBackground())
        if !isOn {
            Section {
                Button {
                    navigator.present(.pairing())
                } label: {
                    Label("Share with Someone Else", systemImage: "person.2")
                }
            }
            .listRowBackground(CardBackground())
        }
    }
}

extension SyncMembershipRecord.Member {
    var displayName: String {
        name.isEmpty ? platform : name
    }

    var addedDate: Date {
        Date(timeIntervalSince1970: TimeInterval(addedAt) / 1000)
    }

    var symbol: String {
        switch platform {
        case "macOS": "laptopcomputer"
        case "Android": "smartphone"
        default: "iphone"
        }
    }
}

/// The Your Devices row of Devices & Backup, valued with how many devices hold the journal.
struct YourDevicesLink: View {
    @State private var model = SyncDevicesModel.shared

    var body: some View {
        NavigationLink {
            YourDevicesView()
        } label: {
            LabeledContent {
                if model.devices.count > 1 {
                    Text("^[\(model.devices.count) device](inflect: true)")
                } else {
                    Text(ThisDevice.only)
                }
            } label: {
                Label("Your Devices", systemImage: "laptopcomputer.and.iphone")
            }
        }
        .task {
            await model.load()
            await model.loadAccount()
        }
    }
}

/// Configure this device only. Changing the destination never turns sync on.
private struct SyncRelaySection: View {
    let locked: Bool
    @AppStorage(SyncRelayEndpoint.key) private var saved: String?
    @State private var draft = ""
    @State private var checking = false
    @State private var verified: SyncRelayEndpoint?
    @State private var failed = false

    private var endpoint: SyncRelayEndpoint? {
        SyncRelayEndpoint(draft)
    }

    var body: some View {
        Section {
            Text(verbatim: saved ?? SyncRelayTransport.defaultBaseURL.absoluteString)
            if !locked {
                TextField("Relay URL", text: $draft)
                    .autocorrectionDisabled()
                    .disabled(checking)
                    .onChange(of: draft) { _, _ in
                        verified = nil
                        failed = false
                    }
                Button("Test Connection") {
                    guard let target = endpoint else { return }
                    checking = true
                    failed = false
                    verified = nil
                    Task(name: "Check relay health") {
                        let ok = await target.check()
                        checking = false
                        guard endpoint == target else { return }
                        failed = !ok
                        if ok { verified = target }
                    }
                }
                .disabled(checking || endpoint == nil)
                if checking { ProgressView() }
                if failed { Text("Relay unavailable or incompatible.") }
                if let verified, verified == endpoint {
                    Button("Use This Relay") {
                        guard !SyncCoordinator.isEnabled, !locked else { return }
                        saved = verified.url == SyncRelayTransport.defaultBaseURL ? nil : verified.url.absoluteString
                        draft = ""
                    }
                }
                if saved != nil {
                    Button("Use Default Relay") {
                        guard !SyncCoordinator.isEnabled, !locked else { return }
                        saved = nil
                        draft = ""
                    }
                    .disabled(checking)
                }
            }
        } header: {
            Text("Sync Relay")
        } footer: {
            Text("Let all devices catch up, then turn off sync on each. Set the same trusted HTTPS address on every device before turning sync back on. Custom relays see delivery metadata. Open Piru to receive changes.")
        }
    }
}
