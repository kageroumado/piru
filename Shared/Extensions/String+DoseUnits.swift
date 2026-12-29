import Foundation

nonisolated extension String {
    /// The plural count units that read singular at exactly one: "units"
    /// (legacy/imported alcohol doses), counted pieces, and inhaled/buccal counts.
    static let singularizableCountUnits: Set<String> = [
        "units", "tabs", "caps", "drops", "pumps", "scoops", "pens", "clicks",
        "puffs", "hits", "cigarettes", "pouches", "joints", "bowls", "packs",
    ]

    /// Units that name what was used and are never counted: they stand beside
    /// a ``RelativeAmount`` ("Usual vape").
    static let uncountedUnits: Set<String> = ["vape", "hookah"]

    /// A stored unit as the reader sees it beside an amount. Stored units are
    /// English data ("mg", "tabs"); the count units read in the app
    /// language and agree with the amount as printed ("1 tab", "1,5 comprimé",
    /// "2 comprimés", "2 片"). A count unit stored with other casing keeps it
    /// and stays English, and mass, volume and every other unit pass through
    /// untouched.
    func unitDisplay(for amount: Double) -> String {
        if Self.uncountedUnits.contains(self) { return Self.localizedCountUnit(self) ?? self }
        guard Self.singularizableCountUnits.contains(lowercased()) else { return self }
        let localized = self == lowercased()
        let language = AppLanguageRuntime.localization
        let belowTwo = localized && (language.hasPrefix("fr") || language.hasPrefix("pt"))
        let english = Self.takesSingular(amount, singularBelowTwo: belowTwo) ? String(dropLast()) : self
        guard localized else { return english }
        return Self.localizedCountUnit(english) ?? english
    }

    /// Whether a count reads singular, judged on the amount rounded as
    /// ``Double/doseFormatted`` prints it, so a stored 0.9996 that shows as "1"
    /// agrees with it. English and Spanish take the singular at one only;
    /// French and Brazilian Portuguese take it from 0 up to 2 (CLDR "one":
    /// "1,5 comprimé", "1,5 comprimido").
    static func takesSingular(_ amount: Double, singularBelowTwo: Bool) -> Bool {
        let shown = (Swift.abs(amount) * 100).rounded() / 100
        return singularBelowTwo ? shown < 2 : shown == 1
    }

    /// The unit as a picker or menu lists it: a count unit in its plural.
    var unitChoiceLabel: String {
        unitDisplay(for: 2)
    }

    private static func localizedCountUnit(_ english: String) -> String? {
        switch english {
        case "tab": String(localized: "tab", comment: "Count unit after a number: one tablet")
        case "tabs": String(localized: "tabs", comment: "Count unit after a number: tablets")
        case "cap": String(localized: "cap", comment: "Count unit after a number: one capsule")
        case "caps": String(localized: "caps", comment: "Count unit after a number: capsules")
        case "drop": String(localized: "drop", comment: "Count unit after a number: one drop")
        case "drops": String(localized: "drops", comment: "Count unit after a number: drops")
        case "pump": String(localized: "pump", comment: "Count unit after a number: one metered pump")
        case "pumps": String(localized: "pumps", comment: "Count unit after a number: metered pumps")
        case "scoop": String(localized: "scoop", comment: "Count unit after a number: one scoop")
        case "scoops": String(localized: "scoops", comment: "Count unit after a number: scoops")
        case "pen": String(localized: "pen", comment: "Count unit after a number: one injection pen dose")
        case "pens": String(localized: "pens", comment: "Count unit after a number: injection pens")
        case "click": String(localized: "click", comment: "Count unit after a number: one injection pen click")
        case "clicks": String(localized: "clicks", comment: "Count unit after a number: injection pen clicks")
        case "unit": String(localized: "unit", comment: "Count unit after a number: one unit")
        case "units": String(localized: "units", comment: "Count unit after a number: units")
        case "puff": String(localized: "puff", comment: "Count unit after a number: one puff")
        case "puffs": String(localized: "puffs", comment: "Count unit after a number: puffs")
        case "hit": String(localized: "hit", comment: "Count unit after a number: one hit")
        case "hits": String(localized: "hits", comment: "Count unit after a number: hits")
        case "cigarette": String(localized: "cigarette", comment: "Count unit after a number: one cigarette")
        case "cigarettes": String(localized: "cigarettes", comment: "Count unit after a number: cigarettes")
        case "joint": String(localized: "joint", comment: "Count unit after a number: one joint (cannabis cigarette)")
        case "joints": String(localized: "joints", comment: "Count unit after a number: joints (cannabis cigarettes)")
        case "bowl": String(localized: "bowl", comment: "Count unit after a number: one bowl of a pipe or bong")
        case "bowls": String(localized: "bowls", comment: "Count unit after a number: bowls of a pipe or bong")
        case "vape": String(localized: "vape", comment: "After a level, as in 'A little vape': an e-cigarette session")
        case "hookah": String(localized: "hookah", comment: "After a level, as in 'A little hookah': a water-pipe session")
        case "pouch": String(localized: "pouch", comment: "Count unit after a number: one pouch")
        case "pouches": String(localized: "pouches", comment: "Count unit after a number: pouches")
        case "pack": String(localized: "pack", comment: "Count unit after a number: one pack or container")
        case "packs": String(localized: "packs", comment: "Count unit after a number: packs or containers")
        default: nil
        }
    }
}
