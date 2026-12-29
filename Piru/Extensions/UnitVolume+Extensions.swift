import Foundation

extension UnitVolume {
    /// Compact label for the unit picker.
    var shortLabel: String {
        switch self {
        case .milliliters: "mL"
        case .fluidOunces: "fl oz"
        default: symbol
        }
    }
}
