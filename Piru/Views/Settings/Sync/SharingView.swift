import SwiftUI

extension ProfileDirectory {
    /// Whether Sharing shows: in a build that syncs, on the owner's real journal only. Sync never
    /// runs for the decoy or another profile.
    var offersSync: Bool {
        SyncCoordinator.isConfigured && lens == .real && activeProfile.isOwner
    }
}

/// Settings ▸ Sharing: who has this journal. Off, it is one button that turns sync on; on, it
/// lists this journal's devices and the people it is shared with, each opening to remove it.
struct SharingView: View {
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false

    var body: some View {
        Group {
            if syncOn {
                SharingOnList()
            } else {
                SharingOffList(turnOn: { syncOn = true })
            }
        }
        .themedPage()
        .navigationTitle("Sharing")
        .inlineNavigationTitle()
    }
}

/// Sync off: what it does in one line, Turn On Sync, and Join with a Code for a device whose
/// journal is elsewhere. When sync is on elsewhere on this account, the line says on how many
/// devices, and Turn On Sync joins them. Above them, when another device removed this one, who did.
private struct SharingOffList: View {
    let turnOn: () -> Void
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
                        GlassPillButton(title: "Turn On Sync") {
                            turnOn()
                            Task(name: "Turn on sync") { await SyncDevicesModel.shared.turnOn() }
                        }
                        GlassPillButton(title: "Join with a Code", prominence: .neutral) {
                            navigator.present(.syncJoin())
                        }
                    }
                    .padding(.top, Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xxxl)
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Each change is encrypted here and sealed to your other devices and the people you share with.")
                    Text("Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.")
                }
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
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var waitedFor: Double = 0

    var body: some View {
        List {
            if since > 0, waitedFor == since {
                SharingWaitingSection()
            }
            SharingStatusSection(deviceCount: model.devices.count, revision: model.revision)
            SharingDevicesSection(model: model)
            SharingPeopleSection()
            SharingControlsSection(model: model)
        }
        .task(id: navigator.sheetStack.count) { await model.load() }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
    }
}

/// "On 2 devices", and when this device last finished a sync.
private struct SharingStatusSection: View {
    let deviceCount: Int
    /// Moves on every load, so the last sync is read again.
    let revision: Int

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if deviceCount > 1 {
                        Text("On \(deviceCount) devices")
                    } else {
                        Text("On this device only")
                    }
                    if let synced = SyncActivity.lastPass {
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
    @State private var resuming = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(
                "Automatic joining is paused because a device was removed. Make sure it's signed out of your Apple Account, then turn it back on.",
            )
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)
            Button("Turn On Automatic Joining") {
                resuming = true
                Task(name: "Turn on automatic joining") {
                    await model.resumeJoining()
                    resuming = false
                }
            }
            .disabled(resuming)
        }
    }
}

/// People the journal is shared with. Sharing with a person is not built yet, so the section
/// says who has the journal today and offers nothing to tap.
private struct SharingPeopleSection: View {
    var body: some View {
        Section {
            Label {
                Text("Only your devices have this journal.")
            } icon: {
                Image(systemName: "person.2")
            }
            .foregroundStyle(Theme.secondaryLabel)
        } header: {
            Text("People")
        }
        .listRowBackground(CardBackground())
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
            Button("Reset Sync", role: .destructive) { resetting = true }
        } footer: {
            if model.unreadable {
                Text("This device can't read its list of devices, so sync is off. Reset Sync starts a new journal from what's on this device.")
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
