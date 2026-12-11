import SwiftUI

/// <Name> Sees: Everything, Only Sessions with them, or Nothing, the current one checked. Choosing
/// a share shares with it; choosing Nothing asks first, and the check stays where it was until the
/// answer.
struct PersonSeesSection: View {
    let person: PiruPerson
    let model: SyncPeopleModel
    @State private var stopping = false
    @State private var choosing: Choice?

    enum Choice: Hashable {
        case share(SyncShareScope)
        case nothing
    }

    private var isWorking: Bool {
        model.working.contains(person.id)
    }

    var body: some View {
        let name = person.profile.name
        let sees = model.sees(person.id)
        Section {
            PersonSeesRow(
                title: "Everything", detail: "Every entry, session, and note.",
                isChecked: sees == .everything, isWorking: isWorking && choosing == .share(.everything),
            ) { choose(.share(.everything), current: sees) }
            PersonSeesRow(
                title: "Only Sessions with \(name)", detail: "Just the sessions you add \(name) to.",
                isChecked: sees == .sessions, isWorking: isWorking && choosing == .share(.sessions),
            ) { choose(.share(.sessions), current: sees) }
            PersonSeesRow(
                title: "Nothing", detail: nil,
                isChecked: sees == nil, isWorking: isWorking && choosing == .nothing,
            ) { choose(.nothing, current: sees) }
                .confirmationDialog(Text("Stop sharing with \(name)?"), isPresented: $stopping, titleVisibility: .visible) {
                    Button("Stop Sharing", role: .destructive) {
                        choosing = .nothing
                        Task(name: "Stop sharing my journal") { await model.stopSharing(with: person.id) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    if model.sharesWithOwner(person.id) {
                        Text(
                            "Your journal is removed from \(name)'s devices the next time \(name) opens Piru. Entries \(name) added stay with \(name), and you still see \(name)'s journal.",
                        )
                    } else {
                        Text(
                            "Your journal is removed from \(name)'s devices the next time \(name) opens Piru. Entries \(name) added stay with \(name).",
                        )
                    }
                }
        } header: {
            Text("\(name) Sees")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if sees != nil, let since = model.since(person.id) {
                    Text(
                        "Sharing since \(since.formatted(date: .abbreviated, time: .omitted)). \(name) can add entries to what you share.",
                    )
                }
                if let failure = model.failures[person.id] {
                    SyncFailureLine(text: failure.message)
                }
            }
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
    }

    private func choose(_ choice: Choice, current: SyncShareScope?) {
        switch choice {
        case let .share(scope):
            guard scope != current else { return }
            choosing = choice
            Task(name: "Change what they see") { await model.share(with: person.id, scope: scope) }
        case .nothing:
            guard current != nil else { return }
            stopping = true
        }
    }
}

/// One of the three choices: its title and line, a checkmark on the current one, a spinner while
/// it is being applied.
private struct PersonSeesRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey?
    let isChecked: Bool
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .foregroundStyle(Color.primary)
                    if let detail {
                        Text(detail)
                            .captionSecondary()
                    }
                }
                Spacer(minLength: 0)
                if isWorking {
                    ProgressView()
                } else if isChecked {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

/// <Name> Shares with You: their journal, and leaving it.
struct PersonSharesSection: View {
    let person: PiruPerson
    let model: SyncPeopleModel
    @State private var leaving = false

    var body: some View {
        let name = person.profile.name
        let isWorking = model.working.contains(person.id)
        Section {
            // Their journal is their linked profile, a switch away, or on Android, which keeps one
            // journal, a page of its own.
            #if os(Android)
                NavigationLink {
                    LinkedJournalView(person: person)
                } label: {
                    Label("\(name)'s Journal", systemImage: "book")
                }
            #else
                Button {
                    Task(name: "Open linked profile") { await ProfileSwitcher.switchTo(person.id) }
                } label: {
                    Label("\(name)'s Journal", systemImage: "book")
                }
            #endif
            Button(role: .destructive) {
                leaving = true
            } label: {
                SyncActionLabel(title: "Leave \(name)'s Journal", isWorking: isWorking)
            }
            .disabled(isWorking)
            .confirmationDialog(Text("Leave \(name)'s Journal?"), isPresented: $leaving, titleVisibility: .visible) {
                Button("Leave \(name)'s Journal", role: .destructive) {
                    Task(name: "Leave a shared journal") { await model.leave(person.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(name)'s journal is removed from this device. Entries you added to it stay, in a new profile.")
            }
        } header: {
            Text("\(name) Shares with You")
        }
        .listRowBackground(CardBackground())
    }
}
