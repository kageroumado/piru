import SwiftUI

/// The step an invite leads to: the question a look-alike or a changed key asks, or "What they
/// see" once the person is added. `onDone` closes it.
struct InviteStepView: View {
    let step: InviteIntake.Step
    let intake: InviteIntake
    let onDone: () -> Void

    var body: some View {
        switch step {
        case let .sameName(code, existing, scanned):
            SameNameView(code: code, existing: existing, scanned: scanned, intake: intake)
        case let .keyChanged(code, existing, scanned):
            KeyChangedView(code: code, existing: existing, scanned: scanned, intake: intake)
        case let .added(person, reach, scanned, asksSwitch):
            WhatTheySeeView(person: person, reach: reach, scanned: scanned, asksSwitch: asksSwitch, onDone: onDone)
        }
    }
}

/// "You already have a Sam": an invite whose name or picture looks like someone added already
/// comes from a different phone. It is added only under a name of the owner's choosing, which
/// tells the two apart in every list.
private struct SameNameView: View {
    let code: PairingCode
    let existing: PiruPerson
    let scanned: Bool
    let intake: InviteIntake
    @Environment(\.profileDirectory) private var directory
    @State private var name: String

    init(code: PairingCode, existing: PiruPerson, scanned: Bool, intake: InviteIntake) {
        self.code = code
        self.existing = existing
        self.scanned = scanned
        self.intake = intake
        _name = State(initialValue: code.name)
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            SharingPersonHero(
                avatar: code.avatar, color: directory.color(forNewPerson: code.personID),
                title: Text("You already have a \(existing.profile.name)"),
                detail: Text("This invite comes from a different phone. Add it only if this \(code.name) gave it to you."),
            )
            Section {
                TextField("Name", text: $name)
                    .wordsAutocapitalize()
            } header: {
                Text(NameOnThisDevice.header)
            } footer: {
                Text("Only you see it. It stays even if \(code.name) changes their own name.")
            }
            .listRowBackground(CardBackground())
            Section {
                HStack(spacing: Spacing.lg) {
                    ProfileAvatarView(existing.profile, diameter: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(verbatim: existing.profile.name)
                        Text("Added \(existing.pairedAt.formatted(date: .abbreviated, time: .omitted))")
                            .captionSecondary()
                    }
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("Added Already")
            }
            .listRowBackground(CardBackground())
            Section {
                VStack(spacing: Spacing.md) {
                    GlassPillButton(title: "Add as \(trimmed)") {
                        Task(name: "Add a look-alike") {
                            await intake.add(code, scanned: scanned, localName: trimmed)
                        }
                    }
                    .disabled(trimmed.isEmpty || intake.isAdding)
                    GlassPillButton(title: "Don't Add", prominence: .neutral) { intake.step = nil }
                }
            }
            .listRowBackground(Color.clear)
        }
    }
}

/// An invite from someone added already, with a key that is not the one they were added with:
/// added again only from their own phone, in person.
private struct KeyChangedView: View {
    let code: PairingCode
    let existing: PiruPerson
    let scanned: Bool
    let intake: InviteIntake

    var body: some View {
        let name = existing.profile.name
        List {
            SharingPersonHero(
                avatar: existing.profile.avatar, color: existing.profile.color,
                title: Text("\(name)'s invite has changed"),
                detail: Text(
                    "Add \(name) again only if \(name) is with you and you scanned it from their phone. An invite sent to you could be someone else's.",
                ),
            )
            Section {
                VStack(spacing: Spacing.md) {
                    GlassPillButton(title: "Add \(name) Again") {
                        Task(name: "Add someone with a new key") {
                            await intake.add(code, scanned: scanned, replacingKey: true)
                        }
                    }
                    .disabled(intake.isAdding)
                    GlassPillButton(title: "Don't Add", prominence: .neutral) { intake.step = nil }
                }
            }
            .listRowBackground(Color.clear)
        }
    }
}

extension View {
    /// The alerts an invite can end in: none found, someone added already, or a failure.
    func inviteNotices(_ intake: InviteIntake) -> some View {
        modifier(InviteNotices(intake: intake))
    }
}

private struct InviteNotices: ViewModifier {
    let intake: InviteIntake

    func body(content: Content) -> some View {
        content.alert(
            title,
            isPresented: Binding(get: { intake.notice != nil }, set: { if !$0 { intake.notice = nil } }),
            presenting: intake.notice,
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            switch notice {
            case let .notFound(miss): Text(miss.message)
            case let .alreadyAdded(name): Text("\(name) is in Sharing already.")
            case let .failed(message): Text(verbatim: message)
            }
        }
    }

    private var title: Text {
        switch intake.notice {
        case .notFound: Text("No Invite Found")
        case .alreadyAdded: Text("Added Already")
        case .failed, nil: Text("Couldn't Add")
        }
    }
}
