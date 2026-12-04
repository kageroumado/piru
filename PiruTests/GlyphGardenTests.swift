import SwiftUI
import Testing
@testable import Piru

/// The Glyph skin's garden (`GlyphGarden.swift`, `GlyphGardenData.swift`).
@Suite("Glyph's garden")
struct GlyphGardenTests {
    @Test
    func `Every piece decodes to cells inside its own bounds, in inks the palette has`() {
        #expect(GlyphGarden.sources.count > 40)
        for source in GlyphGarden.sources {
            let cells = GlyphGarden.cells(of: source)
            #expect(!cells.isEmpty, "\(source.name) at \(source.at) is empty")
            for cell in cells {
                #expect(cell.column >= 0 && cell.column < source.columns)
                #expect(cell.row >= 0 && cell.row < source.rows)
                #expect(GlyphGarden.inkNames.indices.contains(cell.ink))
                #expect((1 ... 5).contains(cell.level))
            }
            // Four characters a cell, and nothing left over.
            let written = source.cells.split(separator: " ").reduce(0) { sum, run in
                sum + (run.split(separator: ":", maxSplits: 1).last?.count ?? 0)
            }
            #expect(written == cells.count * 4)
        }
    }

    @Test
    func `The skin has an ink for every name the data uses`() throws {
        guard case let .glyphGarden(tokens) = try #require(Skin.glyph.decorations).scene else {
            Issue.record("Glyph's scene is not the garden")
            return
        }
        #expect(tokens.inks.count == GlyphGarden.inkNames.count)
    }

    @Test
    func `The garden has its bed, its hero, grass, a vine, wisteria and petals`() {
        let sources = GlyphGarden.sources
        #expect(sources.count(where: { $0.kind == .plant }) >= 25)
        #expect(sources.contains { $0.name == "irisHero" && $0.kind == .plant })
        #expect(sources.contains { $0.name == "grass" && $0.kind == .strip })
        #expect(sources.contains { $0.name == "vine" && $0.kind == .strip })
        #expect(sources.count(where: { $0.kind == .hang }) >= 10)
        #expect(sources.count(where: { $0.kind == .tile }) == 1)
        // The hero stands over the bed.
        let hero = sources.first { $0.name == "irisHero" }
        let tallest = sources.filter { $0.kind == .plant }.map(\.rows).max()
        #expect(hero?.rows == tallest)
    }

    @Test
    func `The wind stays a breeze: no plant leans far, no cluster swings far`() {
        for source in GlyphGarden.sources {
            for step in 0 ..< 400 {
                let time = Double(step) * 0.37 + 800_000_000
                #expect(abs(GlyphGarden.wind(at: source.at, time: time)) <= 1)
                switch source.kind {
                case .plant: #expect(abs(GlyphGarden.lean(of: source, time: time)) <= 0.035)
                case .hang: #expect(abs(GlyphGarden.swing(of: source, time: time)) <= 0.1001)
                case .strip, .tile: break
                }
            }
        }
    }

    @Test
    func `A tall plant gives more in the wind than a short one`() throws {
        let plants = GlyphGarden.sources.filter { $0.kind == .plant }
        let tall = try #require(plants.max { $0.rows < $1.rows })
        let short = try #require(plants.min { $0.rows < $1.rows })
        var tallSwing = 0.0, shortSwing = 0.0
        for step in 0 ..< 2_000 {
            let time = Double(step) * 0.1
            tallSwing = max(tallSwing, abs(GlyphGarden.lean(of: tall, time: time)))
            shortSwing = max(shortSwing, abs(GlyphGarden.lean(of: short, time: time)))
        }
        #expect(tallSwing > shortSwing)
    }

    @Test
    func `The digits flicker piece by piece, each showing both frames about as long`() {
        var together = 0
        for step in 0 ..< 600 {
            let time = Double(step) * 0.05
            let shown = (0 ..< 20).count { GlyphGarden.showsSecondFrame(of: $0, time: time) }
            if shown == 0 || shown == 20 { together += 1 }
        }
        #expect(together == 0)
        for index in 0 ..< 20 {
            let second = (0 ..< 4_000).count { GlyphGarden.showsSecondFrame(of: index, time: Double($0) * 0.01) }
            #expect(second > 1_600 && second < 2_400)
        }
        // Before the reference date too.
        _ = GlyphGarden.showsSecondFrame(of: 3, time: -12.5)
    }

    @Test
    func `Petals only fall, and drift a little either way`() {
        var last = -Double.infinity
        for step in 0 ..< 500 {
            let fall = GlyphGarden.petalFall(time: Double(step) * 0.3)
            #expect(fall.height > last)
            #expect(abs(fall.width) <= 14)
            last = fall.height
        }
    }

    @Test
    func `Every ink has a name the paper can ask for`() throws {
        guard case let .glyphGarden(tokens) = try #require(Skin.glyph.decorations).scene else { return }
        for name in ["violet", "stem", "rose"] {
            #expect(GlyphGarden.inkNames.contains(name))
            #expect(tokens.ink(name) != .clear)
        }
        #expect(tokens.ink("no such ink") == .clear)
    }

    @Test
    func `Glyph is sold, bracketed, square and monospace`() {
        #expect(Skin.glyph.tier == .animated)
        #expect(Skin.glyph.cardBrackets != nil)
        #expect(Skin.glyph.chipCornerRadius == 0)
        #expect(Skin.glyph.fontDesign == .monospaced)
        #expect(Skin.glyph.decorations?.glyphs.isEmpty == true)
        #expect(Skin.glyph.decorations?.scene.frameRate == 20)
    }
}
