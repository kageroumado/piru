import SwiftData
import SwiftUI

/// Session menu ▸ Add People: the people the owner was with. A local profile is linked by the
/// session it logged around the same time, and someone with no such session gets a plain line
/// saying so. A linked profile is marked in the session or taken out of it directly
/// (``SessionAudience``), whether or not they logged anything, and their row says what they see of
/// the journal, since marking them shares nothing by itself.
struct AddPeopleView: View {
    let sessionID: UUID

    @Environment(\.profileDirectory) private var directory
    @Environment(\.modelContext) private var modelContext
    @State private var model = AddPeopleModel()

    var body: some View {
        let locals = directory.profiles.filter { $0.id != directory.activeProfileID }
        let linked = SessionAudience.linkedPeople(directory: directory)
        List {
            if !locals.isEmpty {
                Section {
                    ForEach(locals) { profile in
                        AddPersonRow(
                            profile: profile,
                            state: model.states[profile.id] ?? .unknown,
                            onAdd: { model.add(profile.id, sessionID: sessionID, context: modelContext) },
                        )
                    }
                } footer: {
                    Text("Links the session each person logged around the same time.")
                }
            }
            if !linked.isEmpty {
                // A set time is for someone who sees only the sessions they are in: the time takes
                // them out, and the session with them. Nothing is shared with the others by a mark.
                let timed = linked.contains { SyncPeopleModel.shared.sees($0.id) == .sessions }
                Section {
                    ForEach(linked) { person in
                        let sees = SyncPeopleModel.shared.sees(person.id)
                        AddLinkedPersonRow(
                            profile: person.profile,
                            isAdded: model.audience.contains(person.id),
                            sees: sees,
                            until: ShareLimitStore.shared.sessionEnd(session: sessionID, person: person.id),
                            onToggle: { model.toggle(person.id, timed: sees == .sessions, sessionID: sessionID, context: modelContext) },
                        )
                    }
                    if timed {
                        ShareDurationMenu(value: Text(model.duration.title)) { model.duration = $0 }
                    }
                } footer: {
                    if timed {
                        Text("What they logged around this time shows on the session's graph. Someone added for a set time leaves this session by itself when the time is up.")
                    } else {
                        Text("What they logged around this time shows on the session's graph.")
                    }
                }
            }
        }
        .insetGroupedListStyle()
        .navigationTitle(Text("Add People"))
        .inlineNavigationTitle()
        .task {
            model.load(sessionID: sessionID, context: modelContext)
            if !linked.isEmpty { await SyncPeopleModel.shared.load() }
        }
        .alert(
            "Couldn't Add",
            isPresented: $model.showsError,
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }
}

/// What the Add People sheet knows about each person and does on a tap.
@Observable
@MainActor
final class AddPeopleModel {
    enum PersonState: Equatable {
        case unknown
        case inSession
        case noOverlap
    }

    /// Local profiles, by id.
    var states: [UUID: PersonState] = [:]
    /// The linked profiles the session is shared with.
    private(set) var audience: Set<UUID> = []
    /// Sharing Duration: how long the next linked person added stays in the session.
    var duration = ShareDuration.untilOff
    var error: String?

    /// The Couldn't Add alert is up; dismissing it clears ``error``.
    var showsError: Bool {
        get { error != nil }
        set { if !newValue { error = nil } }
    }

    func load(sessionID: UUID, context: ModelContext) {
        guard let session = session(sessionID, in: context) else { return }
        audience = session.audiencePeople
        guard let experience = session.sharedExperienceID else { return }
        for profile in ProfileDirectory.shared.profiles where SharedExperienceLinker.isLinked(profile.id, to: experience) {
            states[profile.id] = .inSession
        }
    }

    func add(_ profileID: UUID, sessionID: UUID, context: ModelContext) {
        guard let session = session(sessionID, in: context) else { return }
        do {
            switch try SharedExperienceLinker.add(profileID, to: session) {
            case .linked, .alreadyLinked: states[profileID] = .inSession
            case .noOverlap: states[profileID] = .noOverlap
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Marks the linked profile `person` in the session, or takes them out when they are in it.
    /// `timed` adds them for ``duration``.
    func toggle(_ person: UUID, timed: Bool, sessionID: UUID, context: ModelContext) {
        guard let session = session(sessionID, in: context) else { return }
        do {
            if session.audiencePeople.contains(person) {
                try SessionAudience.remove(person, from: session, directory: ProfileDirectory.shared)
                ShareLimitStore.shared.setSessionEnd(nil, session: sessionID, person: person)
            } else {
                try SessionAudience.add(person, to: session)
                if timed, session.audiencePeople.contains(person) {
                    ShareLimitStore.shared.setSessionEnd(duration.end(from: .now), session: sessionID, person: person)
                    ShareLimitSweeper.refresh()
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
        audience = session.audiencePeople
    }

    private func session(_ id: UUID, in context: ModelContext) -> Session? {
        var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

private struct AddPersonRow: View {
    let profile: PiruProfile
    let state: AddPeopleModel.PersonState
    let onAdd: () -> Void

    var body: some View {
        Button {
            if state != .inSession { onAdd() }
        } label: {
            HStack(spacing: Spacing.lg) {
                ProfileAvatarView(profile, diameter: 30)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: profile.name)
                        .foregroundStyle(.primary)
                    if state == .noOverlap {
                        Text("\(profile.name) has no session around this time.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                Spacer(minLength: Spacing.md)
                if state == .inSession {
                    InSessionLabel()
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(state == .inSession ? .isSelected : [])
    }
}

/// A linked profile: a tap marks them in the session or takes them out. The line under the name is
/// what the owner shares with them, chosen on their page in Sharing.
private struct AddLinkedPersonRow: View {
    let profile: PiruProfile
    let isAdded: Bool
    let sees: SyncShareScope?
    /// When they leave the session by themselves; `nil` when they stay until taken out.
    let until: Date?
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            content(included: isAdded)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isAdded ? .isSelected : [])
    }

    private func content(included: Bool) -> some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(profile, diameter: 30)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: profile.name)
                    .foregroundStyle(.primary)
                Group {
                    switch sees {
                    case .everything: Text("Sees everything")
                    case .sessions: Text("Sees sessions with them")
                    case nil: Text("Sees nothing of your journal")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer(minLength: Spacing.md)
            if included {
                VStack(alignment: .trailing, spacing: Spacing.xxs) {
                    InSessionLabel()
                    if let until, sees == .sessions {
                        ShareDurationMenu.value(end: until)
                            .font(.caption)
                            .foregroundStyle(Theme.tertiaryLabel)
                    }
                }
            }
        }
        .contentShape(.rect)
    }
}

private struct InSessionLabel: View {
    var body: some View {
        Text("In this session")
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
    }
}
