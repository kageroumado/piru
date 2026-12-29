import Foundation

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
