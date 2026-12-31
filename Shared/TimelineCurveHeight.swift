import SwiftUI

/// How tall each curve on a session graph is drawn. Persisted as
/// `sessionCurveHeight` in the app-group defaults.
nonisolated enum TimelineCurveHeight: String, Codable, CaseIterable, Sendable, Hashable {
    /// Every dose is scaled by its strength on its substance's own ladder
    /// (`amount / heavy`), and the strongest curve on the graph fills its
    /// height, so a heavy dose stands over a light one of something else.
    case doseStrength
    /// Every substance is scaled to itself: its highest moment reaches the top
    /// of the graph, and its other doses keep their size against that one.
    case ownPeak

    var title: LocalizedStringKey {
        switch self {
        case .doseStrength: "By Dose"
        case .ownPeak: "Own Peak"
        }
    }

    /// One line on what the height then tells you.
    var explanation: LocalizedStringKey {
        switch self {
        case .doseStrength: "Curves compare across substances: a heavy dose of one stands taller than a light dose of another."
        case .ownPeak: "Each substance's highest point reaches the top, so every curve reads against itself."
        }
    }
}
