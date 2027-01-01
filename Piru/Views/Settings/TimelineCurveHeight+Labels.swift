import SwiftUI

/// The names Settings and the session menu give each height.
extension TimelineCurveHeight {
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
