import Foundation

extension UnitConcentrationMass {
    /// Grams per deciliter, numerically the percent BAC of the US, Korea, Australia and South Africa.
    static let gramsPerDeciliter = UnitConcentrationMass(symbol: "g/dL", converter: UnitConverterLinear(coefficient: 10))
    /// Milligrams per 100 mL, the form of the UK, Ireland, Canada and China.
    static let milligramsPerHundredMilliliters = UnitConcentrationMass(
        symbol: "mg/100 mL", converter: UnitConverterLinear(coefficient: 0.01),
    )
    /// Per mille, the form of Germany, Austria, the Nordics and Eastern Europe.
    /// Taken as 1 g/L, as Austrian and Dutch law write it. German law means
    /// grams per kilogram of blood, about 5% below the g/L figure; the higher
    /// reading stands, since the model's own error is larger.
    static let perMilleBloodAlcohol = UnitConcentrationMass(symbol: "‰", converter: UnitConverterLinear(coefficient: 1))

    /// The blood-alcohol unit of `region`'s drink-driving law. Foundation has no
    /// blood-alcohol usage (`.general` prints g/L everywhere), so the region picks.
    /// Anywhere not listed reads g/L, the form of France, Spain, Italy, Russia, Japan and Brazil.
    static func bloodAlcohol(in region: Locale.Region?) -> UnitConcentrationMass {
        guard let id = region?.identifier else { return .gramsPerLiter }
        if BloodAlcoholRegions.percent.contains(id) { return .gramsPerDeciliter }
        if BloodAlcoholRegions.milligrams.contains(id) { return .milligramsPerHundredMilliliters }
        if BloodAlcoholRegions.perMille.contains(id) { return .perMilleBloodAlcohol }
        return .gramsPerLiter
    }

    /// Digits that keep each unit at about the same resolution: 0.031 g/dL, 0.31 g/L, 31 mg/100 mL.
    static func bloodAlcoholFractionDigits(_ unit: UnitConcentrationMass) -> Int {
        switch unit {
        case .gramsPerDeciliter: 3
        case .milligramsPerHundredMilliliters: 0
        default: 2
        }
    }
}

private enum BloodAlcoholRegions {
    static let percent: Set<String> = ["US", "PR", "KR", "AU", "TW", "PH", "ZA"]
    static let milligrams: Set<String> = ["GB", "IE", "CA", "NZ", "CN", "HK", "SG", "MY", "IN", "TH"]
    static let perMille: Set<String> = [
        "DE", "AT", "CH", "LI", "NL", "PL", "CZ", "SK", "HU", "SI", "HR", "RS", "BA", "ME", "MK",
        "SE", "NO", "FI", "DK", "IS", "EE", "LV", "LT", "UA", "BY", "KZ", "BG", "TR",
    ]
}
