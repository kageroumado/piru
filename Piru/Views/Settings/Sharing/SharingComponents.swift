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
    /// The active profile's invite, shown back to `shownTo` when given.
    @MainActor
    static func invite(shownTo: UUID? = nil, directory: ProfileDirectory = .shared) throws -> PairingCode {
        let identity = try ShareIdentityStore.shared.identity(for: directory.activeProfileID)
        return PairingCode(identity: identity, profile: directory.activeProfile, shownTo: shownTo)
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
        case .awaitsMerge: "Choose first whether this device's journal merges with the one on your Apple Account."
        case .notAMember: "This device is no longer one of your devices. Connect it again in Your Devices."
        case .full: "Your journal is shared with as many people as it can be."
        case .transport: "That didn't work. Check your connection and try again."
        case .notPaired, .local: "That didn't work. Try again."
        }
    }
}

/// The account's journal is on other devices and this one has entries of its own: nothing is
/// sent, so nothing shared arrives, until the question behind this row is answered.
struct SharingMergePendingSection: View {
    var body: some View {
        Section {
            NavigationLink {
                SyncAccountMergeView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Your journal is also on your other devices")
                        Text("This device has entries of its own, so nothing is sent until you choose.")
                            .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "laptopcomputer.and.iphone")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}
