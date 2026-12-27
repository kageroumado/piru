import Foundation

/// One drink preset of one substance, as search lists it: "coffee" finds Filter
/// Coffee and Espresso, each staged as that drink of caffeine.
struct DrinkDose: Identifiable, Hashable {
    let preset: DrinkPreset
    /// The canonical name of the substance the drink holds.
    let substance: String

    var id: String {
        "\(preset.kind.rawValue)|\(substance.lowercased())"
    }

    /// The substances whose drinks search lists, by canonical name.
    private static let substances = ["Caffeine", "Alcohol"]

    /// The drinks with a word that starts with `query`, in the app language or
    /// in English: their own name first ("coffee" → Filter Coffee), then the
    /// kind they belong to (→ Espresso). Three letters at least, so a short
    /// query stays on substances.
    static func matching(_ query: String) -> [(DrinkDose, Substance)] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 3 else { return [] }
        func matches(_ words: [String]) -> Bool {
            words
                .flatMap { $0.lowercased().split(whereSeparator: { $0 == " " || $0 == "_" }) }
                .contains { $0.hasPrefix(needle) || needle == "\($0)s" }
        }
        var byName: [(DrinkDose, Substance)] = []
        var byFamily: [(DrinkDose, Substance)] = []
        for name in substances {
            guard let substance = SubstanceLibrary.lookup(name),
                  let presets = substance.byVolumeDosing?.drinkPresets else { continue }
            for preset in presets {
                let hit = (Self(preset: preset, substance: substance.name), substance)
                if matches([String(localized: preset.name), preset.kind.rawValue]) {
                    byName.append(hit)
                } else if let family = preset.kind.family, matches([String(localized: family.word), family.english]) {
                    byFamily.append(hit)
                }
            }
        }
        return byName + byFamily
    }
}

extension DrinkPreset.Kind {
    /// The everyday word a drink also answers to in search ("coffee" for an
    /// espresso), localized and in English, or `nil` for one known only by name.
    var family: (word: LocalizedStringResource, english: String)? {
        switch self {
        case .espresso, .filterCoffee, .latte, .coldBrew: ("Coffee", "coffee")
        case .blackTea, .greenTea, .matcha: ("Tea", "tea")
        case .beer, .wine, .shot, .pint, .energyDrink, .largeEnergyDrink, .cola: nil
        }
    }
}
