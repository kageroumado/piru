import SwiftUI

/// The body-weight stepper of Settings ▸ Your Body and onboarding. It stores
/// kilograms and shows and steps in the person's own unit: pounds under the US
/// and UK measurement systems, kilograms elsewhere.
struct BodyWeightStepper: View {
    @Binding var weightKg: Double

    var body: some View {
        let locale = AppLanguageRuntime.locale
        let unit = UnitMass.bodyWeightEntry(for: locale)
        InventoryStepperRow(
            value: Binding(
                get: { Self.shown(weightKg, in: unit) },
                // The field hands back what it showed when it loses focus; writing that
                // rounded figure would move the weight and mark a Health value manual.
                set: { newValue in
                    guard newValue != Self.shown(weightKg, in: unit) else { return }
                    weightKg = Measurement(value: newValue, unit: unit).converted(to: .kilograms).value
                },
            ),
            unit: Self.symbol(of: unit, locale: locale),
            label: "Your body weight",
            stepBasis: 10,
        )
    }

    /// The stored kilograms in `unit`, to a tenth: 75 kg reads "165.3 lb".
    static func shown(_ kilograms: Double, in unit: UnitMass) -> Double {
        (Measurement(value: kilograms, unit: UnitMass.kilograms).converted(to: unit).value * 10).rounded() / 10
    }

    /// The unit's short symbol in `locale`'s language: "kg", "lb", "кг", "磅".
    static func symbol(of unit: UnitMass, locale: Locale) -> String {
        let key = "\(locale.identifier) \(unit.symbol)"
        if let cached = symbols[key] { return cached }
        #if os(Android)
            // Android's Foundation has no MeasurementFormatter: the unit's own symbol.
            let symbol = unit.symbol
        #else
            let formatter = MeasurementFormatter()
            formatter.locale = locale
            formatter.unitStyle = .short
            formatter.unitOptions = .providedUnit
            let symbol = formatter.string(from: unit)
        #endif
        symbols[key] = symbol
        return symbol
    }

    private static var symbols: [String: String] = [:]
}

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

extension Measurement where UnitType == UnitMass {
    /// A body weight to the whole unit, in the person's own system and the app
    /// language: "75 kg", "166 lb", "11 st, 12 lb", "75 кг".
    var bodyWeightFormatted: String {
        formatted(.measurement(
            width: .abbreviated,
            usage: .personWeight,
            numberFormatStyle: .number.precision(.fractionLength(0)),
        ).locale(AppLanguageRuntime.locale))
    }
}

extension UserProfileStore {
    /// The population default that stands in for an unset weight.
    static var defaultWeight: Measurement<UnitMass> {
        Measurement(value: defaultWeightKg, unit: .kilograms)
    }
}
