import Foundation

/// What one unit of a solid combination product is called. Saved as the raw
/// value on ``CustomSubstanceEntry/unit``, so "per pill" reads in every row
/// that lists a product's components; a count of them reads through
/// ``quantityLabel(_:)``.
enum ProductUnitWord: String, CaseIterable, Identifiable {
    case pill
    case tablet
    case capsule
    case gram = "g"
    case milligram = "mg"
    case pump
    case drop
    case scoop

    var id: String {
        rawValue
    }

    /// The word a new solid product is saved under.
    static let standard: ProductUnitWord = .pill

    /// The known word `text` names, singular or plural, in any case: a product
    /// saved as "Tablets" reads as `.tablet`, "grams" reads as `.gram`. `nil`
    /// for a word typed freely into an older product ("dose", "sachet").
    init?(word text: String) {
        let lowered = text.trimmingCharacters(in: .whitespaces).lowercased()
        switch lowered {
        case "g", "gram", "grams", "gm":
            self = .gram
            return
        case "mg", "milligram", "milligrams", "mgs":
            self = .milligram
            return
        default:
            break
        }
        let singular = lowered.hasSuffix("s") ? String(lowered.dropLast()) : lowered
        guard let match = Self(rawValue: singular) else { return nil }
        self = match
    }

    /// The word on its own, for the form's picker.
    var pickerLabel: LocalizedStringResource {
        switch self {
        case .pill: "Pills"
        case .tablet: "Tablets"
        case .capsule: "Capsules"
        case .gram: "Grams (g)"
        case .milligram: "Milligrams (mg)"
        case .pump: "Pumps"
        case .drop: "Drops"
        case .scoop: "Scoops"
        }
    }

    /// "per pill", beside a component's amount, for a product saved under
    /// `word`: a known word or mL in the app language, any other word as typed.
    static func perUnitLabel(_ word: String) -> String {
        if CombinationComponent.isVolumeUnitWord(word) { return String(localized: "per mL") }
        switch Self(word: word) {
        case .pill: return String(localized: "per pill")
        case .tablet: return String(localized: "per tablet")
        case .capsule: return String(localized: "per capsule")
        case .gram: return String(localized: "per g")
        case .milligram: return String(localized: "per mg")
        case .pump: return String(localized: "per pump")
        case .drop: return String(localized: "per drop")
        case .scoop: return String(localized: "per scoop")
        case nil: return String(localized: "per \(word)")
        }
    }

    /// The component amount field's spoken label: "Amount per pill".
    static func amountPerUnitLabel(_ word: String) -> String {
        if CombinationComponent.isVolumeUnitWord(word) { return String(localized: "Amount per mL") }
        switch Self(word: word) {
        case .pill: return String(localized: "Amount per pill")
        case .tablet: return String(localized: "Amount per tablet")
        case .capsule: return String(localized: "Amount per capsule")
        case .gram: return String(localized: "Amount per g")
        case .milligram: return String(localized: "Amount per mg")
        case .pump: return String(localized: "Amount per pump")
        case .drop: return String(localized: "Amount per drop")
        case .scoop: return String(localized: "Amount per scoop")
        case nil: return String(localized: "Amount per \(word)")
        }
    }

    /// "1 pill", "2 pills".
    func quantityLabel(_ count: Int) -> String {
        switch self {
        case .pill:
            if count == 1 { return String(localized: "\(count) pill") }
            return String(localized: "\(count) pills")
        case .tablet:
            if count == 1 { return String(localized: "\(count) tablet") }
            return String(localized: "\(count) tablets")
        case .capsule:
            if count == 1 { return String(localized: "\(count) capsule") }
            return String(localized: "\(count) capsules")
        case .gram:
            return "\(count) g"
        case .milligram:
            return "\(count) mg"
        case .pump:
            if count == 1 { return String(localized: "\(count) pump") }
            return String(localized: "\(count) pumps")
        case .drop:
            if count == 1 { return String(localized: "\(count) drop") }
            return String(localized: "\(count) drops")
        case .scoop:
            if count == 1 { return String(localized: "\(count) scoop") }
            return String(localized: "\(count) scoops")
        }
    }
}

extension CustomSubstanceEntry {
    /// `amount` of this product as the user counts it: "2 pills" for a solid,
    /// "0.5 mL" for a liquid, "1.5 g" for a cream or powder. A word typed
    /// freely into an older product is shown as it was typed ("2 dose").
    func quantityLabel(_ amount: Double) -> String {
        Self.quantityLabel(amount, unitWord: unit, isLiquid: isLiquidCombination)
    }

    /// ``quantityLabel(_:)`` for a product not saved yet: its unit word and
    /// whether it is a liquid.
    static func quantityLabel(_ amount: Double, unitWord: String, isLiquid: Bool) -> String {
        if CombinationComponent.isWeightUnitWord(unitWord) {
            let symbol = ProductUnitWord(word: unitWord)?.rawValue ?? unitWord
            return "\(amount.doseFormatted) \(symbol)"
        }
        if isLiquid || CombinationComponent.isVolumeUnitWord(unitWord) {
            return "\(amount.doseFormatted) \(CombinationComponent.volumeUnitWord)"
        }
        let count = CombinationComponent.units(for: amount)
        if let word = ProductUnitWord(word: unitWord) {
            return word.quantityLabel(count)
        }
        return "\(count) \(unitWord)"
    }

    /// The amounts a product's quick-log card offers as chips: one and two
    /// units of a counted solid, half and one unit of a liquid or weight product.
    var quantityChips: [Double] {
        isMeasuredCombination ? [0.5, 1] : [1, 2]
    }
}

extension DailyDoseItem {
    /// One dose of this med as the user counts it: "2 pills" or "5 mL" for a
    /// med saved as a combination product, "20 mg" for anything else.
    @MainActor var doseLabel: String {
        if let product = CustomSubstanceStore.current.combination(named: substance) {
            return product.quantityLabel(amount)
        }
        return "\(amount.doseFormatted) \(unit)"
    }
}
