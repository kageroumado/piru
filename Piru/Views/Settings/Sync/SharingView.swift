import SwiftUI

extension ProfileDirectory {
    /// Whether the owner's journal can be shared with people and exchanged with the owner's
    /// devices: in a build that syncs, on the owner's real journal only. Sync never runs for the
    /// decoy or another profile.
    var offersSync: Bool {
        SyncCoordinator.isConfigured && lens == .real && activeProfile.isOwner
    }
}

/// Settings ▸ Sharing: the people added from their own phones, what each sees of this journal and
/// whether they share theirs. With nobody added it is the add screen; + adds someone after that.
struct SharingView: View {
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator
    @State private var intake = InviteIntake()

    var body: some View {
        Group {
            if directory.people.isEmpty {
                SharingAddScreen(intake: intake)
            } else {
                SharingPeopleList()
            }
        }
        .themedPage()
        .navigationTitle("Sharing")
        .inlineNavigationTitle()
        .toolbar {
            if !directory.people.isEmpty {
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Button {
                        navigator.present(.pairing())
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Add Someone"))
                }
            }
        }
        // On this screen rather than the add screen: adding the first person replaces the add
        // screen with the list, and the step that follows stays up over it.
        .sheet(item: $intake.step) { step in
            NavigationStack {
                InviteStepView(step: step, intake: intake) { intake.step = nil }
                    .themedPage()
                    .inlineNavigationTitle()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .close) { intake.step = nil }
                        }
                    }
            }
        }
        .inviteNotices(intake)
    }
}

/// One row per person added on this device, each opening their page.
private struct SharingPeopleList: View {
    @Environment(\.profileDirectory) private var directory
    @State private var model = SyncPeopleModel.shared
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        let people = directory.people
        let lookAlike = ShareSessionView.sharedNames(people)
        List {
            if directory.offersSync, let merge = devices.accountMerge {
                SyncAccountJournalSection(merge: merge, model: devices)
            }
            Section {
                ForEach(people) { person in
                    NavigationLink {
                        PersonPageView(personID: person.id)
                    } label: {
                        SharingPersonRow(
                            person: person, model: model, offersSync: directory.offersSync,
                            showsAddedDate: lookAlike.contains(person.id),
                        )
                    }
                }
            }
            .listRowBackground(CardBackground())
            #if os(Android)
                OwnerNameSection()
            #endif
        }
        .task(id: directory.offersSync) {
            if directory.offersSync {
                await model.refreshWhileVisible()
            }
        }
    }
}

/// A person: their avatar and the name shown here, then one line for each way something is
/// shared; a spinner while a change to it runs, and a line when it failed.
private struct SharingPersonRow: View {
    let person: PiruPerson
    let model: SyncPeopleModel
    let offersSync: Bool
    /// Another person shows under a name like this one's: the row adds when this one was added.
    let showsAddedDate: Bool

    var body: some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(person.profile, diameter: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: person.profile.name)
                Group {
                    if showsAddedDate {
                        Text("Added \(person.pairedAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                    if offersSync {
                        SharingDirectionLines(person: person.id, model: model)
                    }
                }
                .captionSecondary()
                if let failure = model.failures[person.id] {
                    Text(failure.message)
                        .captionSecondary()
                        .foregroundStyle(.red)
                }
            }
            if model.working.contains(person.id) {
                Spacer()
                ProgressView()
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// What the owner shares with a person and what they share back, a line each; "Nothing shared"
/// when neither.
private struct SharingDirectionLines: View {
    let person: UUID
    let model: SyncPeopleModel

    var body: some View {
        let sees = model.sees(person)
        let theirs = model.sharesWithOwner(person)
        switch sees {
        case .everything: Text("Sees everything")
        case .sessions: Text("Sees sessions with them")
        case nil: EmptyView()
        }
        if sees != nil, model.isWaiting(on: person) {
            Text("Hasn't opened it yet")
        }
        if theirs {
            Text("You see their journal")
        }
        if sees == nil, !theirs {
            Text("Nothing shared")
        }
    }
}
