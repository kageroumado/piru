import SwiftUI

/// A miniature of the Journal wearing `skin`: a picture of the skin's backdrop
/// with the real vertical timeline drawn over it (``SkinPreviewTimeline``). The
/// card in front, once the app is wearing its skin, is the live thing instead:
/// the moving scene with the timeline's own views over it.
///
/// Both are laid out at a phone's size and scaled down, rather than drawn
/// small, so the scene keeps the density it has on a real screen and the
/// timeline keeps its real proportions — a skin looks here the way it will look
/// once worn. Nothing in it can be tapped.
struct SkinPreviewCard: View {
    let skin: Skin
    /// Only the card in front should tick; the rest hold one still frame, so a
    /// carousel costs one live canvas however many skins it holds.
    var animates = false
    var width: CGFloat = Metrics.defaultWidth

    @State private var timeline = SkinPreviewTimeline.shared
    @State private var skins = SkinStore.shared
    @State private var picture: Image?
    @State private var overlayPicture: Image?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private enum Metrics {
        static let defaultWidth: CGFloat = 176
        /// A phone's corner radius over its width.
        static let cornerRatio: CGFloat = 0.14
        /// A render can come back empty while the system is busy.
        static let renderAttempts = 3
        static let retryDelay: Duration = .seconds(1)
    }

    /// The card's corner radius at `width`: it is the picture of a phone, so
    /// its corners keep a phone's proportion at every size.
    static func cornerRadius(width: CGFloat) -> CGFloat {
        width * Metrics.cornerRatio
    }

    var body: some View {
        let screen = SkinPreviewTimeline.screenSize
        let scale = width / screen.width
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius(width: width), style: .continuous)
        ZStack {
            // The active centered card animates its backdrop live underneath a
            // transparent offscreen snapshot of the miniature timeline so zero
            // miniature StaticText views enter the accessibility tree. Every
            // other card is one pre-rendered picture.
            if animates, skin == skins.current, let overlayPicture {
                SkinBackdrop(skin: skin, animates: true)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                overlayPicture.resizable()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if let picture {
                picture.resizable()
                    .accessibilityHidden(true)
            } else {
                skin.background
            }
        }
        .accessibilityHidden(true)
        .frame(width: screen.width, height: screen.height)
        .scaleEffect(scale, anchor: .topLeading)
        // A fixed frame, whatever the skin: the carousel must not move as the
        // faces and card styles inside it change.
        .frame(width: width, height: screen.height * scale, alignment: .topLeading)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.separator, lineWidth: 1) }
        // The backdrop takes no touches and the picture arrives late, so the
        // card states its own shape for the button it sits in.
        .contentShape(shape)
        // Rendered from a task, never from `body`: a render evaluates a whole
        // view tree of its own. Keyed on what changes the picture: the scheme,
        // and for the Kaleidoscope the hue its colors are at.
        .task(id: PictureInputs(dark: colorScheme == .dark, hue: skin == .kaleidoscope ? KaleidoscopeTint.shared.hue : nil)) {
            for _ in 0 ..< Metrics.renderAttempts {
                if let rendered = await timeline.snapshot(for: skin, dark: colorScheme == .dark, scale: displayScale) {
                    picture = rendered
                    return
                }
                try? await Task.sleep(for: Metrics.retryDelay)
                if Task.isCancelled { return }
            }
        }
        .task(id: OverlayInputs(
            active: animates && skin == skins.current,
            dark: colorScheme == .dark,
            hue: skin == .kaleidoscope ? KaleidoscopeTint.shared.hue : nil,
        )) {
            guard animates, skin == skins.current else { return }
            for _ in 0 ..< Metrics.renderAttempts {
                if let rendered = await timeline.overlaySnapshot(for: skin, dark: colorScheme == .dark, scale: displayScale) {
                    overlayPicture = rendered
                    return
                }
                try? await Task.sleep(for: Metrics.retryDelay)
                if Task.isCancelled { return }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(skin.displayName))
    }
}

private struct PictureInputs: Equatable {
    let dark: Bool
    let hue: Double?
}

private struct OverlayInputs: Equatable {
    let active: Bool
    let dark: Bool
    let hue: Double?
}

#Preview {
    ScrollView(.horizontal) {
        HStack(spacing: 16) {
            ForEach(Skin.available) { skin in
                SkinPreviewCard(skin: skin, animates: skin == .jellyfish)
            }
        }
        .padding()
    }
}
