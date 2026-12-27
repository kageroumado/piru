import SwiftUI

/// A half-width card that pushes a route: tinted icon, a title and a subtitle of
/// at most two lines each, in a compact `themeCard`. The Tools and Insights tabs
/// and In Your Body lay these out in a two-column grid, so the subtitle always
/// takes two lines' height and a one-line subtitle leaves its card the size of
/// its neighbors.
struct CompactRouteCard: View {
    let icon: String
    let tint: Color
    let title: Text
    let subtitle: Text
    let route: PushRoute

    /// One icon box for every card: symbols differ in height, and a card's
    /// height must not follow its symbol's.
    @ScaledMetric(relativeTo: .title3) private var iconHeight: CGFloat = 26

    init(icon: String, tint: Color = Theme.accent, title: Text, subtitle: Text, route: PushRoute) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.route = route
    }

    init(icon: String, tint: Color = Theme.accent, title: LocalizedStringKey, subtitle: LocalizedStringKey, route: PushRoute) {
        self.init(icon: icon, tint: tint, title: Text(title), subtitle: Text(subtitle), route: route)
    }

    var body: some View {
        RouteLink(route) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Image(systemName: icon)
                    .font(.piru(.title3))
                    .foregroundStyle(tint)
                    .frame(height: iconHeight, alignment: .bottomLeading)
                    .accessibilityHidden(true)
                title
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                subtitle
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .themeCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
