import SwiftUI

/// Settles what ``ShareInbox`` holds: pair with a scanned code, accept a share,
/// and say where it went.
struct ShareInboxView: View {
    var body: some View {
        Group {
            switch ShareInbox.shared.item {
            case let .pairing(code, scanned):
                PairPrompt(code: code, scanned: scanned)
            case let .paired(person, reach):
                PairedNotice(person: person, reach: reach)
            case let .share(opened):
                IncomingShare(opened: opened)
            case let .received(outcome):
                ReceivedNotice(outcome: outcome)
            case let .failed(message):
                ContentUnavailableView("Couldn't Open", systemImage: "exclamationmark.triangle", description: Text(verbatim: message))
            case nil:
                ContentUnavailableView("Nothing Here", systemImage: "tray")
            }
        }
        .themedPage()
        .inlineNavigationTitle()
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

/// The yes before pairing, said as loudly as the code deserves: a link's id,
/// name and emoji are whatever its sender wrote, so a code that changes a
/// paired person's key or looks like someone already paired warns before it
/// pairs.
private struct PairPrompt: View {
    let code: PairingCode
    let scanned: Bool
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        let prompt = ShareReceiver.prompt(for: code, directory: directory)
        List {
            Section {
                header(prompt)
            }
            .listRowBackground(Color.clear)
            Section {
                switch prompt {
                case .new:
                    Button("Pair") { ShareInbox.shared.pair(code, scanned: scanned) }
                        .frame(maxWidth: .infinity)
                case .alreadyPaired:
                    // A scan in person can still say which profile they hold.
                    Button("Done") {
                        if scanned {
                            ShareInbox.shared.pair(code, scanned: true)
                        } else {
                            navigator.dismiss()
                        }
                    }
                    .frame(maxWidth: .infinity)
                case .keyChanged:
                    Button("Pair Again", role: .destructive) {
                        ShareInbox.shared.pair(code, scanned: scanned, replacingKey: true)
                    }
                    .frame(maxWidth: .infinity)
                case .lookalike:
                    Button("Pair Anyway", role: .destructive) { ShareInbox.shared.pair(code, scanned: scanned) }
                        .frame(maxWidth: .infinity)
                }
            }
            .listRowBackground(CardBackground())
        }
        .navigationTitle("Pair")
    }

    /// Someone already paired is shown as this phone knows them: the code's
    /// own name and picture are only what its sender wrote.
    private func header(_ prompt: ShareReceiver.Prompt) -> InboxHeader {
        switch prompt {
        case let .alreadyPaired(person), let .keyChanged(person):
            InboxHeader(
                avatar: person.profile.avatar, color: person.profile.color, title: title(prompt), detail: detail(prompt),
            )
        case .new, .lookalike:
            InboxHeader(
                avatar: code.avatar, color: directory.color(forNewPerson: code.personID),
                title: title(prompt), detail: detail(prompt),
            )
        }
    }

    private func title(_ prompt: ShareReceiver.Prompt) -> Text {
        switch prompt {
        case .new: Text("Pair with \(code.name)?")
        case let .alreadyPaired(person): Text("Already paired with \(person.profile.name)")
        case let .keyChanged(person): Text("\(person.profile.name)'s code has changed")
        case let .lookalike(person): Text("You already paired with \(person.profile.name)")
        }
    }

    private func detail(_ prompt: ShareReceiver.Prompt) -> Text {
        switch prompt {
        case .new:
            Text("You'll be able to send each other sessions. Each of you sees only what the other sends.")
        case .alreadyPaired:
            Text("Nothing changes. Their name and picture update when they next send you a session.")
        case let .keyChanged(person):
            Text("Pair again only if \(person.profile.name) is with you and you scanned this from their phone. A code sent to you could be someone else's.")
        case .lookalike:
            Text("This code is from a different phone. Pair only if \(code.name) is with you and you scanned it from their phone, then compare check codes.")
        }
    }
}

/// After pairing. Pairing is offline, so this side learns whether the other
/// already holds its key only from the code itself: a code shown back after
/// its owner scanned this side's says so. Believed from the camera, where the
/// two phones are together, it closes the loop; from a link or a picture it
/// is only a claim, so showing this side's code stays on offer.
private struct PairedNotice: View {
    let person: PiruPerson
    let reach: ShareReceiver.Reach
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        List {
            Section {
                InboxHeader(
                    avatar: person.profile.avatar, color: person.profile.color,
                    title: Text("Paired with \(person.profile.name)"),
                    detail: detail,
                )
            }
            .listRowBackground(Color.clear)
            PairingCheckSection(person: person)
            Section {
                if reach != .bothWays {
                    Button("Show Your Code") { navigator.present(.pairing(shownTo: person.id), replacingTop: true) }
                        .frame(maxWidth: .infinity)
                }
                Button("Done") { navigator.dismiss() }
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(CardBackground())
        }
        .navigationTitle("Paired")
    }

    private var detail: Text {
        let name = person.profile.name
        return switch reach {
        case .bothWays:
            Text("Paired both ways. You can send each other sessions.")
        case .claimedBothWays:
            Text("If \(name) already scanned your code, you're paired both ways. If not, show them yours.")
        case .oneWay:
            Text("If \(name) hasn't scanned your code yet, show it now so they can send you sessions too.")
        }
    }
}

private struct IncomingShare: View {
    let opened: ShareReceiver.Opened
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        let side = opened.share.side
        let name = PairingCode.cleanName(opened.share.sender.name)
        let lookalike = lookalike
        List {
            Section {
                InboxHeader(
                    avatar: PairingCode.cleanAvatar(opened.share.sender.avatar, name: name),
                    color: color,
                    title: lookalike.map { Text("You already paired with \($0.profile.name)") }
                        ?? Text("\(name) shared a session"),
                    detail: Text(summary(side)),
                )
            }
            .listRowBackground(Color.clear)
            Section {
                Button("Add to Your Journal", role: lookalike == nil ? nil : .destructive) {
                    ShareInbox.shared.accept(opened)
                }
                .frame(maxWidth: .infinity)
            } footer: {
                if lookalike != nil {
                    Text("This is from a different phone. Add it only if you know who sent it.")
                } else if opened.sender == .new {
                    Text("You haven't paired with \(name). Adding pairs you, so you can share back.")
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
        let when = side.startDate.formatted(JournalClockFormat.timeStyle.weekday(.wide))
        let entries = String(localized: "\(side.doses.count) entries")
        if let title = side.title, !title.isEmpty {
            return "\(title) · \(when) · \(entries)"
        }
        return "\(when) · \(entries)"
    }
}

private struct ReceivedNotice: View {
    let outcome: ShareReceiver.Outcome
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        let name = outcome.person.profile.name
        List {
            Section {
                InboxHeader(
                    avatar: outcome.person.profile.avatar, color: outcome.person.profile.color,
                    title: Text("Added \(name)'s session"),
                    detail: outcome.linkedSessionID == nil
                        ? Text("You logged nothing around then. Once you do, ask \(name) to send it again.")
                        : Text("It shows beside your session from the same time."),
                )
            }
            .listRowBackground(Color.clear)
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
