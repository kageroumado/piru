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
                    if model.failures[person.id] != nil {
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
