import Foundation
import simd
import Testing
@testable import Piru

/// The rules every piece of the wardrobe keeps (AGENTS.md ▸ Piru's wardrobe), and
/// the outfit that holds them.
@MainActor
struct WardrobeTests {
    private let catalog = WardrobeCatalog.shared

    @Test
    func `Every id has a name in the app's languages`() {
        #expect(Set(catalog.pieces.map(\.id)) == Set(WardrobeNames.pieces.keys))
        #expect(Set(catalog.pieces.flatMap(\.colors).map(\.name)) == Set(WardrobeNames.colors.keys))
        #expect(Set(catalog.pieces.flatMap(\.styles).map(\.id)) == Set(WardrobeNames.styles.keys))
        #expect(Set(catalog.looks.map(\.name)) == Set(WardrobeNames.looks.keys))
        #expect(Set(catalog.skins.map(\.id)) == Set(WardrobeNames.capsules.keys))
    }

    @Test
    func `The motion words mean the same in the catalog and the app`() {
        #expect(catalog.properties == MascotMotion.Property.names)
        #expect(catalog.waves == MascotMotion.Wave.names)
        #expect(catalog.reactions == MascotMotion.Reaction.names)
        #expect(catalog.moods == ["calm", "glad", "sleepy", "resting"])
    }

    @Test(arguments: WardrobeCatalog.shared.pieces.map(\.id))
    func `A piece lives: it moves with the mood and reacts`(id: String) throws {
        let piece = try #require(WardrobeCatalog.byID[id])
        for style in piece.styles {
            #expect(style.motion.contains { $0.react != nil }, "\(id) does not react")
            let calm = style.motion.map { $0.moods[MascotMood.calm.rawValue] }
            for mood in [MascotMood.glad, .sleepy, .resting] {
                #expect(style.motion.map { $0.moods[mood.rawValue] } != calm, "\(id) ignores \(mood)")
            }
        }
        #expect(piece.colors.count >= 3, "\(id) needs alternate colors")
    }

    @Test
    func `Every part points at something that exists`() throws {
        let url = try #require(Bundle.main.url(forResource: "wardrobe", withExtension: "bin"))
        let size = try Data(contentsOf: url).count
        for mesh in catalog.meshes {
            #expect(mesh.indices + mesh.count * 2 <= size)
            #expect(mesh.vertices < mesh.indices)
        }
        for piece in catalog.pieces {
            for style in piece.styles {
                #expect(style.paints.count == piece.colors.count)
                for (index, node) in style.nodes.enumerated() {
                    #expect(node.parent < index)
                }
                for draw in style.draws {
                    #expect(catalog.meshes.indices.contains(draw.mesh))
                    #expect(style.paints.allSatisfy { $0.indices.contains(draw.material) })
                    // setVertexBytes holds 4 KB; a joint is 112 bytes.
                    #expect((draw.joints?.count ?? 1) <= 32)
                    #expect(draw.joints?.count == draw.pivots?.count)
                }
                #expect(style.motion.allSatisfy { style.nodes.indices.contains($0.node) && $0.moods.count == 4 })
            }
        }
    }

    @Test(arguments: WardrobeCatalog.shared.looks.map(\.name))
    func `A look can be worn whole`(name: String) throws {
        let look = try #require(catalog.looks.first { $0.name == name })
        var outfit = Outfit(pieces: [])
        outfit.wear(look)
        #expect(outfit.pieces == look.pieces)
        for (piece, color) in look.colors {
            #expect(WardrobeCatalog.byID[piece]?.colors.contains { $0.name == color } == true)
        }
    }

    @Test
    func `A hat goes with glasses, and takes the place of another hat`() {
        var outfit = Outfit(pieces: [])
        outfit.putOn("beret")
        #expect(outfit.putOn("glasses").isEmpty)
        #expect(outfit.putOn("witch") == ["beret"])
        #expect(outfit.pieces == ["glasses", "witch"])
        outfit.takeOff("glasses")
        #expect(outfit.pieces == ["witch"])
    }

    /// Pairs people will want that a change of shape can quietly break.
    @Test(arguments: [["catears", "headphones", "ribbon"], ["bunny", "headphones"], ["horns", "headphones"], ["witch", "cape", "cattail"]])
    func `These go together`(pieces: [String]) {
        var outfit = Outfit(pieces: [])
        for piece in pieces {
            #expect(outfit.putOn(piece).isEmpty)
        }
    }

    @Test
    func `A surprise never puts two pieces through each other`() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 50 {
            var outfit = Outfit(pieces: ["crown"])
            outfit.surprise(from: Set(catalog.pieces.map(\.id)), using: &generator)
            #expect(outfit.pieces.count >= 3)
            for first in outfit.pieces {
                #expect(outfit.pieces.allSatisfy { WardrobeCatalog.fit(first, $0) })
            }
        }
    }

    @Test
    func `An outfit is kept, and one from a newer version survives`() throws {
        let suite = "WardrobeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = OutfitStore(defaults: defaults)
        #expect(store.outfit == .first)
        store.outfit = Outfit(pieces: ["cap", "jetpack"], choices: ["cap": .init(color: "Denim", style: "flat")], capsule: "mint")
        #expect(OutfitStore(defaults: defaults).outfit == store.outfit)

        let newer = Data(#"{"pieces":["cap"],"mood":"dancing"}"#.utf8)
        #expect(try JSONDecoder().decode(Outfit.self, from: newer) == Outfit(pieces: ["cap"]))
    }

    @Test
    func `A reaction starts at rest, ends at rest`() {
        for reaction in [MascotMotion.Reaction.kick, .shake, .flap, .drop] {
            #expect(abs(reaction.value(0, turns: 2)) < 0.001)
            #expect(abs(reaction.value(1, turns: 2)) < 0.001)
        }
    }

    @Test
    func `Every piece can be drawn`() async throws {
        try #require(MascotRenderer.shared != nil)
        for piece in catalog.pieces {
            let outfit = Outfit(pieces: [piece.id])
            #expect(await MascotPictures.shared.picture(.init(outfit: outfit, piece: piece.id, dark: false, pixels: 32)) != nil)
        }
    }
}
