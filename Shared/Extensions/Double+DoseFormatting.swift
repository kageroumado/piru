import Foundation

nonisolated extension Double {
    /// Rounded to an `Int`, for printing a figure that was computed or stored
    /// and may be past `Int`'s range or no number at all.
    var roundedForDisplay: Int {
        Int(saturating: rounded())
    }

    /// Format a dose value with sensible rounding — no false precision — in the
    /// device's decimal separator and never grouped ("44.7", "44,7" in French).
    var doseFormatted: String {
        doseFormatted(locale: .current)
    }

    /// ``doseFormatted`` with `locale`'s decimal separator. The English exports
    /// pass `en_US_POSIX`, so a dose reads "1.5" in them on every device.
    func doseFormatted(locale: Locale) -> String {
        let abs = Swift.abs(self)
        if abs == 0 { return "0" }
        // 100+ → "250", 10–99 → "44.7", below 10 → "3.34", "0.68", "0.005"
        let fraction = abs >= 100 ? 0 : (abs >= 10 ? 1 : Self.fractionDigits(forDoseOf: abs))
        let text = formatted(.number.precision(.fractionLength(0 ... fraction)).grouping(.never).locale(locale))
        // A negative dose that rounds away reads "0", never "-0".
        if abs < 1, !text.contains(where: { $0.isNumber && $0 != "0" }) { return "0" }
        return text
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
}
