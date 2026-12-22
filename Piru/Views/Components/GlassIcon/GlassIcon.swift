import SwiftUI

/// A picture built from layers of tinted glass on a colored squircle: the
/// onboarding's choices, and the larger pictures its other screens lead with.
///
/// Drawn, so one description serves every size, and decorative: the control it
/// sits in carries the name.
struct GlassIcon: View {
    let artwork: GlassArtwork
    /// Follows the text beside it when the caller scales it.
    var size: CGFloat = 64

    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / GlassArtwork.side, y: canvas.height / GlassArtwork.side)
            GlassIconRenderer.draw(artwork, in: context)
        }
        .frame(width: size, height: size)
        .shadow(color: artwork.backdrop.color(lightness: -0.25).opacity(0.28), radius: size * 0.07, y: size * 0.04)
        .accessibilityHidden(true)
    }
}

/// One picture: a backdrop color and its layers, back to front, on a square
/// ``side`` points wide.
nonisolated struct GlassArtwork {
    static let side: CGFloat = 100

    let backdrop: GlassTint
    let layers: [GlassLayer]
}

/// A color of the set, in Oklch so every backdrop sits at the same lightness.
nonisolated struct GlassTint {
    let oklch: Oklch

    init(hue: Double, chroma: Double = 0.14, lightness: Double = 0.7) {
        oklch = Oklch(l: lightness, c: chroma, h: hue)
    }

    static let clear = Self(hue: 0, chroma: 0, lightness: 1)

    func color(lightness shift: Double = 0) -> Color {
        Oklch(l: min(max(oklch.l + shift, 0), 1), c: oklch.c, h: oklch.h).displayP3.color
    }
}

nonisolated struct GlassLayer {
    enum Finish {
        /// Frosted: what lies behind shows through, blurred.
        case frosted
        /// Clear: a vessel, whose contents show through sharp.
        case clear
        /// A tinted liquid or a colored body: nearly opaque.
        case solid
        /// A stroke of the given width, for a stem, a handle, or smoke.
        case line(CGFloat)
    }

    let path: Path
    var tint = GlassTint.clear
    var finish = Finish.frosted
    var opacity: Double = 1
}

nonisolated enum GlassIconRenderer {
    private static let bounds = CGRect(x: 0, y: 0, width: GlassArtwork.side, height: GlassArtwork.side)
    private static let squircle = Path(roundedRect: bounds, cornerRadius: 27, style: .continuous)

    static func draw(_ artwork: GlassArtwork, in context: GraphicsContext) {
        var context = context
        context.clip(to: squircle)
        drawBackdrop(artwork.backdrop, in: context)
        for index in artwork.layers.indices {
            draw(artwork.layers[index], over: artwork.layers[..<index], backdrop: artwork.backdrop, in: context)
        }
        drawRim(of: squircle, width: 1.6, strength: 0.7, in: context)
    }

    private static func drawBackdrop(_ tint: GlassTint, in context: GraphicsContext) {
        context.fill(squircle, with: vertical([tint.color(lightness: 0.11), tint.color(lightness: -0.07)], in: bounds))
        // Light from above, pooled at the top edge.
        context.fill(squircle, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.38), .white.opacity(0)]),
            center: CGPoint(x: 34, y: 4), startRadius: 0, endRadius: 72,
        ))
    }

    private static func draw(
        _ layer: GlassLayer, over behind: ArraySlice<GlassLayer>, backdrop: GlassTint, in context: GraphicsContext,
    ) {
        if case let .line(width) = layer.finish {
            var line = context
            line.opacity = layer.opacity
            line.stroke(
                layer.path, with: .color(layer.tint.color()),
                style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round),
            )
            return
        }
        let box = layer.path.boundingRect

        context.drawLayer { shadow in
            shadow.addFilter(.blur(radius: 3.2))
            shadow.translateBy(x: 0, y: 2.6)
            shadow.fill(layer.path, with: .color(backdrop.color(lightness: -0.34).opacity(0.34 * layer.opacity)))
        }

        var body = context
        body.opacity = layer.opacity
        body.clip(to: layer.path)
        switch layer.finish {
        case .frosted:
            body.drawLayer { frost in
                frost.addFilter(.blur(radius: 5))
                frost.fill(Path(bounds.insetBy(dx: -20, dy: -20)), with: .color(backdrop.color(lightness: 0.03)))
                for other in behind { flat(other, in: frost) }
            }
            body.fill(layer.path, with: vertical(
                [layer.tint.color(lightness: 0.1).opacity(0.72), layer.tint.color().opacity(0.34)], in: box,
            ))
        case .clear:
            body.fill(layer.path, with: .linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0.5), location: 0),
                    .init(color: .white.opacity(0.14), location: 0.35),
                    .init(color: .white.opacity(0.1), location: 0.7),
                    .init(color: .white.opacity(0.34), location: 1),
                ]),
                startPoint: CGPoint(x: box.minX, y: box.midY), endPoint: CGPoint(x: box.maxX, y: box.midY),
            ))
        case .solid:
            body.fill(layer.path, with: vertical(
                [layer.tint.color(lightness: 0.09), layer.tint.color(lightness: -0.05)], in: box,
            ))
        case .line:
            break
        }
        // The light the top edge catches, inside the body.
        body.drawLayer { sheen in
            sheen.addFilter(.blur(radius: 1.6))
            sheen.translateBy(x: 0.6, y: 1.6)
            sheen.stroke(layer.path, with: vertical([.white.opacity(0.8), .white.opacity(0)], in: box), lineWidth: 2.4)
        }
        drawRim(of: layer.path, width: 1.3, strength: 0.95, in: body)
    }

    /// A layer as a plain shape, for the frost of the one above it.
    private static func flat(_ layer: GlassLayer, in context: GraphicsContext) {
        if case let .line(width) = layer.finish {
            context.stroke(layer.path, with: .color(layer.tint.color().opacity(layer.opacity)), lineWidth: width)
        } else {
            context.fill(layer.path, with: .color(layer.tint.color().opacity(0.8 * layer.opacity)))
        }
    }

    /// The lit edge: bright toward the light, gone at the sides, faint below.
    private static func drawRim(of path: Path, width: CGFloat, strength: Double, in context: GraphicsContext) {
        let box = path.boundingRect
        context.stroke(path, with: .linearGradient(
            Gradient(stops: [
                .init(color: .white.opacity(strength), location: 0),
                .init(color: .white.opacity(strength * 0.18), location: 0.5),
                .init(color: .white.opacity(strength * 0.5), location: 1),
            ]),
            startPoint: CGPoint(x: box.minX, y: box.minY), endPoint: CGPoint(x: box.maxX, y: box.maxY),
        ), lineWidth: width)
    }

    private static func vertical(_ colors: [Color], in box: CGRect) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: colors),
            startPoint: CGPoint(x: box.midX, y: box.minY), endPoint: CGPoint(x: box.midX, y: box.maxY),
        )
    }
}
