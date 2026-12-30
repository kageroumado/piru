import SwiftUI

/// The step an invite leads to: the question a look-alike or a changed key asks, or "What they
/// see" once the person is added. `onDone` closes it.
struct InviteStepView: View {
    let step: InviteIntake.Step
    let intake: InviteIntake
    let onDone: () -> Void

    var body: some View {
        switch step {
        case let .confirm(code, scanned):
            ConfirmAddView(code: code, scanned: scanned, intake: intake)
        case let .sameName(code, existing, scanned):
            SameNameView(code: code, existing: existing, scanned: scanned, intake: intake)
        case let .keyChanged(code, existing, scanned):
            KeyChangedView(code: code, existing: existing, scanned: scanned, intake: intake)
        case let .added(person, reach, scanned, asksSwitch):
            WhatTheySeeView(person: person, reach: reach, scanned: scanned, asksSwitch: asksSwitch, onDone: onDone)
        }
    }
}

/// "Add Sam?": an invite that arrived as a link, from someone new, or someone new who took the
/// owner's invite.
private struct ConfirmAddView: View {
    let code: PairingCode
    let scanned: Bool
    let intake: InviteIntake
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        List {
            SharingPersonHero(
                avatar: code.avatar, color: directory.color(forNewPerson: code.personID),
                title: Text("Add \(code.name)?"),
                detail: intake.introduced
                    ? Text("\(code.name) opened your invite. Nothing is shared until you choose what to share.")
                    : Text("Nothing is shared until you choose what to share."),
            )
            Section {
                VStack(spacing: Spacing.md) {
                    GlassPillButton(title: "Add \(code.name)") {
                        Task(name: "Add someone from a link") { await intake.add(code, scanned: scanned) }
                    }
                    .disabled(intake.isAdding)
                    GlassPillButton(title: "Don't Add", prominence: .neutral) { intake.dontAdd() }
                }
            }
            .listRowBackground(Color.clear)
        }
    }
}

/// "You already have a Sam": an invite whose name or picture looks like someone added already
/// comes from a different phone. It is added only under a name of the owner's choosing, which
/// tells the two apart in every list. Return in the field adds, and scrolling puts the keyboard
/// away, so Add stays in reach where the keyboard covers it (an iPhone Duo open in landscape).
private struct SameNameView: View {
    let code: PairingCode
    let existing: PiruPerson
    let scanned: Bool
    let intake: InviteIntake
    @Environment(\.profileDirectory) private var directory
    @State private var name = ""

    var body: some View {
        let cleaned = PairingCode.cleanName(name)
        // A name that reads like someone's here would leave the two indistinguishable.
        let isTaken = !cleaned.isEmpty && directory.isPersonNameTaken(cleaned)
        List {
            SharingPersonHero(
                avatar: code.avatar, color: directory.color(forNewPerson: code.personID),
                title: Text("You already have a \(existing.profile.name)"),
                detail: Text("This invite comes from a different phone. Add it only if this \(code.name) gave it to you."),
            )
            Section {
                TextField(text: $name, prompt: Text("Name for this person")) {
                    Text(NameOnThisDevice.label)
                }
                .wordsAutocapitalize()
                .submitLabel(.done)
                .onSubmit { add(cleaned, isTaken: isTaken) }
            } header: {
                Text(NameOnThisDevice.header)
            } footer: {
                if isTaken {
                    Text("Someone already uses that name.")
                        .wrappingFooter()
                } else {
                    Text("Only you see it. It stays even if \(code.name) changes their own name.")
                        .wrappingFooter()
                }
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
                Text("Already Added")
            }
            .listRowBackground(CardBackground())
            Section {
                VStack(spacing: Spacing.md) {
                    GlassPillButton(title: cleaned.isEmpty ? "Add" : "Add as \(cleaned)") {
                        add(cleaned, isTaken: isTaken)
                    }
                    .disabled(cleaned.isEmpty || isTaken || intake.isAdding)
                    GlassPillButton(title: "Don't Add", prominence: .neutral) { intake.dontAdd() }
                }
            }
            .listRowBackground(Color.clear)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Adds them under `cleaned`, when it is a name that sets them apart.
    private func add(_ cleaned: String, isTaken: Bool) {
        guard !cleaned.isEmpty, !isTaken, !intake.isAdding else { return }
        Task(name: "Add a look-alike") {
            await intake.addLookalike(code, scanned: scanned, as: cleaned)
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
                    GlassPillButton(title: "Don't Add", prominence: .neutral) { intake.dontAdd() }
                }
            }
            .listRowBackground(Color.clear)
        }
    }
}

/// An invite that arrived as a link, or the invite of someone who took the owner's
/// (`introduced`), in the inbox sheet: the same steps as one taken on the add screen, with a yes
/// first for someone new. A step that ends without adding closes the sheet.
struct InviteLinkView: View {
    let code: PairingCode
    let scanned: Bool
    var introduced = false
    @Environment(\.appNavigator) private var navigator
    @State private var intake = InviteIntake()

    var body: some View {
        Group {
            if let step = intake.step {
                InviteStepView(step: step, intake: intake) { navigator.dismiss() }
            } else if let notice = intake.notice {
                ContentUnavailableView {
                    Label { notice.title } icon: { Image(systemName: "person.crop.circle") }
                } description: {
                    notice.message
                }
            } else {
                // Holds the task below until the invite is read.
                Color.clear
            }
        }
        .task {
            intake.take(code, scanned: scanned, asksFirst: true, introduced: introduced)
            // An introduction of someone added since has nothing to ask.
            if intake.step == nil, intake.notice == nil { navigator.dismiss() }
        }
        .onChange(of: intake.step) { _, step in
            if step == nil, intake.notice == nil { navigator.dismiss() }
        }
    }
}

extension InviteIntake.Notice {
    var title: Text {
        switch self {
        case .notFound: Text("No Invite Found")
        case .alreadyAdded: Text("Already Added")
        case .otherServer: Text("Another Server")
        case .failed: Text("Couldn't Add")
        }
    }

    var message: Text {
        switch self {
        case let .notFound(miss): Text(miss.message)
        case let .alreadyAdded(name):
            #if os(Android)
                Text("\(name) is already in Sharing.")
            #else
                Text("\(name) is already in Profiles.")
            #endif
        case .otherServer:
            Text("This invite is from someone who uses another server. Sharing works between people on the same server.")
        case let .failed(message): Text(verbatim: message)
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
            intake.notice?.title ?? Text(verbatim: ""),
            isPresented: Binding(get: { intake.notice != nil }, set: { if !$0 { intake.notice = nil } }),
            presenting: intake.notice,
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            notice.message
        }
    }
}
