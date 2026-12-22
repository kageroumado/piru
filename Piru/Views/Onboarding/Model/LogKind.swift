import SwiftUI

/// What a person usually logs: the one question the first run asks.
nonisolated enum LogKind: String, CaseIterable, Identifiable, Hashable {
    case medication
    case supplements
    case hormones
    case hotDrinks
    case drinks
    case everythingElse

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .medication: "Medication"
        case .supplements: "Supplements"
        case .hormones: "Hormones"
        case .hotDrinks: "Coffee & Tea"
        case .drinks: "Drinks"
        case .everythingElse: "Everything Else"
        }
    }

    var artwork: GlassArtwork {
        switch self {
        case .medication: .medication
        case .supplements: .supplements
        case .hormones: .hormones
        case .hotDrinks: .hotDrinks
        case .drinks: .drinks
        case .everythingElse: .everythingElse
        }
    }

    /// The question over this kind's list.
    var pickTitle: LocalizedStringResource {
        switch self {
        case .medication: "Which medication?"
        case .supplements: "Which supplement?"
        case .hormones: "Which one?"
        case .hotDrinks, .drinks, .everythingElse: "Find a substance"
        }
    }
}

extension EverydayForm {
    /// The pictures behind Everything Else name more than one: "Cigarettes".
    var pluralTitle: LocalizedStringResource {
        switch self {
        case .cigarette: "Cigarettes"
        case .vape, .joint, .bowl, .hookah: title
        }
    }

    var artwork: GlassArtwork {
        switch self {
        case .cigarette: .cigarette
        case .vape: .vape
        case .joint: .joint
        case .bowl: .bowl
        case .hookah: .hookah
        }
    }

    var logTitle: LocalizedStringResource {
        switch self {
        case .cigarette: "Log a Cigarette"
        case .vape: "Log a Vape"
        case .joint: "Log a Joint"
        case .bowl: "Log a Bowl"
        case .hookah: "Log a Hookah"
        }
    }
}
