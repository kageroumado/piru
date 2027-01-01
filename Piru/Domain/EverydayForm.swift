import Foundation

/// The everyday thing a dose came in when nobody weighed it: a cigarette, a
/// vape, a joint. Each is logged the way people talk about it, by the piece or
/// by how much next to their usual, and never as a guessed milligram figure.
nonisolated enum EverydayForm: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case cigarette
    case vape
    case joint
    case bowl
    case hookah

    /// How this form is measured.
    enum Measure: Hashable, Sendable {
        /// By the piece, halves included: two cigarettes, half a joint.
        case count
        /// By how much next to the person's own usual (``RelativeAmount``).
        case level
    }

    /// The pieces offered as one-tap chips; the stepper covers the rest.
    static let countChoices: [Double] = [0.5, 1, 2, 3]

    var id: String {
        rawValue
    }

    var measure: Measure {
        switch self {
        case .cigarette, .joint, .bowl: .count
        case .vape, .hookah: .level
        }
    }

    /// The unit the dose is stored in, as ``Swift/String/unitDisplay(for:)`` reads it.
    var unit: String {
        switch self {
        case .cigarette: "cigarettes"
        case .vape: "vape"
        case .joint: "joints"
        case .bowl: "bowls"
        case .hookah: "hookah"
        }
    }

    /// What it can hold, by canonical name, the usual one first.
    var substances: [String] {
        switch self {
        case .cigarette, .hookah: ["Nicotine"]
        case .joint, .bowl: ["Cannabis"]
        case .vape: ["Nicotine", "Cannabis"]
        }
    }

    init?(unit: String) {
        guard let form = Self.allCases.first(where: { $0.unit == unit }) else { return nil }
        self = form
    }

    /// Whether a dose in `unit` on `route` already says its route: every form
    /// is inhaled, so a row reads "Usual vape" or "2 joints" with no
    /// "inhalation" after it. A form logged on another route keeps the word.
    static func impliesRoute(unit: String, route: RouteOfAdministration) -> Bool {
        route == .inhalation && Self(unit: unit) != nil
    }

    /// The forms `substance` is inhaled in, in the order the unit menu lists them.
    static func forms(of substance: String, route: RouteOfAdministration) -> [Self] {
        route == .inhalation ? forms(of: substance) : []
    }

    /// The forms `substance` comes in, whatever route a dose is on. The dose
    /// editor offers them beside Weight on every route, and choosing one moves
    /// the dose to the inhaled route: Nicotine opens on Oral, and a vape must
    /// not depend on knowing to change the route first.
    static func forms(of substance: String) -> [Self] {
        allCases.filter { $0.substances.contains(substance) }
    }
}
