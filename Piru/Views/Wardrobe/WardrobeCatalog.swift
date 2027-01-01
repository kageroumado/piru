import Foundation
import simd

/// Everything Piru can wear, as `design-system/wardrobe/export.mjs` writes it:
/// the pieces with their colors, the tree of parts each is made of, how every
/// part moves, and which pieces cannot be worn together.
///
/// The models are edited in `design-system/wardrobe`, never here.
nonisolated struct WardrobeCatalog: Decodable {
    let waves: [String]
    let reactions: [String]
    let properties: [String]
    let moods: [String]
    let slots: [String]
    let skins: [Capsule]
    let pieces: [Piece]
    let collections: [Collection]
    let parts: [Part]
    let looks: [Look]
    let pairs: [[String]]
    let meshes: [Mesh]

    /// A capsule's colors, as linear Display P3. A material that names one of these roles takes its color from here.
    struct Capsule: Decodable, Identifiable {
        let id: String
        let top, bot, seam, heart, outline, line: SIMD3<Float>

        func color(_ role: String) -> SIMD3<Float>? {
            switch role {
            case "top": top
            case "bot": bot
            case "seam": seam
            case "heart": heart
            case "outline": outline
            case "line": line
            default: nil
            }
        }
    }

    struct Piece: Decodable, Identifiable {
        let id: String
        let slot: String
        /// How many Diary pages it takes, when it is on the earned track.
        let pages: Int
        /// The collection it belongs to; `nil` puts it on the Diary's earned track.
        let collection: String?
        /// Parts of the face this piece takes the place of.
        let hides: [String]
        let colors: [Tint]
        let styles: [Style]

        var prize: DiaryTrack.Prize {
            DiaryTrack.Prize(id: id, pages: pages)
        }

        /// What kind of collection it is in; `nil` on the earned track.
        var kind: Collection.Kind? {
            collection.flatMap { WardrobeCatalog.collectionByID[$0]?.kind }
        }

        func style(_ id: String?) -> Style {
            styles.first { $0.id == id } ?? styles[0]
        }

        func colorIndex(_ name: String?) -> Int {
            colors.firstIndex { $0.name == name } ?? 0
        }
    }

    /// Pieces that are had together, and the scene that comes with them.
    struct Collection: Decodable, Identifiable {
        enum Kind: String, Decodable {
            /// Comes with Piru Pro.
            case pro
            /// Sold whole, once.
            case shop
            /// Sold whole between its dates, then never again.
            case season
        }

        let id: String
        let kind: Kind
        let pieces: [String]
        /// A `MascotScenery` raw value.
        let scene: String?
    }

    struct Tint: Decodable {
        let name: String
        /// The swatch's two halves.
        let swatch: [Half]

        enum Half: Decodable {
            /// Display P3 components under P3's transfer curve, as `Color(.displayP3, …)` takes them.
            case color(P3Color)
            /// A color of the capsule Piru has on.
            case role(String)

            init(from decoder: any Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let role = try? value.decode(String.self) {
                    self = .role(role)
                } else {
                    self = try .color(value.decode(P3Color.self))
                }
            }
        }
    }

    struct Style: Decodable, Identifiable {
        let id: String
        let nodes: [Node]
        let draws: [Draw]
        let motion: [Motion]
        /// Materials, one list per color.
        let paints: [[Paint]]
        /// Left, bottom, right, top, seen from the front.
        let bounds: [Float]
    }

    /// The capsule itself and the two things that show a mood: `zzz` and `cup`.
    struct Part: Decodable {
        let id: String
        let nodes: [Node]
        let draws: [Draw]
        let motion: [Motion]
        let paints: [[Paint]]
    }

    struct Node: Decodable {
        let parent: Int
        let at, turn, scale: SIMD3<Float>
        let yxz: Bool?
        /// A part of the face that is shown and hidden.
        let role: String?
    }

    struct Draw: Decodable {
        let node: Int
        let mesh: Int
        let material: Int
        /// A soft part: the joints that bend it and where each sat at rest.
        let joints: [Int]?
        let pivots: [SIMD3<Float>]?
        /// Drawn without the sticker outline.
        let plain: Bool?
        let order: Int?
    }

    /// A material. Its colors are linear Display P3, the space the renderer lights in.
    struct Paint: Decodable {
        let color: SIMD3<Float>
        let skin: String?
        let rough: Float?
        let metal: Float?
        let glow: SIMD3<Float>?
        let opacity: Float?
        let faceted: Bool?
        let unlit: Bool?
        let twoSided: Bool?
    }

    struct Look: Decodable, Identifiable {
        let name: String
        let pieces: [String]
        let colors: [String: String]

        var id: String {
            name
        }
    }

    struct Mesh: Decodable {
        let vertices, indices, count: Int
        let middle, half: SIMD3<Float>
    }

    /// One line of motion: a part, what of it moves, how in each mood, and what
    /// it does when Piru reacts.
    struct Motion: Decodable {
        let node: Int
        let on: Int
        /// Per mood: pose, swing, speed, offset, wave.
        let moods: [[Float]]
        /// Kind, size, seconds, turns, delay.
        let react: [Float]?
    }
}

nonisolated extension WardrobeCatalog {
    static let shared: WardrobeCatalog = {
        guard let url = Bundle.main.url(forResource: "wardrobe", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { fatalError("wardrobe.json is missing from the bundle") }
        do {
            return try JSONDecoder().decode(WardrobeCatalog.self, from: data)
        } catch {
            fatalError("wardrobe.json does not match WardrobeCatalog: \(error)")
        }
    }()

    /// The Diary's earned track: every piece in no collection.
    static let trackPrizes = shared.pieces.filter { $0.collection == nil }.map(\.prize)

    static let collectionByID = Dictionary(uniqueKeysWithValues: shared.collections.map { ($0.id, $0) })

    static let byID = Dictionary(uniqueKeysWithValues: shared.pieces.map { ($0.id, $0) })

    private static let clashes: Set<Set<String>> = Set(shared.pairs.map(Set.init))

    /// Whether two pieces can be worn at the same time: they do not sit in the
    /// same place, and neither goes through the other in any mood.
    static func fit(_ first: String, _ second: String) -> Bool {
        first == second || !clashes.contains([first, second])
    }

    func capsule(_ id: String) -> Capsule {
        skins.first { $0.id == id } ?? skins[0]
    }

    func part(_ id: String) -> Part {
        parts.first { $0.id == id } ?? parts[0]
    }
}

nonisolated extension Outfit {
    /// Puts a piece on. Whatever it cannot be worn with comes off, and is returned.
    @discardableResult
    mutating func putOn(_ piece: String) -> [String] {
        guard !wears(piece) else { return [] }
        let off = pieces.filter { !WardrobeCatalog.fit($0, piece) }
        pieces.removeAll(where: off.contains)
        pieces.append(piece)
        return off
    }

    mutating func takeOff(_ piece: String) {
        pieces.removeAll { $0 == piece }
    }

    mutating func wear(_ look: WardrobeCatalog.Look) {
        pieces = []
        for (piece, color) in look.colors {
            choices[piece, default: Choice()].color = color
        }
        for piece in look.pieces {
            putOn(piece)
        }
    }

    /// A few of the pieces in `earned` that go together, in colors of their own.
    mutating func surprise(from earned: Set<String>, using generator: inout some RandomNumberGenerator) {
        pieces = []
        let wanted = Int.random(in: 3 ... 6, using: &generator)
        for piece in WardrobeCatalog.shared.pieces.filter({ earned.contains($0.id) }).shuffled(using: &generator) where pieces.count < wanted {
            guard pieces.allSatisfy({ WardrobeCatalog.fit($0, piece.id) }) else { continue }
            pieces.append(piece.id)
            choices[piece.id] = Choice(
                color: piece.colors.randomElement(using: &generator)?.name,
                style: piece.styles.randomElement(using: &generator)?.id,
            )
        }
    }
}
