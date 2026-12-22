import SwiftUI

// The pictures, each on a 100-point square with its subject inside the middle
// 70: the same viewpoint, straight on, and the same light, from the top left.

nonisolated extension GlassArtwork {
    // MARK: What you log

    static let medication = Self(backdrop: GlassTint(hue: 5), layers: [
        GlassLayer(path: .circle(x: 68, y: 67, radius: 16), tint: GlassTint(hue: 5, chroma: 0.02, lightness: 0.97), finish: .solid),
        GlassLayer(path: .line(from: CGPoint(x: 60, y: 73), to: CGPoint(x: 76, y: 61)), tint: GlassTint(hue: 5, chroma: 0.06, lightness: 0.82), finish: .line(2.4)),
        GlassLayer(path: .capsuleEnd(width: 29, length: 33).turned(45, at: CGPoint(x: 43, y: 42)), tint: GlassTint(hue: 5, chroma: 0.19, lightness: 0.63), finish: .solid),
        GlassLayer(path: .capsuleEnd(width: 29, length: 33).turned(225, at: CGPoint(x: 43, y: 42))),
    ])

    static let supplements = Self(backdrop: GlassTint(hue: 88, chroma: 0.15, lightness: 0.82), layers: [
        GlassLayer(path: .softgel(width: 50, height: 28).turned(28, at: CGPoint(x: 56, y: 62)), tint: GlassTint(hue: 62, chroma: 0.17, lightness: 0.72), finish: .solid),
        GlassLayer(path: .softgel(width: 52, height: 29).turned(-38, at: CGPoint(x: 43, y: 42)), tint: GlassTint(hue: 92, chroma: 0.12, lightness: 0.93)),
    ])

    static let hormones = Self(backdrop: GlassTint(hue: 303, chroma: 0.15), layers: [
        GlassLayer(path: .box(41, 28, 18, 14, radius: 3), tint: GlassTint(hue: 303, chroma: 0.03, lightness: 0.95)),
        GlassLayer(path: .box(36, 17, 28, 14, radius: 5), tint: GlassTint(hue: 303, chroma: 0.17, lightness: 0.56), finish: .solid),
        GlassLayer(path: .box(35.5, 56, 29, 24.5, radius: 7), tint: GlassTint(hue: 335, chroma: 0.17, lightness: 0.7), finish: .solid),
        GlassLayer(path: .box(32, 39, 36, 45, radius: 10), finish: .clear),
    ])

    static let hotDrinks = Self(backdrop: GlassTint(hue: 52, chroma: 0.11, lightness: 0.66), layers: [
        GlassLayer(path: .steam(x: 39, top: 16, bottom: 33), finish: .line(4), opacity: 0.8),
        GlassLayer(path: .steam(x: 53, top: 16, bottom: 33), finish: .line(4), opacity: 0.8),
        GlassLayer(path: .circle(x: 69, y: 53, radius: 9.5), tint: GlassTint(hue: 60, chroma: 0.02, lightness: 0.97), finish: .line(5.5), opacity: 0.9),
        GlassLayer(path: .bowl(top: 48, bottom: 74, topHalf: 21.5, bottomHalf: 13, x: 46), tint: GlassTint(hue: 45, chroma: 0.09, lightness: 0.42), finish: .solid),
        GlassLayer(path: .bowl(top: 40, bottom: 77, topHalf: 25, bottomHalf: 15, x: 46), finish: .clear),
        GlassLayer(path: .box(20, 79, 56, 6, radius: 3), tint: GlassTint(hue: 60, chroma: 0.02, lightness: 0.97), finish: .solid),
    ])

    static let drinks = Self(backdrop: GlassTint(hue: 245), layers: [
        GlassLayer(path: .line(from: CGPoint(x: 50, y: 58), to: CGPoint(x: 50, y: 79)), finish: .line(4.5), opacity: 0.9),
        GlassLayer(path: .box(35, 78, 30, 6, radius: 3), tint: GlassTint(hue: 245, chroma: 0.02, lightness: 0.97), finish: .solid),
        GlassLayer(path: .goblet(top: 34, bottom: 58, half: 17.6, x: 50), tint: GlassTint(hue: 15, chroma: 0.19, lightness: 0.5), finish: .solid),
        GlassLayer(path: .goblet(top: 16, bottom: 61, half: 20, x: 50), finish: .clear),
    ])

    static let everythingElse = Self(backdrop: GlassTint(hue: 152), layers: [
        GlassLayer(path: .leaf(length: 52, width: 25).turned(24, at: CGPoint(x: 61, y: 82)), tint: GlassTint(hue: 145, chroma: 0.17, lightness: 0.56), finish: .solid),
        GlassLayer(path: .leafVein(length: 40).turned(24, at: CGPoint(x: 61, y: 82)), tint: GlassTint(hue: 145, chroma: 0.12, lightness: 0.78), finish: .line(1.8)),
        GlassLayer(path: .box(34, 46, 15, 36, radius: 7), tint: GlassTint(hue: 90, chroma: 0.03, lightness: 0.95), finish: .solid),
        GlassLayer(path: .dome(x: 41.5, top: 23, bottom: 53, half: 24), tint: GlassTint(hue: 32, chroma: 0.17, lightness: 0.65), finish: .solid),
        GlassLayer(path: .circle(x: 33, y: 41, radius: 4.2)),
        GlassLayer(path: .circle(x: 47, y: 34, radius: 5.2)),
        GlassLayer(path: .circle(x: 55, y: 45, radius: 3)),
    ])

    // MARK: Everything else

    static let cigarette = Self(backdrop: GlassTint(hue: 255, chroma: 0.05, lightness: 0.66), layers: [
        GlassLayer(path: .steam(x: 74, top: 14, bottom: 36), finish: .line(4), opacity: 0.75),
        GlassLayer(path: Path.box(-33, -6.5, 24, 13, radius: 3).turned(-28, at: CGPoint(x: 46, y: 58)), tint: GlassTint(hue: 62, chroma: 0.14, lightness: 0.74), finish: .solid),
        GlassLayer(path: Path.box(28, -6.5, 8, 13, radius: 3).turned(-28, at: CGPoint(x: 46, y: 58)), tint: GlassTint(hue: 35, chroma: 0.21, lightness: 0.66), finish: .solid),
        GlassLayer(path: Path.box(-10, -6.5, 40, 13, radius: 2).turned(-28, at: CGPoint(x: 46, y: 58)), tint: GlassTint(hue: 255, chroma: 0.005, lightness: 0.98), finish: .solid),
    ])

    static let vape = Self(backdrop: GlassTint(hue: 205, chroma: 0.11), layers: [
        GlassLayer(path: Path.box(-5, -36, 10, 14, radius: 4).turned(18, at: CGPoint(x: 41, y: 55)), tint: GlassTint(hue: 230, chroma: 0.04, lightness: 0.35), finish: .solid),
        GlassLayer(path: Path.box(-10, -24, 20, 56, radius: 9).turned(18, at: CGPoint(x: 41, y: 55)), tint: GlassTint(hue: 225, chroma: 0.12, lightness: 0.5), finish: .solid),
        GlassLayer(path: Path.circle(x: 0, y: 12, radius: 3.2).turned(18, at: CGPoint(x: 41, y: 55)), tint: GlassTint(hue: 180, chroma: 0.12, lightness: 0.92), finish: .solid),
        GlassLayer(path: .cloud(x: 64, y: 36)),
    ])

    static let joint = Self(backdrop: GlassTint(hue: 138, chroma: 0.13), layers: [
        GlassLayer(path: .fan(length: 46, width: 13).turned(0, at: CGPoint(x: 50, y: 70)), tint: GlassTint(hue: 143, chroma: 0.16, lightness: 0.5), finish: .solid),
        GlassLayer(path: Path.cone(length: 66, mouth: 7, tip: 16).turned(-24, at: CGPoint(x: 48, y: 66)), tint: GlassTint(hue: 95, chroma: 0.02, lightness: 0.97), finish: .solid),
    ])

    static let bowl = Self(backdrop: GlassTint(hue: 283), layers: [
        GlassLayer(path: .line(from: CGPoint(x: 58, y: 66), to: CGPoint(x: 76, y: 44)), finish: .line(4.5), opacity: 0.9),
        GlassLayer(path: .bowl(top: 34, bottom: 45, topHalf: 8, bottomHalf: 4, x: 77), tint: GlassTint(hue: 145, chroma: 0.16, lightness: 0.62), finish: .solid),
        GlassLayer(path: .flask(top: 60, bottom: 81, neck: 14.5, base: 20.5, x: 44), tint: GlassTint(hue: 235, chroma: 0.13, lightness: 0.68), finish: .solid),
        GlassLayer(path: .flask(top: 16, bottom: 84, neck: 7, base: 23.5, x: 44), finish: .clear),
    ])

    static let hookah = Self(backdrop: GlassTint(hue: 340, chroma: 0.15, lightness: 0.66), layers: [
        GlassLayer(path: .hose, tint: GlassTint(hue: 60, chroma: 0.11, lightness: 0.86), finish: .line(4)),
        GlassLayer(path: .box(41.5, 27, 6, 28, radius: 3), tint: GlassTint(hue: 80, chroma: 0.1, lightness: 0.85), finish: .solid),
        GlassLayer(path: .circle(x: 44.5, y: 38, radius: 6), tint: GlassTint(hue: 80, chroma: 0.1, lightness: 0.85), finish: .solid),
        GlassLayer(path: .bowl(top: 16, bottom: 28, topHalf: 10, bottomHalf: 5, x: 44.5), tint: GlassTint(hue: 25, chroma: 0.17, lightness: 0.55), finish: .solid),
        GlassLayer(path: .flask(top: 69, bottom: 81.5, neck: 14, base: 16.5, x: 44.5), tint: GlassTint(hue: 320, chroma: 0.17, lightness: 0.52), finish: .solid),
        GlassLayer(path: .flask(top: 48, bottom: 84, neck: 6.5, base: 19.5, x: 44.5), finish: .clear),
    ])

    static let somethingElse = Self(backdrop: GlassTint(hue: 262, chroma: 0.08), layers: [
        GlassLayer(path: .line(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 77, y: 77)), tint: GlassTint(hue: 262, chroma: 0.09, lightness: 0.45), finish: .line(10)),
        GlassLayer(path: .circle(x: 44, y: 44, radius: 24)),
    ])

    // MARK: Heroes

    /// A journal arriving from another app.
    static let journal = Self(backdrop: GlassTint(hue: 5), layers: [
        GlassLayer(path: .box(24, 18, 46, 62, radius: 8), tint: GlassTint(hue: 5, chroma: 0.18, lightness: 0.6), finish: .solid),
        GlassLayer(path: .box(31, 18, 43, 62, radius: 8), tint: GlassTint(hue: 5, chroma: 0.01, lightness: 0.98)),
        GlassLayer(path: .line(from: CGPoint(x: 52.5, y: 32), to: CGPoint(x: 52.5, y: 62)), tint: GlassTint(hue: 5, chroma: 0.19, lightness: 0.6), finish: .line(6)),
        GlassLayer(path: .arrowhead(x: 52.5, y: 64, half: 11), tint: GlassTint(hue: 5, chroma: 0.19, lightness: 0.6), finish: .line(6)),
    ])

    /// Two screens holding one journal.
    static let devices = Self(backdrop: GlassTint(hue: 245), layers: [
        GlassLayer(path: .box(18, 24, 46, 52, radius: 8), tint: GlassTint(hue: 245, chroma: 0.14, lightness: 0.52), finish: .solid),
        GlassLayer(path: .box(48, 36, 32, 46, radius: 8)),
        GlassLayer(path: .line(from: CGPoint(x: 56, y: 50), to: CGPoint(x: 72, y: 50)), tint: GlassTint(hue: 245, chroma: 0.14, lightness: 0.52), finish: .line(3.4)),
        GlassLayer(path: .line(from: CGPoint(x: 56, y: 59), to: CGPoint(x: 66, y: 59)), tint: GlassTint(hue: 245, chroma: 0.14, lightness: 0.52), finish: .line(3.4)),
    ])

    /// One reminder.
    static let bell = Self(backdrop: GlassTint(hue: 62, chroma: 0.15, lightness: 0.78), layers: [
        GlassLayer(path: .circle(x: 50, y: 76, radius: 7), tint: GlassTint(hue: 40, chroma: 0.17, lightness: 0.62), finish: .solid),
        GlassLayer(path: .bell),
    ])
}
