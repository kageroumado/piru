import SwiftUI

/// One picture to tap: a ``GlassIcon`` over its name.
struct GlassTile: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let artwork: GlassArtwork
    var isSelected = false
    let action: () -> Void
}

/// Pictures three to a row, two at accessibility text sizes.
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

    private var tileShape: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: .fixed(Theme.cardCornerRadius)), isUniform: true)
    }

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
            .overlay {
                if tile.isSelected {
                    ZStack {
                        tileShape.fill(Theme.accent.opacity(Theme.Opacity.hairline))
                        tileShape.stroke(Theme.accent, lineWidth: 2)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if tile.isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(Spacing.md)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityAddTraits(tile.isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: tile.isSelected)
    }
}
