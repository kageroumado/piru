import Foundation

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
