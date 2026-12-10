import SwiftUI

/// Devices & Backup ▸ Your Devices: the picture of where this device's journal goes, the switch,
/// the journal's devices, and Connect with a Code.
struct YourDevicesView: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.enabledKey) private var isOn = false
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var model = SyncDevicesModel.shared
    @State private var people = SyncPeopleModel.shared
    @State private var waitedFor: Double = 0
    @State private var turningOff = false

    private var otherDevices: [SyncMembershipRecord.Member] {
        model.devices.filter { $0.device != model.thisDevice }
    }

    private var wirePeople: [SyncWirePerson] {
        let gets = Set(people.status.sharedWith)
        let gives = people.status.sharers
        return gets.union(gives).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            directory.person(id: id).map {
                SyncWirePerson(id: id, profile: $0.profile, gets: gets.contains(id), gives: gives.contains(id))
            }
        }
    }

    var body: some View {
        List {
            if model.needsRestart {
                SyncRestartSection()
            } else {
                SyncRemovedSection()
                if let merge = model.accountMerge {
                    SyncAccountMergePendingSection(merge: merge)
                }
                if let device = model.mergeUndoneBy {
                    SyncMergeUndoneSection(device: device, model: model)
                }
                // While the account's question waits, the switch is on and nothing is exchanged:
                // the picture is the one for off.
                SyncWireCard(
                    isOn: isOn && model.accountMerge == nil, devices: otherDevices, people: wirePeople,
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
            let names = otherDevices.map(\.displayName) + wirePeople.map(\.profile.name)
            Text("This device stops exchanging journals with \(names.formatted(.list(type: .and))). Nothing is deleted. Turn it back on anytime to catch up.")
        }
        .task(id: navigator.sheetStack.count) {
            await model.load()
            await people.load()
        }
        // A device another one added or removed, and a person's share or answer, show while the
        // screen is open.
        .task(id: isOn) {
            guard isOn else { return }
            while !Task.isCancelled {
                await SyncCoordinator.shared.passReadingPeople()
                await model.load()
                await people.load()
                try? await Task.sleep(for: SyncPeopleModel.visibleRefresh)
            }
        }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
    }

    /// On: joins the account's journal when it has one, asking first on a device with entries of
    /// its own. Off: at once when nothing is exchanged, and after a question otherwise.
    private func toggle(_ on: Bool) {
        if on {
            Task(name: "Turn on sending and receiving") {
                await model.turnOn()
                if model.accountMerge != nil {
                    navigator.present(.syncAccountMerge)
                }
            }
        } else if otherDevices.isEmpty, wirePeople.isEmpty {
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
                    SyncDeviceRow(member: member, isThisDevice: isThisDevice, revision: model.revision)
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
    /// Moves on every load, so the last update is read again.
    let revision: Int

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: member.displayName)
                Group {
                    if isThisDevice {
                        Text(ThisDevice.title)
                    } else if let heard = SyncActivity.lastHeard(from: member.device) {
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
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            }
        }
        .listRowBackground(CardBackground())
        .confirmationDialog("Start over on this device?", isPresented: $asking, titleVisibility: .visible) {
            Button("Start Over", role: .destructive) {
                Task(name: "Start over on this device") { await model.reset() }
            }
        } message: {
            Text("Nothing is deleted. This device keeps its journal, and your other devices are added back with a code.")
        }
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

/// Connect with a Code, and while nothing is sent, the way to Sharing for someone who came here
/// to show their journal to another person.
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
                NavigationLink {
                    SharingView()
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
