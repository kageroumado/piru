import Foundation

nonisolated extension FixedWidthInteger {
    /// `value` toward zero as an integer. The plain conversion traps on a value
    /// past the type's range and on one that is not a number; here those are
    /// the nearest end of the range and 0.
    init(saturating value: Double) {
        self = Self(exactly: value.rounded(.towardZero)) ?? (value.isNaN ? 0 : (value < 0 ? .min : .max))
    }
}

nonisolated extension Double {
    /// Rounded to an `Int`, for printing a figure that was computed or stored
    /// and may be past `Int`'s range or no number at all.
    var roundedForDisplay: Int {
        Int(saturating: rounded())
    }

    /// Format a dose value with sensible rounding — no false precision
    var doseFormatted: String {
        let abs = Swift.abs(self)
        if abs == 0 { return "0" }
        if abs >= 100 { return String(format: "%.0f", self) } // 100+ → "250"
        if abs >= 10 { return trimZeros(format: "%.1f") } // 10–99 → "44.7"
        let text = trimZeros(format: "%.\(Self.fractionDigits(forDoseOf: abs))f") // "3.34", "0.68", "0.005"
        return text == "-0" ? "0" : text
    }

    /// Decimal places a dose below 10 prints with: two, or below 0.1 as many as
    /// keep two significant figures, so 0.005 mg reads "0.005" and never "0.01"
    /// or "0". Capped at six, past which no logged dose is meaningful.
    static func fractionDigits(forDoseOf abs: Double) -> Int {
        guard abs > 0, abs < 0.1 else { return 2 }
        return min(6, max(2, Int(-log10(abs).rounded(.down)) + 1))
    }

    /// `doseFormatted` with thousands separators — for stock figures, which run
    /// large (a 50,000 mg jar, 124,000 IU). Same rounding tiers as
    /// ``doseFormatted`` so it reads consistently, just grouped, with the app
    /// language's separators ("63 000" in French).
    var inventoryFormatted: String {
        let absV = Swift.abs(self)
        let fraction = absV >= 100 ? 0 : (absV >= 10 ? 1 : Self.fractionDigits(forDoseOf: absV))
        return formatted(.number.precision(.fractionLength(0 ... fraction)).grouping(.automatic).locale(AppLanguageRuntime.locale))
    }

    /// A dose's deviation as its readout, "± 1": it trails the amount it
    /// qualifies ("10 ± 1 mg").
    var deviationFormatted: String {
        "± \(doseFormatted)"
    }

    private func trimZeros(format: String) -> String {
        let s = String(format: format, self)
        guard s.contains(".") else { return s }
        // Manual trailing-zero (then trailing-dot) trim — avoids compiling an
        // NSRegularExpression on every call. doseFormatted is hit per chip label
        // and inside hot equality paths, so the regex showed up in profiles.
        var end = s.endIndex
        while end > s.startIndex, s[s.index(before: end)] == "0" {
            end = s.index(before: end)
        }
        if end > s.startIndex, s[s.index(before: end)] == "." {
            end = s.index(before: end)
        }
        return String(s[s.startIndex ..< end])
    }
}

/// How a logged amount reads when it is an estimate.
nonisolated enum DoseReadout {
    /// A deviation worth storing or printing: a positive, finite number.
    /// Anything else (zero, a negative, an unparsed field) means none was given.
    static func validDeviation(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// The amount as one line of text: "10 mg", "~10 mg" for an estimate,
    /// "10 ± 1 mg" for an estimate with its deviation.
    static func text(amount: Double, unit: String, isApproximate: Bool, deviation: Double?) -> String {
        if let deviation = validDeviation(deviation) {
            return "\(amount.doseFormatted) \(deviation.deviationFormatted) \(unit)"
        }
        return "\(isApproximate ? "~" : "")\(amount.doseFormatted) \(unit)"
    }
}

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

extension TimeInterval {
    /// Format a duration as "2h 8m" / "3h" / "45m". Shared by the session
    /// accessory and the entry-detail hero so the "in / left" status reads
    /// identically across the app. Negative intervals clamp to zero.
    var durationHM: String {
        let totalMinutes = max(0, Int(self / 60))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0, minutes > 0 {
            return String(localized: "\(hours)h \(minutes)m")
        } else if hours > 0 {
            return String(localized: "\(hours)h")
        } else {
            return String(localized: "\(minutes)m")
        }
    }
}
