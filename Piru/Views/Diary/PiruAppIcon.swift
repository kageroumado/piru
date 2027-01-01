import Foundation

/// The app icons: the original drawing, and the same one in other colors. Made
/// by `design-system/icons/recolor.py`; the names here are its names.
nonisolated enum PiruAppIcon: String, CaseIterable, Identifiable {
    case piru
    case coral
    case honey
    case mint
    case sky
    case lilac
    case berry
    case midnight
    case snow
    case founder

    var id: String {
        rawValue
    }

    /// Who has it.
    enum Holder {
        case everyone
        case pro
        /// Installs from before Piru Pro.
        case founders
        /// Off sale, or waiting for its season's collection; Everything, Forever holds them all.
        case everything
    }

    var holder: Holder {
        switch self {
        case .piru: .everyone
        case .midnight, .snow: .pro
        case .founder: .founders
        case .coral, .lilac, .honey, .mint, .sky, .berry: .everything
        }
    }

    var isFounderOnly: Bool {
        holder == .founders
    }

    /// Icons in the picker: everyone's, Pro's, and the ones this person has.
    static func visibleCases(isFounder: Bool, hasEverything: Bool) -> [PiruAppIcon] {
        allCases.filter { icon in
            switch icon.holder {
            case .everyone, .pro: true
            case .founders: isFounder
            case .everything: hasEverything
            }
        }
    }

    /// Whether `self` can be selected now.
    func isUnlocked(isProOpen: Bool, hasEverything: Bool, isFounder: Bool) -> Bool {
        switch holder {
        case .everyone: true
        case .pro: isProOpen || hasEverything
        case .founders: isFounder
        case .everything: hasEverything
        }
    }

    init?(iconName: String) {
        guard let icon = Self.allCases.first(where: { $0.iconName == iconName }) else { return nil }
        self = icon
    }

    /// The bundle's name for it; `nil` is the icon the app came with.
    var iconName: String? {
        self == .piru ? nil : "Piru-\(rawValue)"
    }

    var previewName: String {
        "icon-\(rawValue)"
    }

    var title: LocalizedStringResource {
        switch self {
        case .piru: "Original"
        case .coral: "Coral"
        case .honey: "Honey"
        case .mint: "Mint"
        case .sky: "Sky"
        case .lilac: "Lilac"
        case .berry: "Berry"
        case .midnight: "Midnight"
        case .snow: "Snow"
        case .founder: "Founder"
        }
    }
}
