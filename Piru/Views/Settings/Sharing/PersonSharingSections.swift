import SwiftUI

/// <Name> Sees: Always Together, Everything, Only Sessions with them, or Nothing, the current one
/// checked, and none for someone never shared with until a choice is made, then Sharing Duration
/// in a section of its own. Choosing a share shares with it; choosing Nothing asks first, and the check stays where
/// it was until the answer. Always Together is a share of everything that also puts them in the
/// owner's sessions (``AlwaysTogether``); leaving it for any other choice takes them out of the
/// sessions it put them in.
struct PersonSeesSection: View {
    let person: PiruPerson
    let model: SyncPeopleModel
    @State private var stopping = false
    @State private var choosing: Choice?
    /// Nothing was chosen for someone never shared with: nothing changes, and the check shows it.
    @State private var choseNothing = false
    private let limits = ShareLimitStore.shared
    private let together = AlwaysTogetherStore.shared
    /// Sharing Duration, chosen before anything is shared: the share made next takes it.
    @State private var pendingDuration = ShareDuration.untilOff

    enum Choice: Hashable {
        case together
        case share(SyncShareScope)
        case nothing
    }

    private var isWorking: Bool {
        model.working.contains(person.id)
    }

    var body: some View {
        let name = person.profile.name
        let sees = model.sees(person.id)
        let isTogether = sees == .everything && together.contains(person.id)
        Section {
            PersonSeesRow(
                title: "Always Together",
                detail: "Every entry, session, and note, and \(name)'s doses show in your sessions from the same time.",
                isChecked: isTogether, isWorking: isWorking && choosing == .together,
            ) { choose(.together, current: sees) }
            PersonSeesRow(
                title: "Everything", detail: "Every entry, session, and note.",
                isChecked: sees == .everything && !isTogether, isWorking: isWorking && choosing == .share(.everything),
            ) { choose(.share(.everything), current: sees) }
            PersonSeesRow(
                title: "Only Sessions with \(name)", detail: "Just the sessions you add \(name) to.",
                isChecked: sees == .sessions, isWorking: isWorking && choosing == .share(.sessions),
            ) { choose(.share(.sessions), current: sees) }
            PersonSeesRow(
                title: "Nothing", detail: nil,
                isChecked: Self.checksNothing(
                    sees: sees, onRecord: model.status.shares[person.id] != nil, chosenHere: choseNothing,
                ),
                isWorking: isWorking && choosing == .nothing,
            ) { choose(.nothing, current: sees) }
                .confirmationDialog(Text("Stop sharing with \(name)?"), isPresented: $stopping, titleVisibility: .visible) {
                    Button("Stop Sharing", role: .destructive) {
                        choosing = .nothing
                        Task(name: "Stop sharing my journal") {
                            await model.stopSharing(with: person.id)
                            if model.sees(person.id) == nil {
                                limits.setJournalEnd(nil, for: person.id)
                                AlwaysTogether.stop(person.id)
                            }
                        }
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
                if isTogether, !model.sharesWithOwner(person.id) {
                    Text("\(name)'s doses show in your sessions once \(name)'s journal is shared with you.")
                }
                if sees != nil, let since = model.since(person.id) {
                    Text(
                        "Sharing since \(since.formatted(date: .abbreviated, time: .omitted)). \(name) can add entries to what you share.",
                    )
                }
                if let failure = model.failures[person.id] {
                    SyncFailureLine(text: failure.message)
                }
            }
            .wrappingFooter()
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
        Section {
            ShareDurationMenu(
                value: sees == nil ? Text(pendingDuration.title) : ShareDurationMenu.value(end: limits.journalEnd(for: person.id)),
            ) { duration in
                if sees == nil {
                    pendingDuration = duration
                } else {
                    limits.setJournalEnd(duration.end(from: .now), for: person.id)
                    ShareLimitSweeper.refresh()
                }
            }
        } footer: {
            if sees != nil, let end = limits.journalEnd(for: person.id) {
                Text(
                    "Sharing with \(name) ends automatically on \(end.formatted(date: .abbreviated, time: .shortened)), the next time Piru opens on this device after that date.",
                )
                .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
    }

    /// Whether Nothing is checked: nothing is shared, and that was a choice, a stop on record or
    /// Nothing tapped here. Someone never shared with has made none yet.
    static func checksNothing(sees: SyncShareScope?, onRecord: Bool, chosenHere: Bool) -> Bool {
        sees == nil && (onRecord || chosenHere)
    }

    private func choose(_ choice: Choice, current: SyncShareScope?) {
        let wasTogether = current == .everything && together.contains(person.id)
        switch choice {
        case .together:
            guard !wasTogether else { return }
            choosing = choice
            Task(name: "Always together") {
                guard await share(.everything, current: current) else { return }
                AlwaysTogether.start(person.id)
            }
        case let .share(scope):
            guard scope != current || wasTogether else { return }
            choosing = choice
            // Out of the sessions it put them in before a narrower share sends those sessions; a
            // flag left from a share that ended elsewhere goes too.
            AlwaysTogether.stop(person.id)
            Task(name: "Change what they see") {
                _ = await share(scope, current: current)
            }
        case .nothing:
            guard current != nil else {
                choseNothing = true
                return
            }
            stopping = true
        }
    }

    /// Shares `scope` with them unless it is already shared; `true` once it is. A share that
    /// starts here takes the time chosen for it; changing what an existing share shows leaves its
    /// time as it is.
    private func share(_ scope: SyncShareScope, current: SyncShareScope?) async -> Bool {
        guard scope != current else { return true }
        guard await model.share(with: person.id, scope: scope) else { return false }
        if current == nil {
            limits.setJournalEnd(pendingDuration.end(from: .now), for: person.id)
            ShareLimitSweeper.refresh()
        }
        return true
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
