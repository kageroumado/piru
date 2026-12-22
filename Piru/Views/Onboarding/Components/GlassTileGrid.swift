import SwiftUI

/// One picture to tap: a ``GlassIcon`` over its name.
struct GlassTile: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let artwork: GlassArtwork
    let action: () -> Void
}

/// Pictures three to a row, two at accessibility text sizes. One tap moves on.
struct GlassTileGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let tiles: [GlassTile]

    private var columns: Int {
        typeSize.isAccessibilitySize ? 2 : 3
    }

    var body: some View {
        // Rows of a `Grid` share a height, so a name that wraps keeps its
        // neighbors' cards as tall as its own.
        Grid(horizontalSpacing: Spacing.lg, verticalSpacing: Spacing.lg) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(tiles[start ..< min(start + columns, tiles.count)]) { GlassTileButton(tile: $0) }
                }
            }
        }
    }
}

private struct GlassTileButton: View {
    let tile: GlassTile

    var body: some View {
        Button(action: tile.action) {
            VStack(spacing: Spacing.xl) {
                GlassIcon(artwork: tile.artwork, size: 64)
                Text(tile.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
            }
            .padding(.vertical, Spacing.xxl)
            .padding(.horizontal, Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .themeCard()
            .contentShape(.rect)
        }
        .buttonStyle(PressableCardStyle())
    }
}
