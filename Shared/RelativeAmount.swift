import Foundation

/// How much was taken, in the words of someone who did not measure it: a vape
/// over the day, a shared hookah. Five steps around the person's own usual.
///
/// Recorded beside ``DoseEntry/isUnknownDose``, so it is a note about the dose
/// and never a number: no engine reads it.
nonisolated enum RelativeAmount: Int, CaseIterable, Codable, Sendable, Identifiable {
    case little = 1
    case less
    case usual
    case more
    case lot

    var id: Int {
        rawValue
    }

    /// Center resting step on the five-step dial.
    static let defaultStep: RelativeAmount = .usual

    var isDefault: Bool {
        self == Self.defaultStep
    }

    /// Maps a continuous slider reading to the nearest step, clamped to
    /// `little...lot` and falling back to ``defaultStep`` for non-finite inputs.
    static func clamped(_ value: Double) -> RelativeAmount {
        guard value.isFinite else { return defaultStep }
        let rounded = Int(value.rounded())
        let clamped = min(max(rounded, little.rawValue), lot.rawValue)
        return RelativeAmount(rawValue: clamped) ?? defaultStep
    }

    var label: LocalizedStringResource {
        switch self {
        case .little: "A little"
        case .less: "A bit less"
        case .usual: "Usual"
        case .more: "A bit more"
        case .lot: "A lot"
        }
    }

    /// The level with the thing it was, as a journal row prints it: "Usual vape".
    func text(unit: String) -> String {
        let level = String(localized: label)
        return String(
            localized: "relativeAmount.form", defaultValue: "\(level) \(unit.unitDisplay(for: 1))",
            comment: "A dose nobody measured: its level, then what it was. Usual vape",
        )
    }
}
