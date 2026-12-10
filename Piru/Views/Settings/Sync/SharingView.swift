import SwiftUI

extension ProfileDirectory {
    /// Whether Sharing shows: in a build that syncs, on the owner's real journal only. Sync never
    /// runs for the decoy or another profile.
    var offersSync: Bool {
        SyncCoordinator.isConfigured && lens == .real && activeProfile.isOwner
    }
}

/// Settings ▸ Sharing: who has this journal. Off, it offers Add a Device and Join with a Code; on,
/// it lists this journal's devices and the people it is shared with, each opening to remove it.
struct SharingView: View {
    /// What the off screen asked for.
    enum TurnOn {
        case sync
        /// Turn sync on, then show this journal's code.
        case addingDevice
    }

    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    /// Sync is turning on. The switch is on from its first moment, and the lists read state it
    /// is still writing, so the on screen waits for it to finish.
    @State private var turningOn: TurnOn?
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Group {
            if syncOn, turningOn == nil {
                SharingOnList()
            } else {
                SharingOffList(turningOn: $turningOn)
            }
        }
        .themedPage()
        .navigationTitle("Sharing")
        .inlineNavigationTitle()
        .task(id: turningOn) {
            guard let request = turningOn else { return }
            let devices = SyncDevicesModel.shared
            // Turning on joins the account's journal when it has one, and a device that just
            // joined shows no code.
            await devices.loadAccount()
            let founds = devices.accountDevices == 0
            await devices.turnOn()
            // The task is cancelled when this screen goes: a sheet presented then would open
            // over whatever the person moved on to.
            let onScreen = !Task.isCancelled
            turningOn = nil
            if request == .addingDevice, founds, onScreen {
                navigator.present(.syncAddDevice)
            }
        }
    }
}

/// Sync off: what it does in one line, then the two ways it starts: Add a Device, which turns
/// sync on here and shows the code, and Join with a Code for a device whose journal is elsewhere.
/// When sync is on elsewhere on this account, the line says on how many devices, and Turn On Sync
/// takes Add a Device's place and joins them. Above them, when another device removed this one,
/// who did. A progress spinner takes the buttons' place while sync turns on.
private struct SharingOffList: View {
    @Binding var turningOn: SharingView.TurnOn?
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncDevicesModel.shared

    var body: some View {
        List {
            SharingRemovedSection()
            Section {
                VStack(spacing: Spacing.xxl) {
                    OnboardingIconHero(symbol: "arrow.triangle.2.circlepath", size: 72)
                    Group {
                        if model.accountDevices > 0 {
                            SyncAccountDevicesLine(count: model.accountDevices)
                        } else {
                            Text("Keep your journal on your other devices.")
                        }
                    }
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    VStack(spacing: Spacing.lg) {
                        if turningOn != nil {
                            ProgressView()
                        } else {
                            if model.accountDevices > 0 {
                                GlassPillButton(title: "Turn On Sync") { turningOn = .sync }
                            } else {
                                GlassPillButton(title: "Add a Device") { turningOn = .addingDevice }
                            }
                            GlassPillButton(title: "Join with a Code", prominence: .neutral) {
                                navigator.present(.syncJoin())
                            }
                        }
                    }
                    .padding(.top, Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xxxl)
            } footer: {
                Text("Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.")
            }
            .listRowBackground(Color.clear)
        }
        .task { await model.loadAccount() }
    }
}

/// That another device removed this one from its journal, until sync is turned on or joined again.
private struct SharingRemovedSection: View {
    @AppStorage(SyncCoordinator.removedFromKey) private var remover: String?
    @AppStorage(SyncCoordinator.removedMutuallyKey) private var mutual = false

    var body: some View {
        if let remover {
            Section {
                Label {
                    if mutual {
                        Text(
                            "Sync was turned off because the device you removed also removed this one. Your entries are kept on this device. To sync again, join with a code from another device.",
                        )
                    } else if remover.isEmpty {
                        Text("This device was removed from its journal.")
                    } else {
                        Text("This device was removed from \(remover)'s journal.")
                    }
                } icon: {
                    Image(systemName: "minus.circle")
                }
            } footer: {
                if !mutual {
                    Text("Its entries are still here.")
                }
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// Sync on: a status line, Your Devices, People, then turning sync off or starting it over.
private struct SharingOnList: View {
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncDevicesModel.shared
    @State private var people = SyncPeopleModel.shared
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var waitedFor: Double = 0

    var body: some View {
        List {
            if since > 0, waitedFor == since {
                SharingWaitingSection()
            }
            SharingStatusSection(
                deviceCount: model.devices.count,
                sharedWith: people.sharedWith.compactMap { directory.person(id: $0)?.profile.name },
                // Both lists loaded: an unread list is empty too.
                syncsNowhere: model.thisDevice != nil && model.devices.count == 1 && people.status.ownerDevices == 1
                    && people.status.shares.isEmpty && people.status.pending.isEmpty && people.status.linked.isEmpty,
                revision: model.revision,
            )
            SharingDevicesSection(model: model)
            SharingPeopleSection(model: people)
            SharingControlsSection(model: model)
        }
        .task(id: navigator.sheetStack.count) {
            await model.load()
            await people.load()
        }
        // A device another one added or removed, and a person's share or answer, show while the
        // screen is open.
        .task {
            while !Task.isCancelled {
                await SyncCoordinator.shared.passReadingPeople()
                await model.load()
                await people.load()
                try? await Task.sleep(for: SyncPeopleModel.visibleRefresh)
            }
        }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
    }
}

/// "On 2 devices · shared with Sam", and when this device last finished a sync.
private struct SharingStatusSection: View {
    let deviceCount: Int
    /// The names of the people the journal is shared with.
    let sharedWith: [String]
    /// This device is the journal's only one and no journal is shared either way.
    let syncsNowhere: Bool
    /// Moves on every load, so the last sync is read again.
    let revision: Int

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if !sharedWith.isEmpty {
                        let names = sharedWith.formatted(.list(type: .and))
                        if deviceCount > 1 {
                            Text("On \(deviceCount) devices · shared with \(names)")
                        } else {
                            Text("On this device · shared with \(names)")
                        }
                    } else if deviceCount > 1 {
                        Text("On \(deviceCount) devices")
                    } else {
                        Text("On this device only")
                    }
                    if syncsNowhere {
                        Text("Add a device to start syncing.")
                            .captionSecondary()
                    } else if let synced = SyncActivity.lastPass {
                        Text("Synced \(synced, format: .relative(presentation: .named))")
                            .captionSecondary()
                    }
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
            .id(revision)
        }
        .listRowBackground(CardBackground())
    }
}

/// Your Devices: each device opens to its detail and Remove; Add a Device below them.
private struct SharingDevicesSection: View {
    let model: SyncDevicesModel
    @Environment(\.appNavigator) private var navigator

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
            if model.joiningPaused {
                SharingJoiningPausedRow(model: model)
            }
            Button {
                navigator.present(.syncAddDevice)
            } label: {
                Label("Add a Device", systemImage: "plus.circle")
            }
            // Joining another journal is for a device that is still alone in its own.
            if model.devices.count <= 1 {
                Button {
                    navigator.present(.syncJoin())
                } label: {
                    Label("Join with a Code", systemImage: "keyboard")
                }
            }
        } header: {
            Text("Your Devices")
        }
        .listRowBackground(CardBackground())
    }
}

/// A removal paused joining on the same Apple Account: why, and the button that resumes it.
private struct SharingJoiningPausedRow: View {
    let model: SyncDevicesModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(
                "Automatic joining is paused because a device was removed. Make sure it's signed out of your Apple Account, then turn it back on.",
            )
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)
            Button {
                Task(name: "Turn on automatic joining") { await model.resumeJoining() }
            } label: {
                SyncActionLabel(title: "Turn On Automatic Joining", isWorking: model.isBusy)
            }
            .disabled(model.isBusy)
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                    .font(.footnote)
            }
        }
    }
}

/// People: who the journal is shared with, what they see and since when, each opening to Stop
/// Sharing; then the journals people share with the owner. Sharing starts from a paired person.
private struct SharingPeopleSection: View {
    let model: SyncPeopleModel
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        let shared = model.sharedWith.compactMap(directory.person(id:))
        let sharing = model.status.linked.compactMap { directory.person(id: $0.sharer) }
        Section {
            if shared.isEmpty {
                Label {
                    Text("Only your devices have this journal.")
                } icon: {
                    Image(systemName: "person.2")
                }
                .foregroundStyle(Theme.secondaryLabel)
            }
            ForEach(shared) { person in
                NavigationLink {
                    ShareJournalView(person: person)
                } label: {
                    SharingPersonRow(person: person, model: model)
                }
            }
            ForEach(sharing) { person in
                NavigationLink {
                    LinkedJournalView(person: person)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(verbatim: person.profile.name)
                            Text("Shares their journal with you")
                                .captionSecondary()
                        }
                    } icon: {
                        ProfileAvatarView(person.profile, diameter: 28)
                    }
                }
            }
        } header: {
            Text("People")
        } footer: {
            #if os(Android)
                Text("To share your journal, open someone you've paired with in People.")
            #else
                Text("To share your journal, open someone you've paired with in Profiles.")
            #endif
        }
        .listRowBackground(CardBackground())
    }
}

/// A person the journal is shared with: their name, what they see, and since when; a spinner while
/// a change to their sharing runs, and a line when it failed.
private struct SharingPersonRow: View {
    let person: PiruPerson
    let model: SyncPeopleModel

    var body: some View {
        Label {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: person.profile.name)
                    if let scope = model.scope(of: person.id), let since = model.since(person.id) {
                        Text("\(Text(scope.title)) · since \(since, format: .dateTime.day().month().year())")
                            .captionSecondary()
                    }
                    if model.failures.contains(person.id) {
                        Text("That didn't work. Check your connection and try again.")
                            .captionSecondary()
                            .foregroundStyle(.red)
                    }
                }
                if model.working.contains(person.id) {
                    Spacer()
                    ProgressView()
                }
            }
        } icon: {
            ProfileAvatarView(person.profile, diameter: 28)
        }
    }
}

/// Turn Off Sync and Reset Sync, each behind a confirmation.
private struct SharingControlsSection: View {
    let model: SyncDevicesModel
    @State private var turningOff = false
    @State private var resetting = false

    var body: some View {
        Section {
            Button("Turn Off Sync", role: .destructive) { turningOff = true }
                .disabled(model.isBusy)
            Button("Reset Sync", role: .destructive) { resetting = true }
                .disabled(model.isBusy)
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if model.unreadable {
                    Text("This device can't read its list of devices, so sync is off. Reset Sync starts a new journal from what's on this device.")
                }
                if model.actionFailed {
                    SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                }
            }
        }
        .listRowBackground(CardBackground())
        .confirmationDialog("Turn Off Sync?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Turn Off Sync", role: .destructive) {
                Task(name: "Turn off sync") { await model.turnOff() }
            }
        } message: {
            Text("This device stops syncing. Your journal stays here and on your other devices.")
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

/// A device: its name, and This Device or when it last synced.
struct SyncDeviceRow: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool
    /// Moves on every load, so the last sync is read again.
    let revision: Int

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: member.displayName)
                Group {
                    if isThisDevice {
                        Text("This Device")
                    } else if let synced = SyncActivity.lastHeard(from: member.device) {
                        Text("Synced \(synced, format: .relative(presentation: .named))")
                    } else {
                        Text("Added \(member.addedDate, format: .dateTime.day().month().year())")
                    }
                }
                .captionSecondary()
            }
            .id(revision)
        } icon: {
            Image(systemName: member.symbol)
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
