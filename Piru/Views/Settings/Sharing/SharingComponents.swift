import Observation
import SwiftUI

/// A person's avatar and name, large, over one line: the head of a person's page and of the
/// screens that add someone.
struct SharingPersonHero: View {
    let avatar: ProfileAvatar
    let color: ProfileColor
    let title: Text
    let detail: Text

    init(avatar: ProfileAvatar, color: ProfileColor, title: Text, detail: Text) {
        self.avatar = avatar
        self.color = color
        self.title = title
        self.detail = detail
    }

    init(_ profile: PiruProfile, detail: Text) {
        self.init(avatar: profile.avatar, color: profile.color, title: Text(verbatim: profile.name), detail: detail)
    }

    var body: some View {
        Section {
            VStack(spacing: Spacing.md) {
                ProfileAvatarView(avatar: avatar, color: color, diameter: 64)
                    .accessibilityHidden(true)
                title
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                detail
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
        }
        .listRowBackground(Color.clear)
    }
}

/// Send My Invite: the share sheet with this side's invite link.
struct SendInviteRow: View {
    let code: PairingCode

    var body: some View {
        Button {
            #if os(Android)
                _ = AndroidDocuments.share(text: code.url.absoluteString)
            #else
                ShareSheetPresenter.present([code.url])
            #endif
        } label: {
            Label("Send My Invite", systemImage: "link")
        }
    }
}

extension ProfileDirectory {
    /// The profile this side's invite names: the one on screen, or the owner while a linked
    /// profile shows, since the journal on screen is then the sharer's.
    var invitingProfile: PiruProfile {
        showsLinkedProfile ? owner : activeProfile
    }
}

extension PairingCode {
    /// The active profile's invite, shown back to `shownTo` when given. While a linked profile
    /// shows, the invite is the owner's: the journal on screen is the sharer's. The owner's
    /// invite names the mailbox hellos reach them at, so whoever takes it needs to send none
    /// back; a profile kept on this device exchanges nothing through the relay and names none.
    @MainActor
    static func invite(shownTo: UUID? = nil, directory: ProfileDirectory = .shared) throws -> PairingCode {
        let profile = directory.invitingProfile
        let identity = try ShareIdentityStore.shared.identity(
            for: directory.showsLinkedProfile ? profile.id : directory.activeProfileID,
        )
        let hello = directory.syncsOwnerJournal ? try? SyncPersonLink.helloMailbox(of: identity) : nil
        // A profile that exchanges nothing through a relay names no server either.
        let server = directory.syncsOwnerJournal ? SyncServerChoice.inUse : .piru
        return PairingCode(
            identity: identity, profile: profile, shownTo: shownTo, hello: hello,
            server: server,
        )
    }
}

/// This side's invite for a screen that shows it: read from the Keychain in ``load(shownTo:directory:)``,
/// from the screen's `.task(id: OwnInvite.Key(…))`, and held until the key moves.
@Observable
@MainActor
final class OwnInvite {
    enum State: Equatable {
        case loading
        case ready(PairingCode)
        /// The Keychain is locked or unavailable.
        case unavailable
    }

    /// What the invite carries: whose journal is on screen, the profile it names and how, and
    /// whom it is shown back to.
    struct Key: Hashable {
        let profileID: UUID
        let name: String
        let avatar: ProfileAvatar
        let shownTo: UUID?

        init(directory: ProfileDirectory, shownTo: UUID?) {
            let profile = directory.invitingProfile
            profileID = directory.activeProfileID
            name = profile.name
            avatar = profile.avatar
            self.shownTo = shownTo
        }
    }

    private(set) var state = State.loading

    var code: PairingCode? {
        if case let .ready(code) = state { code } else { nil }
    }

    var isUnavailable: Bool {
        state == .unavailable
    }

    func load(shownTo: UUID?, directory: ProfileDirectory = .shared) {
        do {
            state = try .ready(PairingCode.invite(shownTo: shownTo, directory: directory))
        } catch {
            state = .unavailable
        }
    }
}

/// "Name on This iPhone": the header over the name a person is shown under on this device, and
/// the label of the field that holds it.
enum NameOnThisDevice {
    /// "Name" as what a person is called: a key of its own, since the catalog's "Name" is an
    /// item's, and languages word the two apart (Russian "Имя", not "Название").
    static let label = LocalizedStringResource(
        "person.name", defaultValue: "Name", comment: "Sharing: the label of a person's name, what they are called on this device",
    )

    static var header: LocalizedStringKey {
        switch ThisDevice.kind {
        case .iPhone: "Name on This iPhone"
        case .iPad: "Name on This iPad"
        case .mac: "Name on This Mac"
        case .phone: "Name on This Phone"
        }
    }
}

/// A button's title, with a spinner beside it while its action runs.
struct SyncActionLabel: View {
    let title: LocalizedStringKey
    let isWorking: Bool

    var body: some View {
        HStack {
            Text(title)
            if isWorking {
                Spacer()
                ProgressView()
            }
        }
    }
}

/// The line a failed action leaves under its button.
struct SyncFailureLine: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .foregroundStyle(.red)
    }
}

extension SyncPeopleModel.Failure {
    /// Why a share, a stop or a leave did not happen, in a line.
    var message: LocalizedStringKey {
        switch self {
        case .syncOff: "Journal Sync is off or couldn't start on this device."
        case .awaitsMerge: "Waiting for your answer about the journal on your Apple Account."
        case .notAMember: "This device was removed from Your Devices. Connect it again in Your Devices."
        case .full: "Your journal has reached the sharing limit."
        case .transport: "That didn't work. Check your connection and try again."
        case .notPaired, .local: "That didn't work. Try again."
        }
    }
}

/// A person: their avatar and the name shown here, then one line for each way something is
/// shared; a spinner while a change to it runs, and a line when it failed.
struct SharingPersonRow: View {
    let person: PiruPerson
    /// Built by the list for each person (``SyncPeopleModel/row(for:)``).
    let state: PersonShareState
    let offersSync: Bool
    /// Another person shows under a name like this one's: the row adds when this one was added.
    let showsAddedDate: Bool

    var body: some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(person.profile, diameter: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: person.profile.name)
                Group {
                    if showsAddedDate {
                        Text("Added \(person.pairedAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                    if offersSync {
                        SharingDirectionLines(state: state)
                    }
                }
                .captionSecondary()
                if let failure = state.failure {
                    Text(failure.message)
                        .captionSecondary()
                        .foregroundStyle(.red)
                }
            }
            if state.isWorking {
                Spacer()
                ProgressView()
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// Someone who took the owner's invite and waits to be added: their avatar and name, opening the
/// question. Swiping it away is the owner's no.
struct IntroductionRow: View {
    let introduction: SyncIntroduction
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        Button {
            SyncIntroductionsModel.shared.ask(introduction)
        } label: {
            HStack(spacing: Spacing.lg) {
                ProfileAvatarView(avatar: introduction.avatar, color: directory.color(forNewPerson: introduction.person), diameter: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: introduction.name)
                        .foregroundStyle(Color.primary)
                    Text("Opened your invite")
                        .captionSecondary()
                }
                Spacer(minLength: 0)
                Text("Add")
                    .foregroundStyle(Theme.accent)
            }
            .padding(.vertical, Spacing.xxs)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        #if !os(Android)
            .swipeActions {
                Button("Don't Add", role: .destructive) {
                    SyncIntroductionsModel.shared.settle(introduction.person)
                }
            }
        #endif
    }
}

/// What the owner shares with a person and what they share back, a line each; "Nothing shared"
/// when neither.
struct SharingDirectionLines: View {
    let state: PersonShareState

    var body: some View {
        switch state.sees {
        case .everything where state.isTogether: Text("Always together")
        case .everything: Text("Sees everything")
        case .sessions: Text("Sees sessions with them")
        case nil: EmptyView()
        }
        if state.sees != nil, state.isWaiting {
            Text("Hasn't opened it yet")
        }
        if state.sharesWithOwner {
            Text("You see their journal")
        }
        if state.sees == nil, !state.sharesWithOwner {
            Text("Nothing shared")
        }
    }
}
