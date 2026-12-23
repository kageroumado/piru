import SwiftUI

/// A timeline or one of the two session effect estimates.
nonisolated enum EffectLens: String, CaseIterable, Identifiable {
    /// Classic per-substance duration bells — the universal default, works for
    /// anything logged (rendered by the existing `TimelineGraphView`).
    case timeline
    /// Dopamine reward + serotonin warmth + opioid liking, minus opponent-process comedown.
    case feeling
    /// Focused, activated energy (NE + cortical DA). Dips into rebound fatigue or sedation.
    case energy
    var id: String {
        rawValue
    }

    /// Saturated comedown / heavy-sedation red reached progressively at deep negative values.
    static let crash = Color(hex: "ff453a")

    private static let crashRGB = (r: 1.0, g: 69.0 / 255.0, b: 58.0 / 255.0)

    private var baseRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .timeline: (142.0 / 255.0, 142.0 / 255.0, 147.0 / 255.0)
        case .feeling: (1.0, 159.0 / 255.0, 10.0 / 255.0)
        case .energy: (1.0, 107.0 / 255.0, 53.0 / 255.0)
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .timeline: "Timeline"
        case .feeling: "Feeling"
        case .energy: "Energy"
        }
    }

    var symbol: String {
        switch self {
        case .timeline: "chart.xyaxis.line"
        case .feeling: "face.smiling"
        case .energy: "bolt.fill"
        }
    }

    var color: Color {
        switch self {
        case .timeline: Color(hex: "8e8e93")
        case .feeling: Color(hex: "ff9f0a")
        case .energy: Color(hex: "ff6b35")
        }
    }

    /// The ``EffectTimeline`` channel this lens reads. `nil` for ``timeline``,
    /// which is drawn from the classic duration model instead.
    var channel: KeyPath<EffectTimeline, [Double]>? {
        switch self {
        case .timeline: nil
        case .feeling: \.eu
        case .energy: \.drive
        }
    }

    /// Whether the modeled value can fall below zero.
    var isSigned: Bool {
        switch self {
        case .feeling, .energy: true
        case .timeline: false
        }
    }

    /// Progressive reddening thresholds below zero (in raw engine units):
    /// - `grace`: mild dips in `[-grace, 0]` stay pure lens color so therapeutic tapers remain calm.
    /// - `mid`: moderate dips warm halfway (`55%`) toward coral-red.
    /// - `full`: deep comedowns or heavy sedation saturate to ``crash``.
    var negativeColorThresholds: (grace: Double, mid: Double, full: Double) {
        switch self {
        case .feeling: (0.04, 0.15, 0.32)
        case .energy: (0.10, 0.35, 0.65)
        case .timeline: (0, 0, 0)
        }
    }

    /// Depth below zero (positive magnitude) at which the curve reaches full ``crash`` red.
    var fullCrashDepth: Double {
        negativeColorThresholds.full
    }

    /// Smooth interpolation weight in `0...1` from base lens color (`0`) to ``crash`` (`1`).
    func crashFraction(for value: Double) -> Double {
        let th = negativeColorThresholds
        guard isSigned, th.full > 0, value < -th.grace else { return 0 }
        let depth = -value
        if depth <= th.mid {
            return 0.55 * (depth - th.grace) / max(th.mid - th.grace, 1e-6)
        }
        if depth < th.full {
            return 0.55 + 0.45 * (depth - th.mid) / max(th.full - th.mid, 1e-6)
        }
        return 1.0
    }

    /// Lens color progressively warmed toward ``crash`` as `value` deepens below baseline.
    func color(for value: Double) -> Color {
        let k = crashFraction(for: value)
        guard k > 0 else { return color }
        let b = baseRGB
        let c = Self.crashRGB
        return Color(
            red: b.r + (c.r - b.r) * k,
            green: b.g + (c.g - b.g) * k,
            blue: b.b + (c.b - b.b) * k,
        )
    }

    /// Vertical gradient stops spanning `y(0)` (`location = 0`) to `y(-fullCrashDepth)` (`location = 1`)
    /// for stroking a continuous curve without hard color snaps at baseline.
    func negativeStrokeStops() -> [Gradient.Stop] {
        let th = negativeColorThresholds
        guard isSigned, th.full > 0 else { return [.init(color: color, location: 0)] }
        return [
            .init(color: color, location: 0),
            .init(color: color, location: th.grace / th.full),
            .init(color: color(for: -th.mid), location: th.mid / th.full),
            .init(color: Self.crash, location: 1),
        ]
    }

    /// Matching vertical area-fill stops from `y(0)` (`location = 0`) to `y(-fullCrashDepth)` (`location = 1`),
    /// scaling both hue and opacity with dip depth.
    func negativeFillStops() -> [Gradient.Stop] {
        let th = negativeColorThresholds
        guard isSigned, th.full > 0 else { return [.init(color: color.opacity(0.05), location: 0)] }
        return [
            .init(color: color.opacity(0.05), location: 0),
            .init(color: color.opacity(0.10), location: th.grace / th.full),
            .init(color: color(for: -th.mid).opacity(0.18), location: th.mid / th.full),
            .init(color: Self.crash.opacity(0.28), location: 1),
        ]
    }

    /// A fixed, **semi-absolute** axis anchor per lens (in raw engine-output
    /// units), so heights mean the same thing across sessions and lenses instead
    /// of every card rescaling to its own peak.
    var referenceScale: (hi: Double, lo: Double) {
        switch self {
        case .timeline: (1, 0)
        case .feeling: (1.3, -0.35)
        case .energy: (2.6, -0.75)
        }
    }

    /// Qualitative label for a sampled v3 model value. Anchored so exact 0 reads "Baseline",
    /// therapeutic oral MPH reads Baseline/Mild Feeling and Driven Energy, 40 mg d-amphetamine
    /// reads Good Feeling and Driven Energy, and high-dose cathinones or MDMA reach Euphoric.
    func readout(_ value: Double) -> LocalizedStringKey {
        switch self {
        case .timeline:
            ""
        case .feeling:
            switch value {
            case ...(-0.15): "Comedown"
            case ..<0.06: "Baseline"
            case ..<0.35: "Mild"
            case ..<0.85: "Good"
            default: "Euphoric"
            }
        case .energy:
            switch value {
            case ...(-0.35): "Sedated"
            case ..<0.15: "Baseline"
            case ..<0.65: "Light"
            case ..<2.4: "Driven"
            default: "Wired"
            }
        }
    }

    static let mechanisticBase: [EffectLens] = [.feeling, .energy]
}
