import SwiftUI

/// Settles what ``ShareInbox`` holds: an invite that arrived as a link, or a share to accept,
/// and where it went.
struct ShareInboxView: View {
    var body: some View {
        Group {
            switch ShareInbox.shared.item {
            case let .pairing(code, scanned):
                InviteLinkView(code: code, scanned: scanned)
                    .id(code.personID)
            case let .introduction(code):
                InviteLinkView(code: code, scanned: false, introduced: true)
                    .id(code.personID)
            case let .share(opened):
                IncomingShare(opened: opened)
            case let .received(outcome, asksSwitch):
                ReceivedNotice(outcome: outcome, asksSwitch: asksSwitch)
            case let .failed(message):
                ContentUnavailableView("Couldn't Open", systemImage: "exclamationmark.triangle", description: Text(verbatim: message))
            case nil:
                ContentUnavailableView("Nothing Here", systemImage: "tray")
            }
        }
        .themedPage()
        .inlineNavigationTitle()
        .presentationDetents(detents)
    }

    /// An invite goes on to the choice of what the person sees, which fills the screen.
    private var detents: Set<PresentationDetent> {
        switch ShareInbox.shared.item {
        case .pairing, .introduction: [.large]
        default: [.medium, .large]
        }
    }
}

/// A person's avatar and name, large, over a line of what happens next.
private struct InboxHeader: View {
    let avatar: ProfileAvatar
    let color: ProfileColor
    let title: Text
    let detail: Text

    var body: some View {
        VStack(spacing: Spacing.md) {
            ProfileAvatarView(avatar: avatar, color: color, diameter: 64)
            title
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            detail
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.lg)
    }
}

private struct IncomingShare: View {
    let opened: ShareReceiver.Opened
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false

    var body: some View {
        let side = opened.share.side
        let name = PairingCode.cleanName(opened.share.sender.name)
        let lookalike = lookalike
        List {
            Section {
                InboxHeader(
                    avatar: PairingCode.cleanAvatar(opened.share.sender.avatar, name: name),
                    color: color,
                    title: lookalike.map { Text("You already have a \($0.profile.name)") }
                        ?? Text("\(name) shared a session"),
                    detail: Text(summary(side)),
                )
            }
            .listRowBackground(Color.clear)
            Section {
                Button("Add to Your Journal", role: lookalike == nil ? nil : .destructive) {
                    Task.immediate(name: "Accept a shared session") { await ShareInbox.shared.accept(opened) }
                }
                .frame(maxWidth: .infinity)
            } footer: {
                if lookalike != nil {
                    Text("This is from a different phone. Add it only if you know who sent it.")
                } else if opened.sender == .new {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        #if os(Android)
                            Text("\(name) isn't in Sharing yet. Accepting this session also adds them so you can share back.")
                        #else
                            Text("\(name) isn't in Profiles yet. Accepting this session also adds them so you can share back.")
                        #endif
                        if directory.showsSyncedOwnerJournal, !syncOn {
                            SwitchTurnsOnLine()
                        }
                    }
                } else {
                    Text("Shows beside your session from the same time. Their doses stay out of your own curves and stats.")
                }
            }
            .listRowBackground(CardBackground())
        }
        .navigationTitle("Shared Session")
    }

    private var color: ProfileColor {
        directory.color(forNewPerson: opened.senderID)
    }

    /// Someone already paired whom an unpaired sender could pass for: a share
    /// names its sender however its sender chose.
    private var lookalike: PiruPerson? {
        guard opened.sender == .new else { return nil }
        let sender = opened.share.sender
        return ShareReceiver.lookalike(name: sender.name, avatar: sender.avatar, key: opened.senderKey, directory: directory)
    }

    private func summary(_ side: SessionShare.Side) -> String {
        let when = side.startDate.formatted(.dateTime.weekday(.wide).hour().minute())
        let entries = String(localized: "\(side.doses.count) entries")
        if let title = side.title, !title.isEmpty {
            return "\(title) · \(when) · \(entries)"
        }
        return "\(when) · \(entries)"
    }
}

/// A shared session was added: where it went, the question or switch that stands between the
/// owner and what the sender shares, and the way to it.
private struct ReceivedNotice: View {
    let outcome: ShareReceiver.Outcome
    /// Send & Receive Journal was left off for the owner to turn on.
    let asksSwitch: Bool
    @Environment(\.appNavigator) private var navigator
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    private let devices = SyncDevicesModel.shared

    var body: some View {
        let name = outcome.person.profile.name
        List {
            Section {
                InboxHeader(
                    avatar: outcome.person.profile.avatar, color: outcome.person.profile.color,
                    title: Text("Added \(name)'s session"),
                    detail: outcome.linkedSessionID == nil
                        ? Text("You have no entries logged around that time. Once you log one, ask \(name) to send the session again.")
                        : Text("It shows beside your session from the same time."),
                )
            }
            .listRowBackground(Color.clear)
            // The switch is on and waits for the account's question, as on What They See.
            if let merge = devices.accountMerge {
                SyncAccountJournalSection(merge: merge, model: devices)
            } else if asksSwitch, !syncOn {
                SwitchOffCard(name: name)
            }
            if let sessionID = outcome.linkedSessionID {
                Section {
                    Button("Open Session") { open(sessionID) }
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(CardBackground())
            }
        }
        .navigationTitle("Shared Session")
    }

    private func open(_ sessionID: UUID) {
        let snapshot = NavigatorSnapshot(selectedTab: .journal, paths: [.journal: [.session(id: sessionID)]])
        navigator.dismiss()
        guard let url = DeepLink.encode(snapshot), let outcome = DeepLink.decode(url) else { return }
        navigator.apply(outcome)
    }
}
