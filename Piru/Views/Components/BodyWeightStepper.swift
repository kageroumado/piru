import SwiftUI

/// The body-weight stepper of Settings ▸ Your Body and onboarding. It stores
/// kilograms and shows and steps in the person's own unit: pounds under the US
/// and UK measurement systems, kilograms elsewhere.
///
/// Exposes its decrement button, editable weight value, and increment button as
/// distinct accessible controls with formatted weight text rather than folding
/// them into an opaque numeric slider.
struct BodyWeightStepper: View {
    @Binding var weightKg: Double

    @State private var stepTick = 0
    @State private var editText = ""
    @FocusState private var focused: Bool

    private enum Metrics {
        static let stepSize: Double = 1
        static let buttonSide: CGFloat = 38
    }

    var body: some View {
        let locale = AppLanguageRuntime.locale
        let unit = UnitMass.bodyWeightEntry(for: locale)
        let shownValue = Self.shown(weightKg, in: unit)
        let unitSymbol = Self.symbol(of: unit, locale: locale)
        let formatted = Self.formattedDisplay(weightKg, in: unit, locale: locale)

        HStack(spacing: Spacing.xl) {
            stepButton(
                systemImage: "minus",
                label: "Decrease",
                identifier: "yourBody.weight.decrement",
            ) {
                bump(to: max(0, shownValue - Metrics.stepSize), in: unit)
            }

            amountField(
                shownValue: shownValue,
                unitSymbol: unitSymbol,
                formattedDisplay: formatted,
                locale: locale,
            )

            stepButton(
                systemImage: "plus",
                label: "Increase",
                identifier: "yourBody.weight.increment",
            ) {
                bump(to: shownValue + Metrics.stepSize, in: unit)
            }
        }
        .phaseAnimator([1.0, 1.03], trigger: stepTick) { content, scale in
            content.scaleEffect(scale)
        } animation: { _ in
            .snappy(duration: 0.15)
        }
        .sensoryFeedback(.increase, trigger: stepTick)
        .padding(.vertical, Spacing.xs)
        .onAppear {
            editText = InventoryStepperRow.editString(for: shownValue, locale: locale)
        }
        .onChange(of: editText) { _, newText in
            if let parsed = InventoryStepperRow.parseAmount(newText, locale: locale),
               abs(parsed - shownValue) > 1e-12 {
                commitShownValue(parsed, in: unit)
            }
        }
        .onChange(of: weightKg) { _, newKg in
            let nextShown = Self.shown(newKg, in: unit)
            let parsed = InventoryStepperRow.parseAmount(editText, locale: locale)
            if !focused || parsed == nil || abs((parsed ?? -1) - nextShown) > 1e-9 {
                editText = InventoryStepperRow.editString(for: nextShown, locale: locale)
            }
        }
        .onChange(of: focused) { _, _ in
            editText = InventoryStepperRow.editString(for: Self.shown(weightKg, in: unit), locale: locale)
        }
    }

    private func amountField(
        shownValue: Double,
        unitSymbol: String,
        formattedDisplay: String,
        locale: Locale,
    ) -> some View {
        let displayText = Self.formattedNumber(shownValue, locale: locale)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            ZStack(alignment: .trailing) {
                Text(verbatim: displayText)
                    .font(.piru(.title2, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .opacity(focused ? 0 : 1)
                if focused {
                    let sizing = amountSizingText(displayText: displayText)
                    Text(verbatim: sizing)
                        .font(.piru(.title2, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                    Text(verbatim: sizing)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                }
            }
            .overlay(alignment: .trailing) {
                TextField("0", text: $editText)
                    .decimalKeyboard()
                    .multilineTextAlignment(.trailing)
                    .font(.piru(.title2, weight: .semibold))
                    .monospacedDigit()
                    .focused($focused)
                    .opacity(focused ? 1 : 0)
                    .accessibilityLabel(Text("Your body weight"))
                    .accessibilityValue(Text(verbatim: formattedDisplay))
                    .accessibilityIdentifier("yourBody.weight.field")
            }

            Text(verbatim: unitSymbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: Metrics.buttonSide)
        .contentShape(Rectangle())
        .accessibilityElement(children: focused ? .contain : .ignore)
        .accessibilityLabel(Text("Your body weight"))
        .accessibilityValue(Text(verbatim: formattedDisplay))
        .accessibilityIdentifier("yourBody.weight.value")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { focused = true }
    }

    private func stepButton(
        systemImage: String,
        label: LocalizedStringKey,
        identifier: String,
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: Metrics.buttonSide, height: Metrics.buttonSide)
                .background(Color.platformSecondarySystemFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }

    private func bump(to newShownValue: Double, in unit: UnitMass) {
        stepTick += 1
        let snapped = (newShownValue / Metrics.stepSize).rounded() * Metrics.stepSize
        commitShownValue(snapped, in: unit)
    }

    private func commitShownValue(_ newValue: Double, in unit: UnitMass) {
        guard newValue != Self.shown(weightKg, in: unit) else { return }
        weightKg = Measurement(value: newValue, unit: unit).converted(to: .kilograms).value
    }

    private func amountSizingText(displayText: String) -> String {
        let longer = editText.count > displayText.count ? editText : displayText
        let base = longer + "0"
        return base.count < 4 ? "0000" : base
    }

    /// The stored kilograms in `unit`, to a tenth: 75 kg reads "165.3 lb".
    static func shown(_ kilograms: Double, in unit: UnitMass) -> Double {
        (Measurement(value: kilograms, unit: UnitMass.kilograms).converted(to: unit).value * 10).rounded() / 10
    }

    /// The numeric portion formatted to at most one decimal place without float noise.
    static func formattedNumber(_ value: Double, locale: Locale = AppLanguageRuntime.locale) -> String {
        value.formatted(
            .number
                .locale(locale)
                .precision(.fractionLength(0 ... 1)),
        )
    }

    /// Clean weight string for display and accessibility ("132.3 lb", "60 kg").
    static func formattedDisplay(
        _ kilograms: Double,
        in unit: UnitMass,
        locale: Locale = AppLanguageRuntime.locale,
    ) -> String {
        "\(formattedNumber(shown(kilograms, in: unit), locale: locale)) \(symbol(of: unit, locale: locale))"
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
