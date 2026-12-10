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

/// Send My Invite: the share sheet with this side's invite link, then "Sent" with a checkmark.
struct SendInviteRow: View {
    let code: PairingCode
    @Binding var sent: Bool

    var body: some View {
        Button {
            sent = true
            #if os(Android)
                _ = AndroidDocuments.share(text: code.url.absoluteString)
            #else
                ShareSheetPresenter.present([code.url])
            #endif
        } label: {
            HStack {
                Label("Send My Invite", systemImage: "link")
                Spacer()
                if sent {
                    Text("Sent")
                        .foregroundStyle(Theme.secondaryLabel)
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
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
