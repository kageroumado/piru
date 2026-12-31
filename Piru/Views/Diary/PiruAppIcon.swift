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

    var isFounderOnly: Bool {
        self == .founder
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
