import SwiftUI

// Glyph's garden: the Glyph Garden Discord theme
// (`~/Developer/tools/glyph-garden-theme`), grown behind the app. Flowers
// drawn out of characters: digits fill the petals, `| / - \` make the stems
// and leaves, dots are the anthers. A bed along the bottom with Iris
// sanguinea as its hero, wisteria hanging from the top, loose petals falling.
//
// The plants are not drawn here. `GlyphGardenData.swift` holds them as the
// theme's own procedures grew them (`design-system/glyph-garden/export.mjs`),
// each cut to its bounds; `GardenAtlas` bakes each one into a picture, glow
// and all, once; and a frame only places those pictures: a rotation about a
// root for the wind, a swing from a hook for the wisteria, a slide for the
// petals. That is how the theme does it too, and why it is cheap: the picture
// moves, nothing is drawn again.

nonisolated enum GlyphGarden {
    enum Kind: Sendable {
        /// Stands on the ground at `at` points from the right edge and sways
        /// about its root.
        case plant
        /// Hangs from the top at `at` points from the right edge and swings.
        case hang
        /// Repeats along an edge: the grass along the bottom, the vine
        /// along the top.
        case strip
        /// Repeats both ways: the loose petals.
        case tile
    }

    /// One piece as the exporter wrote it.
    struct Source: Sendable {
        let name: String
        let kind: Kind
        let at: Double
        let columns: Int
        let rows: Int
        /// The column its root (or its hook) is in.
        let root: Double
        /// Rows between its bounds and the edge it grows from.
        let foot: Int
        /// Runs of cells along a row: `row,column:` and then four
        /// characters a cell (glyph, the second frame's glyph, ink, level).
        let cells: String
    }

    struct Cell: Sendable, Equatable {
        let column: Int
        let row: Int
        let glyph: Character
        /// The theme's second frame: three cells in ten show another digit.
        let second: Character
        /// An index into ``inkNames``.
        let ink: Int
        /// 1 … 5, a fifth of full strength each.
        let level: Int
    }

    static func cells(of source: Source) -> [Cell] {
        var cells: [Cell] = []
        for run in source.cells.split(separator: " ") {
            guard let colon = run.firstIndex(of: ":") else { continue }
            let place = run[..<colon].split(separator: ",")
            guard place.count == 2, let row = Int(place[0]), var column = Int(place[1]) else { continue }
            let body = Array(run[run.index(after: colon)...])
            var i = 0
            while i + 3 < body.count {
                let ink = Int(body[i + 2].asciiValue ?? 97) - 97
                cells.append(Cell(column: column, row: row, glyph: body[i], second: body[i + 1], ink: ink, level: body[i + 3].wholeNumberValue ?? 5))
                column += 1
                i += 4
            }
        }
        return cells
    }

    /// How much closer the bed stands than the theme plants it.
    static let spacing = 0.66

    /// The pitch of the paper's ruling by day, in points.
    static let ruling = 16.0

    /// Room round a picture for its glow.
    static let margin = 12.0

    /// The size of a piece's picture, in points.
    static func pictureSize(of source: Source) -> CGSize {
        CGSize(width: Double(source.columns) * cellWidth + margin * 2, height: Double(source.rows) * cellHeight + margin * 2)
    }

    // MARK: Motion

    /// The wind at a place along the bed, -1 … 1: two breezes that drift past
    /// each other, in gusts that come and go.
    static func wind(at x: Double, time: Double) -> Double {
        let gust = 0.55 + 0.45 * sin(time * 0.13 + x * 0.002)
        return (0.62 * sin(time * 0.9 + x * 0.011) + 0.38 * sin(time * 0.37 + x * 0.004 + 1.3)) * gust
    }

    /// How far a plant leans in the wind, in radians. A tall one gives more
    /// than a short one.
    static func lean(of source: Source, time: Double) -> Double {
        let tall = min(1, Double(source.rows) / 60)
        return wind(at: source.at, time: time) * (0.012 + 0.022 * tall)
    }

    /// A wisteria cluster swinging from its hook, in radians: a pendulum, the
    /// long ones slower.
    static func swing(of source: Source, time: Double) -> Double {
        let length = Double(source.rows) * cellHeight
        let pace = 1.5 / (1 + length / 140)
        return sin(time * pace + source.at * 0.37) * 0.07 + wind(at: source.at, time: time) * 0.03
    }

    /// Which of a piece's two frames shows: they trade about once a second,
    /// each piece in its own time, so the digits flicker without the garden
    /// blinking as one.
    static func showsSecondFrame(of index: Int, time: Double) -> Bool {
        let period = 1.7 + Double(index % 5) * 0.23
        let phase = (time / period + Double(index) * 0.37).truncatingRemainder(dividingBy: 1)
        return (phase < 0 ? phase + 1 : phase) >= 0.5
    }

    /// How far the petals have fallen, in points, and how far the air has
    /// carried them sideways.
    static func petalFall(time: Double) -> CGSize {
        CGSize(width: sin(time * 0.21) * 14, height: time * 11)
    }
}

nonisolated extension SkinGlyphGarden {
    /// An ink by the name the garden's data gives it.
    func ink(_ name: String) -> Color {
        guard let index = GlyphGarden.inkNames.firstIndex(of: name), inks.indices.contains(index) else { return .clear }
        return inks[index]
    }
}

// MARK: - The scene

nonisolated extension SceneRenderer {
    /// The page the garden is pressed on, by day. Black holds a garden by
    /// itself; pale paper with a flower bed at its foot is an empty sheet. So
    /// the sheet is a herbarium's: ruled in dots with a cross every fifth, a
    /// lilac wash coming down from the wisteria and a green one rising from
    /// the bed.
    func drawGardenPaper(_ tokens: SkinGlyphGarden, in context: inout GraphicsContext) {
        let w = Double(size.width), h = Double(size.height)
        let strength = (1 + figureStrength) / 2
        let lilac = tokens.ink("violet"), green = tokens.ink("stem"), rose = tokens.ink("rose")
        let page = Path(CGRect(origin: .zero, size: size))
        context.fill(page, with: .linearGradient(
            Gradient(stops: [
                .init(color: lilac.opacity(0.2 * strength), location: 0),
                .init(color: lilac.opacity(0.05 * strength), location: 0.3),
                .init(color: rose.opacity(0.04 * strength), location: 0.55),
                .init(color: green.opacity(0.1 * strength), location: 0.8),
                .init(color: green.opacity(0.22 * strength), location: 1),
            ]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: h),
        ))
        // The ruling keeps to the page, not to the tilt: it is the paper.
        let pitch = GlyphGarden.ruling
        var dots = Path(), crosses = Path()
        var row = 0
        var y = pitch / 2
        while y < h {
            var column = 0
            var x = pitch / 2
            while x < w {
                if row % 5 == 0, column % 5 == 0 {
                    crosses.addRect(CGRect(x: x - 2.5, y: y - 0.5, width: 5, height: 1))
                    crosses.addRect(CGRect(x: x - 0.5, y: y - 2.5, width: 1, height: 5))
                } else {
                    dots.addRect(CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2))
                }
                x += pitch
                column += 1
            }
            y += pitch
            row += 1
        }
        context.fill(dots, with: .color(lilac.opacity(0.3 * strength)))
        context.fill(crosses, with: .color(lilac.opacity(0.45 * strength)))
    }

    func drawGlyphGarden(_ tokens: SkinGlyphGarden, in context: inout GraphicsContext) {
        let sources = GlyphGarden.sources
        guard size.width > 0, size.height > 0, garden.count >= sources.count * 2 else { return }
        if !dark { drawGardenPaper(tokens, in: &context) }
        // Smaller than the theme prints them: a phone is a third of a chat
        // window wide, and a flower must not fill it. A preview card holds
        // the same garden smaller still.
        let unit = max(0.3, min(1, Double(size.width) / 520))
        // And closer: the theme's bed is spaced for that window too.
        let spacing = GlyphGarden.spacing
        let w = Double(size.width), h = Double(size.height)
        // Light, so on a page of copy it steps back half as far as a figure.
        let strength = (1 + figureStrength) / 2
        let margin = GlyphGarden.margin, cw = GlyphGarden.cellWidth, ch = GlyphGarden.cellHeight

        func picture(_ index: Int) -> GraphicsContext.ResolvedImage {
            context.resolve(garden[index * 2 + (GlyphGarden.showsSecondFrame(of: index, time: time) ? 1 : 0)])
        }
        /// A piece's picture with its root (or hook) at `pivot`, turned by `angle`.
        func place(_ index: Int, pivot: CGPoint, angle: Double, opacity: Double, hangs: Bool) {
            let source = sources[index]
            let image = picture(index)
            var layer = context
            layer.opacity = opacity
            layer.translateBy(x: pivot.x, y: pivot.y)
            layer.rotate(by: .radians(angle))
            layer.scaleBy(x: unit, y: unit)
            let left = -(source.root * cw + margin)
            // A cluster's hook is four points down its own grid.
            let top = hangs ? Double(source.foot) * ch - margin - 4 : -(Double(source.rows + source.foot) * ch + margin)
            layer.draw(image, in: CGRect(x: left, y: top, width: image.size.width, height: image.size.height))
        }
        /// A strip's picture, repeated along its edge from the right.
        func lay(_ index: Int, top: Bool, opacity: Double, shift: Double) {
            let source = sources[index]
            let image = picture(index)
            let span = Double(source.columns) * cw * unit
            var layer = context
            layer.opacity = opacity
            // One more to the right when the tilt has slid the row left.
            var x = w - span + shift + (shift < 0 ? span : 0)
            while x > -span {
                let y = top ? (Double(source.foot) * ch - margin) * unit : h - (Double(source.rows + source.foot) * ch + margin) * unit
                layer.draw(image, in: CGRect(x: x - margin * unit, y: y, width: image.size.width * unit, height: image.size.height * unit))
                x -= span
            }
        }

        let far = parallax(0.2), near = parallax(0.55)
        // Wisteria from the top: the vine, then each cluster on its own hook.
        for (index, source) in sources.enumerated() where source.kind == .strip && source.name == "vine" {
            lay(index, top: true, opacity: (dark ? 0.7 : 0.75) * strength, shift: far.width)
        }
        for (index, source) in sources.enumerated() where source.kind == .hang && source.at * unit < w + 40 {
            place(
                index, pivot: CGPoint(x: w - source.at * unit + far.width, y: 5 * unit), angle: GlyphGarden.swing(of: source, time: time),
                opacity: (dark ? 0.72 : 0.8) * strength, hangs: true,
            )
        }
        // Loose petals, falling: the tile slides down and round again.
        for (index, source) in sources.enumerated() where source.kind == .tile {
            let image = picture(index)
            let tile = CGSize(width: Double(source.columns) * cw * unit, height: Double(source.rows) * ch * unit)
            let fall = GlyphGarden.petalFall(time: time)
            let drop = (fall.height * unit).truncatingRemainder(dividingBy: tile.height)
            var layer = context
            layer.opacity = (dark ? 0.6 : 0.7) * strength
            var x = fall.width * unit - 20
            while x < w {
                var y = drop - tile.height
                while y < h {
                    layer.draw(image, in: CGRect(x: x - margin * unit, y: y - margin * unit, width: image.size.width * unit, height: image.size.height * unit))
                    y += tile.height
                }
                x += tile.width
            }
        }
        // The bed, as the exporter ordered it: tall ones first, so the short
        // ones stand in front, and the hero after them.
        let ground = h + near.height
        for (index, source) in sources.enumerated() where source.kind == .plant && (source.at * spacing - 220) * unit < w {
            place(
                index, pivot: CGPoint(x: w - source.at * spacing * unit + near.width, y: ground), angle: GlyphGarden.lean(of: source, time: time),
                opacity: (dark ? 0.88 : 0.9) * strength, hangs: false,
            )
        }
        for (index, source) in sources.enumerated() where source.kind == .strip && source.name == "grass" {
            lay(index, top: false, opacity: (dark ? 0.8 : 0.85) * strength, shift: near.width)
        }
    }
}
