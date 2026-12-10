import SwiftUI

/// Settings ▸ Profiles: the journals kept on this device, one per profile. A row
/// opens that profile's editor; + adds one. People with their own phone are in
/// Sharing, which the footer opens.
struct ProfilesSettingsView: View {
    @Environment(\.profileDirectory) private var directory
    @State private var addingProfile = false
    @State private var openingSharing = false

    var body: some View {
        List {
            Section {
                ForEach(directory.profiles) { profile in
                    NavigationLink {
                        ProfileEditorView(editing: profile)
                    } label: {
                        ProfileRow(profile: profile)
                    }
                }
            } footer: {
                ProfilesSharingFooter { openingSharing = true }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Profiles")
        .inlineNavigationTitle()
        .navigationDestination(isPresented: $addingProfile) {
            ProfileEditorView(editing: nil)
        }
        .navigationDestination(isPresented: $openingSharing) {
            SharingView()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    addingProfile = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text("Add Profile"))
            }
        }
    }
}

/// What a profile is, and where the people with their own phone are: Sharing, a tap away.
private struct ProfilesSharingFooter: View {
    let openSharing: () -> Void

    var body: some View {
        Button(action: openSharing) {
            #if os(Android)
                Text(
                    "Each profile is a separate journal on this device, and deleting one deletes its journal. People with their own phone are in \(Text("Sharing")).",
                )
            #else
                Text(
                    "Each profile is a separate journal on this device, and deleting one deletes its journal. People with their own phone are in \(Text("Sharing").foregroundStyle(Theme.accent)).",
                )
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens Sharing"))
    }
}

/// One profile: avatar, name, and for the owner what only the owner has.
private struct ProfileRow: View {
    let profile: PiruProfile
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    var body: some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(profile, diameter: 36)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: profile.name)
                if profile.isOwner {
                    if HealthKitVitals.shared.isOn(overlay: showSessionVitals) {
                        Text("This device · Apple Health")
                            .captionSecondary()
                    } else {
                        Text("This device")
                            .captionSecondary()
                    }
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}
