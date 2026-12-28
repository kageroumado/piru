import SwiftData
import SwiftUI

/// "For [avatar] Me  With [avatar] Ely": whose journal the staged doses go into, shown once a
/// second profile exists, and the linked people the owner is with in the session the doses join.
/// Both choices last for this one log; the next quick log starts on the active profile, with
/// nobody new. Hidden over the demo journal, whose doses go nowhere else.
struct TrayRecipientRow: View {
    @Bindable var model: DoseTrayModel
    @Environment(\.profileDirectory) private var directory
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        // A container that is always there: the task loads what the owner shares with each person,
        // which decides whether the With chip shows at all.
        ZStack {
            row
        }
        .task(id: model.time) {
            guard !directory.showsDemo else { return }
            model.inSession = TrayCompanions.inSession(at: model.time, context: modelContext)
            if !SessionAudience.linkedPeople(directory: directory).isEmpty { await SyncPeopleModel.shared.load() }
        }
    }

    @ViewBuilder
    private var row: some View {
        let offersFor = directory.hasMultipleProfiles || !directory.linkedMirrors.isEmpty
        let companions = TrayCompanions.candidates(directory: directory)
        if !directory.showsDemo, offersFor || !companions.isEmpty {
            let recipient = directory.profile(id: model.recipientID ?? directory.activeProfileID) ?? directory.activeProfile
            let isOther = recipient.id != directory.activeProfileID
            HStack(spacing: Spacing.md) {
                if offersFor {
                    Text("For")
                        .sectionLabel()
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                    TrayRecipientChip(recipient: recipient, isOther: isOther, selection: selection)
                }
                if isOther {
                    Text("Goes into \(recipient.name)'s journal")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else if !companions.isEmpty {
                    Text("With")
                        .sectionLabel()
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                    TrayTogetherChip(people: companions, selection: $model.together, inSession: model.inSession)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.snappy, value: model.recipientID)
            .animation(.snappy, value: model.together)
            .sensoryFeedback(.selection, trigger: model.recipientID)
            .sensoryFeedback(.selection, trigger: model.together)
        }
    }

    private var selection: Binding<UUID> {
        Binding(
            get: { model.recipientID ?? directory.activeProfileID },
            set: { model.recipientID = $0 == directory.activeProfileID ? nil : $0 },
        )
    }
}

/// Who the With chip offers, and who is already in the session a log joins.
@MainActor
enum TrayCompanions {
    /// The linked people a mark reaches: the owner shares with them (a marked session goes to
    /// someone who sees Only Sessions), or they share their journal with the owner (their side
    /// shows on the session's graph).
    static func candidates(directory: ProfileDirectory) -> [PiruPerson] {
        SessionAudience.linkedPeople(directory: directory).filter { person in
            directory.isLinkedMirror(person.id) || SyncPeopleModel.shared.sees(person.id) != nil
        }
    }

    /// The people marked in the live session, when a dose logged at `time` joins it.
    static func inSession(at time: TrayTime, context: ModelContext) -> Set<UUID> {
        guard let live = ActiveSessionManager.shared.liveSession(in: context),
              time.resolved >= live.startDate else { return [] }
        return live.audiencePeople
    }
}

/// The With chip: the avatars of the people in the session, picked now or before, or Add while
/// there are none; tinted while it adds someone. A menu of toggles picks them, and stays open for
/// a second pick. Someone already in the session shows checked and fixed: Add People takes them out.
private struct TrayTogetherChip: View {
    let people: [PiruPerson]
    @Binding var selection: Set<UUID>
    let inSession: Set<UUID>

    var body: some View {
        let shown = people.filter { selection.contains($0.id) || inSession.contains($0.id) }.map(\.profile)
        let adds = !selection.subtracting(inSession).isEmpty
        HStack(spacing: Spacing.sm) {
            if shown.isEmpty {
                Image(systemName: "person.badge.plus")
                    .font(.footnote.weight(.semibold))
                    .frame(width: IconSize.iconMini, height: IconSize.iconMini)
                Text("Add")
            } else {
                ProfileAvatarStack(profiles: shown, diameter: 22)
                if shown.count == 1, let only = shown.first {
                    Text(verbatim: only.name)
                        .lineLimit(1)
                }
            }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .sectionLabel()
        .fixedSize()
        .padding(.leading, Spacing.xs)
        .padding(.trailing, Spacing.xl)
        .padding(.vertical, Spacing.xs)
        .background(
            adds ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
            in: Capsule(),
        )
        .foregroundStyle(adds ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        .accessibilityHidden(true)
        .overlay {
            Menu {
                Section {
                    ForEach(people) { person in
                        TrayCompanionToggle(
                            person: person,
                            isInSession: inSession.contains(person.id),
                            isOn: binding(for: person.id),
                        )
                    }
                } header: {
                    Text("Who's With You")
                }
            } label: {
                Color.clear.contentShape(Capsule())
            }
            .menuOrder(.fixed)
            .accessibilityLabel(shown.isEmpty ? Text("Add People") : Text("With \(shown.map(\.name).formatted(.list(type: .and)))"))
        }
    }

    private func binding(for person: UUID) -> Binding<Bool> {
        Binding(
            get: { inSession.contains(person) || selection.contains(person) },
            set: { isOn in
                if isOn { selection.insert(person) } else { selection.remove(person) }
            },
        )
    }
}

/// One person in the With menu, with what the owner shares with them under the name.
private struct TrayCompanionToggle: View {
    let person: PiruPerson
    let isInSession: Bool
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(verbatim: person.profile.name)
            if isInSession {
                Text("In this session")
            } else {
                switch SyncPeopleModel.shared.sees(person.id) {
                case .everything: Text("Sees everything")
                case .sessions: Text("Sees sessions with them")
                case nil: Text("Sees nothing of your journal")
                }
            }
        }
        .disabled(isInSession)
        #if os(iOS)
            // Stays open for a second pick; a Mac menu closes on every choice.
            .menuActionDismissBehavior(.disabled)
        #endif
    }
}

/// The chip: the recipient's avatar and name ("Me" for the active profile of this device's own;
/// a linked profile is always named), tinted while it names someone else. The Menu is overlaid as the tap target
/// so the chip's width animates in one SwiftUI pass, as the When chip does.
private struct TrayRecipientChip: View {
    let recipient: PiruProfile
    let isOther: Bool
    @Binding var selection: UUID
    @Environment(\.profileDirectory) private var directory

    private var label: String {
        isOther || directory.showsLinkedProfile ? recipient.name : String(localized: "Me")
    }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            ProfileAvatarView(recipient, diameter: 22)
            Text(label)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .sectionLabel()
        .fixedSize()
        .padding(.leading, Spacing.xs)
        .padding(.trailing, Spacing.xl)
        .padding(.vertical, Spacing.xs)
        .background(
            isOther ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
            in: Capsule(),
        )
        .foregroundStyle(isOther ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        .accessibilityHidden(true)
        .overlay {
            Menu {
                Picker(selection: $selection) {
                    ForEach(directory.profiles + directory.linkedMirrors) { profile in
                        // Names, never "Me": the owner is named Me until renamed,
                        // so a second "Me" for the active profile would read twice.
                        Label {
                            Text(verbatim: profile.name)
                        } icon: {
                            ProfileAvatarImage.image(for: profile)
                        }
                        .tag(profile.id)
                    }
                } label: {
                    Text("Log For")
                }
                .pickerStyle(.inline)
            } label: {
                Color.clear.contentShape(Capsule())
            }
            .menuOrder(.fixed)
            .accessibilityLabel(Text("Log for: \(label)"))
            .accessibilityInputLabels([Text("Log for"), Text("For")])
        }
    }
}
