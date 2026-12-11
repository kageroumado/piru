import SwiftUI

/// Profiles (Sharing on Android) ▸ a person: everything about them. Their name on this device, what they see of the
/// owner's journal, their journal when they share it, the check code, and Remove. Choosing
/// Nothing is how sharing stops.
struct PersonPageView: View {
    let personID: UUID
    @Environment(\.profileDirectory) private var directory
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let person = directory.person(id: personID) {
                PersonPageList(person: person)
            } else {
                Color.clear
                    .themedPage()
            }
        }
        // Removed, here or from another device: the page closes.
        .onChange(of: directory.person(id: personID) == nil) { _, gone in
            if gone { dismiss() }
        }
    }
}

private struct PersonPageList: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncPeopleModel.shared
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        let name = person.profile.name
        List {
            SharingPersonHero(person.profile, detail: detail)
            PersonNameSection(person: person)
            if directory.showsSyncedOwnerJournal, let merge = devices.accountMerge {
                SyncAccountJournalSection(merge: merge, model: devices)
            }
            if directory.showsSyncedOwnerJournal {
                PersonSeesSection(person: person, model: model)
                if model.sharesWithOwner(person.id) {
                    PersonSharesSection(person: person, model: model)
                }
            }
            Section {
                NavigationLink {
                    VerifyPersonView(person: person)
                } label: {
                    Label("Verify \(name)", systemImage: "checkmark.shield")
                }
                // The invite that says they hold this side's: for someone who added from a link or
                // a picture and never took this side's invite.
                Button {
                    navigator.present(.pairing(shownTo: person.id))
                } label: {
                    Label("Show \(name) My Invite", systemImage: "qrcode")
                }
            }
            .listRowBackground(CardBackground())
            RemovePersonSection(person: person)
        }
        .themedPage()
        .navigationTitle(Text(verbatim: name))
        .inlineNavigationTitle()
        .task(id: directory.showsSyncedOwnerJournal) {
            if directory.showsSyncedOwnerJournal {
                await model.refreshWhileVisible()
            }
        }
    }

    /// When they were added, or, under a name of the owner's, what they call themselves.
    private var detail: Text {
        if person.localName != nil {
            Text("“\(person.theirName)” on their phone")
        } else {
            Text("Added \(person.pairedAt.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

/// Name: what they are called on this device. Emptied, they show under their own name again.
private struct PersonNameSection: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory
    @State private var name: String
    @FocusState private var focused: Bool

    init(person: PiruPerson) {
        self.person = person
        _name = State(initialValue: person.profile.name)
    }

    var body: some View {
        Section {
            LabeledContent {
                TextField("Name", text: $name, prompt: Text(verbatim: person.theirName))
                    .multilineTextAlignment(.trailing)
                    .wordsAutocapitalize()
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(save)
            } label: {
                Text("Name")
            }
        }
        .listRowBackground(CardBackground())
        .onChange(of: focused) { _, isFocused in
            if !isFocused { save() }
        }
        .onDisappear(perform: save)
    }

    /// Saves the name unless it would read as someone else's here: a name like another person's,
    /// or none while their own name is like another person's. The field goes back to what is saved.
    private func save() {
        let cleaned = PairingCode.cleanName(name)
        let shown = cleaned.isEmpty ? person.theirName : cleaned
        let taken = directory.people.contains { other in
            other.id != person.id
                && (PairingCode.namesLookAlike(other.profile.name, shown) || PairingCode.namesLookAlike(other.theirName, shown))
        }
        if !taken {
            try? directory.setLocalName(cleaned.isEmpty ? nil : cleaned, forPerson: person.id)
        }
        if let saved = directory.person(id: person.id), saved.profile.name != name {
            name = saved.profile.name
        }
    }
}

/// The page under Verify: the check code for this person, to compare with theirs.
private struct VerifyPersonView: View {
    let person: PiruPerson

    var body: some View {
        List {
            PairingCheckSection(person: person)
        }
        .themedPage()
        .navigationTitle(Text("Verify \(person.profile.name)"))
        .inlineNavigationTitle()
    }
}

/// Remove: sharing ends both ways and what they sent leaves this device, behind a confirmation.
/// Sync stops first, while they are still added; if it can't, they stay. Once they are gone the
/// page closes (``PersonPageView``).
private struct RemovePersonSection: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory
    @State private var confirming = false
    @State private var removing = false
    @State private var failed = false

    var body: some View {
        let name = person.profile.name
        Section {
            Button(role: .destructive) {
                confirming = true
            } label: {
                SyncActionLabel(title: "Remove \(name)", isWorking: removing)
            }
            .disabled(removing)
        }
        .listRowBackground(CardBackground())
        .confirmationDialog(Text("Remove \(name)?"), isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove \(name)", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ends sharing both ways and removes the sessions \(name) sent you.")
        }
        .alert("That didn't work. Check your connection and try again.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func remove() {
        removing = true
        ProfileSwitcher.leaveLinkedProfile(person.id, directory: directory)
        Task(name: "Remove a person") {
            defer { removing = false }
            do {
                try await directory.removePerson(id: person.id)
            } catch {
                failed = true
            }
            SharedExperienceStore.shared.invalidate()
            DoseLogService.shared.changed()
        }
    }
}
