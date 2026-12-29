import Foundation

extension UnitMass {
    /// The unit a body weight is entered in: pounds under the US and UK
    /// measurement systems, kilograms elsewhere. The UK formats a weight in
    /// stones and pounds, and a stepper steps in its smaller unit.
    static func bodyWeightEntry(for locale: Locale) -> UnitMass {
        switch locale.measurementSystem {
        case .us, .uk: .pounds
        default: .kilograms
        }
    }
}
