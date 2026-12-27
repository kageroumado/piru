import SwiftUI

/// Settings ▸ Profiles: the people in this app. The owner and the profiles kept on this device
/// come first, then the people added from their own device, under anyone who took the owner's
/// invite and waits to be added. A local row opens its editor and a person's row opens their
/// page; + adds either kind.
///
/// People are listed while the owner's own synced journal is on screen
/// (``ProfileDirectory/showsSyncedOwnerJournal``), the screen that edits what they see. With the
/// decoy, a local profile or a person's journal on screen, the list holds the local profiles alone.
struct ProfilesSettingsView: View {
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator
    @State private var addingProfile = false
    @State private var introductions = SyncIntroductionsModel.shared

    var body: some View {
        let listsPeople = directory.showsSyncedOwnerJournal
        let people = listsPeople ? directory.people : []
        let waiting = listsPeople ? introductions.waiting : []
        List {
            if listsPeople {
                PendingAccountJournalSection()
            }
            LocalProfilesSection(profiles: directory.profiles, titled: !people.isEmpty || !waiting.isEmpty)
            if !people.isEmpty || !waiting.isEmpty {
                PeopleSection(people: people, waiting: waiting)
            }
            if !people.isEmpty {
                AskTogetherSection()
            }
        }
        .themedPage()
        .navigationTitle("Profiles")
        .inlineNavigationTitle()
        .navigationDestination(isPresented: $addingProfile) {
            ProfileEditorView(editing: nil)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AddProfileButton(addsSomeone: listsPeople) {
                    addingProfile = true
                } addSomeone: {
                    navigator.present(.pairing())
                }
            }
        }
        .task(id: !people.isEmpty) {
            introductions.load()
            if !people.isEmpty {
                await SyncPeopleModel.shared.refreshWhileVisible()
            }
        }
    }
}

/// + : a profile on this device, or, where people are listed, a menu that also adds someone
/// with their own device.
private struct AddProfileButton: View {
    let addsSomeone: Bool
    let addProfile: () -> Void
    let addSomeone: () -> Void

    var body: some View {
        if addsSomeone {
            Menu {
                Button(action: addProfile) {
                    Label(ThisDevice.newProfile, systemImage: ThisDevice.symbol)
                }
                Button(action: addSomeone) {
                    Label("Someone with Their Own Device", systemImage: "person.2")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("Add Profile"))
        } else {
            Button(action: addProfile) {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("Add Profile"))
        }
    }
}

/// The question about the Apple Account's other journal, while one waits for an answer.
private struct PendingAccountJournalSection: View {
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        if let merge = devices.accountMerge {
            SyncAccountJournalSection(merge: merge, model: devices)
        }
    }
}

/// The owner and the profiles kept on this device, each opening its editor. Titled with this
/// device's name only when people follow under their own title.
private struct LocalProfilesSection: View {
    let profiles: [PiruProfile]
    let titled: Bool

    var body: some View {
        Section {
            ForEach(profiles) { profile in
                NavigationLink {
                    ProfileEditorView(editing: profile)
                } label: {
                    ProfileRow(profile: profile)
                }
            }
        } header: {
            if titled {
                Text(ThisDevice.title)
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The people who took the owner's invite and wait to be added, each raising the question, then
/// the people added from their own device, each with what is shared between you, opening their page.
private struct PeopleSection: View {
    let people: [PiruPerson]
    var waiting: [SyncIntroduction] = []
    @State private var model = SyncPeopleModel.shared

    var body: some View {
        let lookAlike = ShareSessionView.sharedNames(people)
        Section {
            ForEach(waiting) { introduction in
                IntroductionRow(introduction: introduction)
            }
            ForEach(people) { person in
                NavigationLink {
                    PersonPageView(personID: person.id)
                } label: {
                    SharingPersonRow(
                        person: person, state: model.row(for: person.id), offersSync: true,
                        showsAddedDate: lookAlike.contains(person.id),
                    )
                }
            }
        } header: {
            Text("Their Own Devices")
        }
        .listRowBackground(CardBackground())
    }
}

/// One profile: avatar, name, and for the owner what only the owner has.
private struct ProfileRow: View {
    let profile: PiruProfile
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    var body: some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(profile, diameter: 36)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: profile.name)
                if profile.isOwner {
                    // Named as the section header and Your Devices name this device.
                    if HealthKitVitals.shared.isOn(overlay: showSessionVitals) {
                        Text("\(Text(ThisDevice.title)) · Apple Health")
                            .captionSecondary()
                    } else {
                        Text(ThisDevice.title)
                            .captionSecondary()
                    }
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

private enum ProfilesPreview {
    static let owner = PiruProfile.defaultOwner(name: "Kiri")
    static let local = PiruProfile.new(name: "Mika", avatar: .monogram(for: "Mika"), color: .teal)
    static let person = PiruPerson.new(
        personID: UUID(), name: "Ely", avatar: .monogram(for: "Ely"), color: .violet, publicKey: Data(),
    )
}

#Preview("Owner only") {
    NavigationStack {
        List {
            LocalProfilesSection(profiles: [ProfilesPreview.owner], titled: false)
        }
        .themedPage()
        .navigationTitle("Profiles")
        .inlineNavigationTitle()
    }
}

#Preview("Owner, local and linked") {
    NavigationStack {
        List {
            LocalProfilesSection(profiles: [ProfilesPreview.owner, ProfilesPreview.local], titled: true)
            PeopleSection(people: [ProfilesPreview.person])
        }
        .themedPage()
        .navigationTitle("Profiles")
        .inlineNavigationTitle()
    }
}
