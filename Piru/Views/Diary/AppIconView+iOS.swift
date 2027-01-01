import SwiftUI

/// Piru on the Home Screen: the icon the app came with, in any of its colors.
struct AppIconView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var current = UIApplication.shared.alternateIconName
    @State private var failed = false

    private enum Metrics {
        static let icon: CGFloat = 76
        static let corner: CGFloat = 17
    }

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: Spacing.xl, alignment: .top)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: Spacing.xxl) {
                    ForEach(PiruAppIcon.visibleCases(isFounder: PiruClub.isFounder, hasEverything: PiruClub.hasEverything)) { icon in
                        Button { choose(icon) } label: {
                            VStack(spacing: Spacing.sm) {
                                Image(icon.previewName)
                                    .resizable()
                                    .frame(width: Metrics.icon, height: Metrics.icon)
                                    .clipShape(RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous)
                                            .strokeBorder(Theme.accent, lineWidth: icon.iconName == current ? 3 : 0)
                                    }
                                Text(icon.title).font(.caption.weight(.medium))
                                if icon.isFounderOnly {
                                    FounderMark()
                                } else if !Self.isUnlocked(icon) {
                                    ClubMark()
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(icon.iconName == current ? .isSelected : [])
                    }
                }
                .padding(Spacing.xxl)
            }
            .themedPage()
            .navigationTitle("App Icon")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                        .accessibilityLabel(Text("Close"))
                }
            }
            .alert("Couldn’t Change the Icon", isPresented: $failed) { Button("OK", role: .cancel) {} }
        }
    }

    private static func isUnlocked(_ icon: PiruAppIcon) -> Bool {
        icon.isUnlocked(isProOpen: PiruClub.isOpen, hasEverything: PiruClub.hasEverything, isFounder: PiruClub.isFounder)
    }

    /// Puts the original back when the icon on the Home Screen belongs to Pro and
    /// Pro has closed. It comes back by choosing it again once Pro is open.
    static func restIfClosed() {
        guard let name = UIApplication.shared.alternateIconName, let icon = PiruAppIcon(iconName: name), !isUnlocked(icon) else { return }
        UIApplication.shared.setAlternateIconName(nil)
    }

    private func choose(_ icon: PiruAppIcon) {
        guard Self.isUnlocked(icon) else {
            navigator.present(.club(lead: .appIcons))
            return
        }
        UIApplication.shared.setAlternateIconName(icon.iconName) { error in
            Task { @MainActor in
                if error == nil { current = icon.iconName } else { failed = true }
            }
        }
    }
}
