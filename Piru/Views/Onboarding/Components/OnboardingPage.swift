import SwiftUI

/// The shape every first-run screen shares: a large title, the content under
/// it, and the way forward pinned to the bottom. The content scrolls when it
/// outgrows the screen, at any text size.
struct OnboardingPage<Content: View, Footer: View>: View {
    let title: Text
    var subtitle: Text?
    var artwork: GlassArtwork?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    init(
        _ title: Text,
        subtitle: Text? = nil,
        artwork: GlassArtwork? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer = { EmptyView() },
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        ScrollView {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    if let artwork {
                        GlassIcon(artwork: artwork, size: OnboardingMetrics.heroSize)
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        title
                            .font(.piru(.largeTitle, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                        subtitle
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.md)
                .frame(maxWidth: OnboardingMetrics.columnWidth, alignment: .leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: Spacing.xs) { footer }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.vertical, Spacing.md)
                    .frame(maxWidth: OnboardingMetrics.columnWidth, alignment: .center)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .skinBackdrop()
        .inlineNavigationTitle()
        #if canImport(UIKit)
            .toolbarBackground(.hidden, for: .navigationBar)
        #endif
    }
}

enum OnboardingMetrics {
    /// Wide enough for a comfortable line, on an iPad, a Mac or an unfolded phone.
    static let columnWidth: CGFloat = 560
    static let heroSize: CGFloat = 76
    /// The empty margin a menu button and a 44 pt icon carry around what they
    /// draw; pulled back, their glyphs end on the card's text edge.
    static let accessoryOutset: CGFloat = 11
}

/// The quiet way past a screen, under its one prominent button.
struct OnboardingLinkButton: View {
    let title: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .frame(maxWidth: .infinity, minHeight: IconSize.touchTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
