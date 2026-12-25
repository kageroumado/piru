import Foundation

enum RouteOfAdministration: String, Codable, CaseIterable, Identifiable, Sendable {
    case oral
    case sublingual
    /// Absorbed across the cheek mucosa — nicotine pouches, snus, buccal films.
    /// Distinct from `oral`: it bypasses first-pass metabolism, so it has its own
    /// (much shorter) duration profile. The bundled DB has carried buccal rows all
    /// along; without this case they parsed to `.other`, so a pouch showed an
    /// "Other" pill sorted last and defaulted to oral's six-hour curve.
    case buccal
    case insufflation
    case inhalation
    case intravenous
    case intramuscular
    case subcutaneous
    case transdermal
    /// Local surface application — creams, ointments, gels, and lotions applied
    /// to skin or mucosa for local action rather than systemic delivery.
    /// Distinct from `.transdermal` (systemic patches), so it draws no systemic
    /// effect or body-load curve.
    case topical
    case rectal
    case other

    var id: String {
        rawValue
    }

    /// True for routes that act locally at the application site without
    /// meaningful systemic exposure modeled by Piru's PK/PD curves.
    nonisolated var isLocalOnly: Bool {
        self == .topical
    }

    var displayName: String {
        switch self {
        case .oral: "Oral"
        case .sublingual: "Sublingual"
        case .buccal: "Buccal"
        case .insufflation: "Insufflation"
        case .inhalation: "Inhalation"
        case .intravenous: "Intravenous"
        case .intramuscular: "Intramuscular"
        case .subcutaneous: "Subcutaneous"
        case .transdermal: "Transdermal"
        case .topical: "Topical"
        case .rectal: "Rectal"
        case .other: "Other"
        }
    }

    var localizedName: LocalizedStringResource {
        switch self {
        case .oral: "Oral"
        case .sublingual: "Sublingual"
        case .buccal: "Buccal"
        case .insufflation: "Insufflation"
        case .inhalation: "Inhalation"
        case .intravenous: "Intravenous"
        case .intramuscular: "Intramuscular"
        case .subcutaneous: "Subcutaneous"
        case .transdermal: "Transdermal"
        case .topical: "Topical"
        case .rectal: "Rectal"
        case .other: "Other"
        }
    }
}

extension RouteOfAdministration {
    /// Parse a route string from TripSit/OpenFDA into our enum
    nonisolated static func from(string: String) -> RouteOfAdministration {
        switch string.lowercased().trimmingCharacters(in: .whitespaces) {
        case "oral", "oral_ir", "oral_er", "oral(benzedrex)", "oral(pure)": .oral
        case "sublingual": .sublingual
        case "buccal", "buccally", "pouch", "snus": .buccal
        case "insufflated", "insufflation", "insufflated(pure)", "intranasal", "nasal": .insufflation
        case "inhaled", "inhalation", "smoked", "vapourized", "vaporized": .inhalation
        case "intravenous", "iv", "i.v.": .intravenous
        case "intramuscular", "im", "i.m.": .intramuscular
        case "subcutaneous": .subcutaneous
        case "transdermal": .transdermal
        case "topical", "cutaneous", "topically": .topical
        case "rectal", "plugged": .rectal
        default: .other
        }
    }
}
