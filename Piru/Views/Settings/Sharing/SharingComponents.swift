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

extension PairingCode {
    /// The active profile's invite, shown back to `shownTo` when given. While a linked profile
    /// shows, the invite is the owner's: the journal on screen is the sharer's.
    @MainActor
    static func invite(shownTo: UUID? = nil, directory: ProfileDirectory = .shared) throws -> PairingCode {
        let linked = directory.showsLinkedProfile
        let identity = try ShareIdentityStore.shared.identity(for: linked ? directory.owner.id : directory.activeProfileID)
        return PairingCode(identity: identity, profile: linked ? directory.owner : directory.activeProfile, shownTo: shownTo)
    }
}

/// "Name on This iPhone": the header over the name a person is shown under on this device.
enum NameOnThisDevice {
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
        case .syncOff: "Send & Receive Journal is off or couldn't start on this device."
        case .awaitsMerge: "Waiting for your answer about the journal on your Apple Account."
        case .notAMember: "This device is no longer one of your devices. Connect it again in Your Devices."
        case .full: "Your journal is shared with as many people as it can be."
        case .transport: "That didn't work. Check your connection and try again."
        case .notPaired, .local: "That didn't work. Try again."
        }
    }
}

/// A person: their avatar and the name shown here, then one line for each way something is
/// shared; a spinner while a change to it runs, and a line when it failed.
struct SharingPersonRow: View {
    let person: PiruPerson
    let model: SyncPeopleModel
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
                        SharingDirectionLines(person: person.id, model: model)
                    }
                }
                .captionSecondary()
                if let failure = model.failures[person.id] {
                    Text(failure.message)
                        .captionSecondary()
                        .foregroundStyle(.red)
                }
            }
            if model.working.contains(person.id) {
                Spacer()
                ProgressView()
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// What the owner shares with a person and what they share back, a line each; "Nothing shared"
/// when neither.
struct SharingDirectionLines: View {
    let person: UUID
    let model: SyncPeopleModel

    var body: some View {
        let sees = model.sees(person)
        let theirs = model.sharesWithOwner(person)
        switch sees {
        case .everything: Text("Sees everything")
        case .sessions: Text("Sees sessions with them")
        case nil: EmptyView()
        }
        if sees != nil, model.isWaiting(on: person) {
            Text("Hasn't opened it yet")
        }
        if theirs {
            Text("You see their journal")
        }
        if sees == nil, !theirs {
            Text("Nothing shared")
        }
    }
}
