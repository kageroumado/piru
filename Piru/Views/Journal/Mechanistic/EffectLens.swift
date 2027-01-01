import SwiftUI

/// A timeline or one of the three v3.2 mechanistic effect axes: **Mood**, **Focus**, and **Body**.
nonisolated enum EffectLens: String, CaseIterable, Identifiable {
    /// Classic per-substance duration bells — the universal default, works for
    /// anything logged (rendered by the existing `TimelineGraphView`).
    case timeline
    /// Axis 1 — Dopamine reward + serotonin warmth + opioid liking + 5-HT2A/NMDA mood,
    /// minus opponent-process comedown.
    case mood
    /// Axis 2 — Cortical executive focus (Arnsten inverted-U window). Dips into scatter,
    /// cognitive wear, fatigue, or sedation.
    case focus
    /// Axis 3 — Physical / sympathetic stimulation (unsigned 0–100%: Calm / Active / Elevated / Strained).
    case body

    var id: String {
        rawValue
    }

    /// Saturated comedown / heavy-sedation red reached progressively at deep negative values.
    static let crash = Oklch(l: 0.6633, c: 0.2236, h: 28.29).displayP3.color

    private static let crashRGB = (r: 1.0, g: 69.0 / 255.0, b: 58.0 / 255.0)

    private var baseRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .timeline: (142.0 / 255.0, 142.0 / 255.0, 147.0 / 255.0)
        case .mood: (1.0, 159.0 / 255.0, 10.0 / 255.0)
        case .focus: (0.24, 0.52, 0.96)
        case .body: (1.0, 107.0 / 255.0, 53.0 / 255.0)
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .timeline: "Timeline"
        case .mood: "Mood"
        case .focus: "Focus"
        case .body: "Body"
        }
    }

    var symbol: String {
        switch self {
        case .timeline: "chart.xyaxis.line"
        case .mood: "face.smiling"
        case .focus: "bolt.fill"
        case .body: "waveform.path.ecg"
        }
    }

    var color: Color {
        switch self {
        case .timeline: Oklch(l: 0.6483, c: 0.0073, h: 286.19).displayP3.color
        case .mood: Oklch(l: 0.76, c: 0.16, h: 72).displayP3.color
        case .focus: Oklch(l: 0.62, c: 0.16, h: 252).displayP3.color
        case .body: Oklch(l: 0.68, c: 0.17, h: 36).displayP3.color
        }
    }

    /// The ``EffectTimeline`` channel this lens reads. `nil` for ``timeline``,
    /// which is drawn from the classic duration model instead.
    var channel: KeyPath<EffectTimeline, [Double]>? {
        switch self {
        case .timeline: nil
        case .mood: \.eu
        case .focus: \.drive
        case .body: \.body
        }
    }

    /// Whether the modeled value can fall below zero.
    var isSigned: Bool {
        switch self {
        case .mood, .focus: true
        case .timeline, .body: false
        }
    }

    /// Progressive reddening thresholds below zero (in raw engine units):
    /// - `grace`: mild dips in `[-grace, 0]` stay pure lens color so therapeutic tapers remain calm.
    /// - `mid`: moderate dips warm halfway (`55%`) toward coral-red.
    /// - `full`: deep comedowns or heavy exhaustion/sedation saturate to ``crash``.
    var negativeColorThresholds: (grace: Double, mid: Double, full: Double) {
        switch self {
        case .mood: (0.04, 0.15, 0.32)
        case .focus: (0.10, 0.35, 0.65)
        case .timeline, .body: (0, 0, 0)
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

    /// Fixed semi-absolute axis anchor per lens (in raw engine-output units), so heights mean
    /// the same thing across sessions instead of rescaling to each session's own peak.
    var referenceScale: (hi: Double, lo: Double) {
        switch self {
        case .timeline: (1, 0)
        case .mood: (1.3, -0.35)
        case .focus: (2.6, -0.75)
        case .body: (100, 0)
        }
    }

    /// Qualitative label for a sampled v3.2 model value, matching `v3/engine.js` word bands 1:1.
    func readout(_ value: Double) -> LocalizedStringKey {
        switch self {
        case .timeline:
            ""
        case .mood:
            switch value {
            case ...(-0.15): "Comedown"
            case ..<0.06: "Baseline"
            case ..<0.35: "Mild"
            case ..<0.85: "Good"
            default: "Euphoric"
            }
        case .focus:
            switch value {
            case ...(-0.45): "Exhausted"
            case ...(-0.15): "Foggy"
            case ..<0.15: "Baseline"
            case ..<0.65: "Light"
            case ..<1.80: "Sharp"
            default: "Driven"
            }
        case .body:
            switch value {
            case ..<15: "Calm"
            case ..<35: "Active"
            case ..<65: "Elevated"
            default: "Strained"
            }
        }
    }

    static let mechanisticBase: [EffectLens] = [.mood, .focus, .body]
}
