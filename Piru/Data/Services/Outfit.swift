import Foundation
import Observation

/// What Piru wears: any number of pieces, each with a color and a style, and the
/// capsule's own color.
///
/// Plain data, stored whole in the app group and carried by an export. A piece,
/// color or style this version does not know is kept as it was read: an outfit
/// made on a newer version survives an older one.
nonisolated struct Outfit: Codable, Equatable {
    struct Choice: Codable, Equatable {
        var color: String?
        var style: String?
    }

    /// A whole outfit put away under a name.
    struct Saved: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var pieces: [String]
        var choices: [String: Choice]
        var capsule: String
    }

    /// Piece ids, in the order they were put on.
    var pieces: [String]
    /// The color and style last picked for a piece, kept while it is off.
    var choices: [String: Choice]
    var capsule: String
    /// What is behind Piru: a ``MascotScenery``.
    var scenery: String = Outfit.sceneryDefault
    /// Pieces of the Club track earned while it was open. They are kept.
    var earned: Set<String> = []
    var saved: [Saved] = []

    static let sceneryDefault = "plain"
    static let defaultsKey = "piruOutfit"
    static let capsuleDefault = "classic"
    /// The first meeting: Piru in the ribbon.
    static let first = Outfit(pieces: ["ribbon"])

    init(pieces: [String], choices: [String: Choice] = [:], capsule: String = Outfit.capsuleDefault) {
        self.pieces = pieces
        self.choices = choices
        self.capsule = capsule
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pieces = try values.decodeIfPresent([String].self, forKey: .pieces) ?? []
        choices = try values.decodeIfPresent([String: Choice].self, forKey: .choices) ?? [:]
        capsule = try values.decodeIfPresent(String.self, forKey: .capsule) ?? Self.capsuleDefault
        scenery = try values.decodeIfPresent(String.self, forKey: .scenery) ?? Self.sceneryDefault
        earned = try values.decodeIfPresent(Set<String>.self, forKey: .earned) ?? []
        saved = try values.decodeIfPresent([Saved].self, forKey: .saved) ?? []
    }

    func wears(_ piece: String) -> Bool {
        pieces.contains(piece)
    }
}

/// The outfit Piru has on, persisted to the app group.
@Observable
@MainActor
final class OutfitStore {
    static let shared = OutfitStore(defaults: UserDefaults(suiteName: SkinDefaults.suite) ?? .standard)

    var outfit: Outfit {
        didSet {
            guard outfit != oldValue, let data = try? JSONEncoder().encode(outfit) else { return }
            defaults.set(data, forKey: Outfit.defaultsKey)
            changed()
        }
    }

    private let defaults: UserDefaults
    /// Runs after every change; the shared store redraws the widget.
    @ObservationIgnored var changed: () -> Void = {}

    init(defaults: UserDefaults) {
        self.defaults = defaults
        outfit = Self.stored(in: defaults)
    }

    /// Re-reads the outfit after an import rewrote it.
    func reloadFromDefaults() {
        outfit = Self.stored(in: defaults)
    }

    private static func stored(in defaults: UserDefaults) -> Outfit {
        guard let data = defaults.data(forKey: Outfit.defaultsKey),
              let outfit = try? JSONDecoder().decode(Outfit.self, from: data)
        else { return .first }
        return outfit
    }
}
