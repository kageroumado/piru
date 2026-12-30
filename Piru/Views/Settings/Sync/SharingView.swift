import SwiftData
import SwiftUI

#if os(Android)
    /// Settings ▸ Sharing on Android, which keeps one journal and has no Profiles screen: the people
    /// added from their own phones, what each sees of this journal and whether they share theirs.
    /// With nobody added it is the add screen; + adds someone after that. Apple platforms list the
    /// same people in Profiles (``ProfilesSettingsView``).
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
        private let model = SyncPeopleModel.shared
        private let devices = SyncDevicesModel.shared
        private let introductions = SyncIntroductionsModel.shared

        var body: some View {
            let people = directory.people
            let lookAlike = ShareSessionView.sharedNames(people)
            List {
                if directory.showsSyncedOwnerJournal, let merge = devices.accountMerge {
                    SyncAccountJournalSection(merge: merge, model: devices)
                }
                Section {
                    if directory.showsSyncedOwnerJournal {
                        ForEach(introductions.waiting) { introduction in
                            IntroductionRow(introduction: introduction)
                        }
                    }
                    ForEach(people) { person in
                        NavigationLink {
                            PersonPageView(personID: person.id)
                        } label: {
                            SharingPersonRow(
                                person: person, state: model.row(for: person.id), offersSync: directory.showsSyncedOwnerJournal,
                                showsAddedDate: lookAlike.contains(person.id),
                            )
                        }
                    }
                }
                .listRowBackground(CardBackground())
                if directory.showsSyncedOwnerJournal, !people.isEmpty {
                    AskTogetherSection()
                }
                YourNameSection()
            }
            .task(id: directory.showsSyncedOwnerJournal) {
                introductions.load()
                if directory.showsSyncedOwnerJournal {
                    await model.refreshWhileVisible()
                }
            }
        }
    }
#endif

/// Whether the Journal asks "Is your current session with…?" when someone logged around then.
struct AskTogetherSection: View {
    @AppStorage(.togetherQuestionEnabled) private var asks
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Section {
            Toggle("Ask About Sessions Together", isOn: $asks)
                .onChange(of: asks) { TogetherQuestion.Current.shared.refresh(in: modelContext) }
        } footer: {
            Text("When someone logs around the same time as your current session (and nearby, if both entries include a location), the Journal asks whether you were together.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}
