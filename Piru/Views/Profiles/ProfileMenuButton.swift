import SwiftUI

/// The active profile's avatar in the trailing toolbar of every tab root once a
/// second profile exists or someone shares their journal with the owner. Its
/// menu lists the profiles, the active one checked, the people whose journals
/// are shared with the owner among them; then Manage Profiles. On Android, which
/// keeps one journal, the shared journals follow the profiles, each opening on a
/// tap.
struct ProfileMenuButton: View {
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        let active = directory.activeProfile
        Menu {
            Picker(selection: selection) {
                ForEach(choices) { profile in
                    Label {
                        Text(verbatim: profile.name)
                    } icon: {
                        ProfileAvatarImage.image(for: profile)
                    }
                    .tag(profile.id)
                }
            } label: {
                Text("Profiles")
            }
            .pickerStyle(.inline)
            #if os(Android)
                let shared = directory.linkedMirrors
                if !shared.isEmpty {
                    Section {
                        ForEach(shared) { sharer in
                            Button {
                                guard navigator.sheetStack.isEmpty else { return }
                                navigator.present(.linkedJournal(sharer: sharer.id))
                            } label: {
                                Label {
                                    Text("\(sharer.name)'s Journal")
                                } icon: {
                                    ProfileAvatarImage.image(for: sharer)
                                }
                            }
                        }
                    } header: {
                        Text("Shared with You")
                    }
                }
            #else
                Section {
                    Button("Manage Profiles…") {
                        guard navigator.sheetStack.isEmpty else { return }
                        navigator.present(.profiles)
                    }
                }
            #endif
        } label: {
            ProfileGlassAvatar(profile: active)
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Text("Profile: \(active.name)"))
        .accessibilityInputLabels([Text(verbatim: active.name), Text("Profile")])
    }

    /// The profiles the picker switches between: the owner's own, then, except on Android, the
    /// linked profiles (``ProfileDirectory/switchableLinkedProfiles``).
    private var choices: [PiruProfile] {
        #if os(Android)
            directory.profiles
        #else
            directory.profiles + directory.switchableLinkedProfiles
        #endif
    }

    private var selection: Binding<UUID> {
        Binding(
            get: { directory.activeProfileID },
            set: { id in Task(name: "Switch profile") { await ProfileSwitcher.switchTo(id) } },
        )
    }
}

/// ``ProfileMenuButton`` as a standalone circular toolbar control on the
/// trailing side of every tab root, separated from neighboring items so it
/// never shares a capsule with them, never competes with `.inlineLarge` titles
/// on the leading edge, and never folds into a system overflow menu.
struct ProfileToolbarItem: ToolbarContent {
    /// Adds a fixed spacer before the avatar when other trailing items precede it.
    var leadingGap = false

    var body: some ToolbarContent {
        let directory = ProfileDirectory.shared
        if directory.hasMultipleProfiles || !directory.switchableLinkedProfiles.isEmpty {
            #if os(Android)
                ToolbarItem(placement: .platformTopBarTrailing) {
                    ProfileMenuButton()
                }
            #else
                if leadingGap {
                    ToolbarSpacer(.fixed, placement: .platformTopBarTrailing)
                }
                avatarItem
                ToolbarSpacer(.fixed, placement: .platformTopBarTrailing)
            #endif
        }
    }

    #if !os(Android)
        @ToolbarContentBuilder
        private var avatarItem: some ToolbarContent {
            #if os(iOS)
                #if compiler(>=6.4)
                    if #available(iOS 27, *) {
                        ToolbarItem(placement: .platformTopBarTrailing) {
                            ProfileMenuButton()
                        }
                        .sharedBackgroundVisibility(.hidden)
                        .fitsVerticalBar()
                        .visibilityPriority(.high)
                    } else {
                        ToolbarItem(placement: .platformTopBarTrailing) {
                            ProfileMenuButton()
                        }
                        .sharedBackgroundVisibility(.hidden)
                        .fitsVerticalBar()
                    }
                #else
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        ProfileMenuButton()
                    }
                    .sharedBackgroundVisibility(.hidden)
                    .fitsVerticalBar()
                #endif
            #else
                ToolbarItem(placement: .platformTopBarTrailing) {
                    ProfileMenuButton()
                }
                .sharedBackgroundVisibility(.hidden)
            #endif
        }
    #endif
}

/// The avatar as a circular toolbar control: the photo, or the monogram or
/// emoji on a circle tinted in the profile's color.
///
/// Sized to the toolbar's own content height (36 pt on iOS, 28 pt on macOS)
/// with an explicit square frame, `.clipShape(.circle)`, and `.fixedSize()` so
/// Liquid Glass toolbar layout never squishes it horizontally or clips it
/// during menu transitions.
struct ProfileGlassAvatar: View {
    let profile: PiruProfile

    var body: some View {
        #if os(Android)
            letters
                .background(profile.color.p3.color, in: Circle())
                .clipShape(.circle)
                .fixedSize()
                .accessibilityHidden(true)
        #else
            Group {
                if let image = profile.avatar.photo.flatMap(ProfilePhotoCache.image(named:)) {
                    ProfilePhotoCircle(image: image, color: profile.color, diameter: Self.diameter)
                        .glassEffect(.regular.interactive(), in: .circle)
                } else {
                    letters
                        .glassEffect(.regular.tint(profile.color.p3.color).interactive(), in: .circle)
                }
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .clipShape(.circle)
            .contentShape(.circle)
            .fixedSize()
            .accessibilityHidden(true)
        #endif
    }

    static var diameter: CGFloat {
        #if os(macOS)
            28
        #elseif os(Android)
            34
        #else
            36
        #endif
    }

    private var letters: some View {
        Text(verbatim: profile.avatar.text)
            .font(.system(
                size: Self.diameter * (profile.avatar.kind == .emoji ? 0.5 : 0.42),
                weight: .semibold,
                design: .rounded,
            ))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: Self.diameter, height: Self.diameter)
    }
}
