import SwiftUI

/// A timeline or one of the two session effect estimates.
nonisolated enum EffectLens: String, CaseIterable, Identifiable {
    /// Classic per-substance duration bells — the universal default, works for
    /// anything logged (rendered by the existing `TimelineGraphView`).
    case timeline
    /// Dopamine reward + serotonin warmth + opioid liking.
    case feeling
    /// Focused, activated energy (NE + cortical DA). Dips into sedation.
    case energy
    var id: String {
        rawValue
    }

    /// Negative area (a crash / comedown) reads red on every signed lens — a
    /// universal "cost" signal.
    static let crash = Color(hex: "ff453a")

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

    /// A fixed, **semi-absolute** axis anchor per lens (in raw engine-output
    /// units), so heights mean the same thing across sessions and lenses instead
    /// of every card rescaling to its own peak. Calibrated to the ``readout``
    /// word bands: the top-tier word ("Euphoric", "Wired", "Strong", "High")
    /// lands high on the axis but with headroom, so a genuinely mild session
    /// reads *visually* mild. A session that overshoots the anchor grows the axis
    /// (see ``MechanisticSessionModel``) — the scale is absolute until the data
    /// truly won't fit. `hi` is the neutral-to-strong ceiling; `lo` reserves
    /// comedown/sedation room below the baseline on signed lenses (and is always
    /// present, so the horizontal baseline reads as horizontal even when nothing
    /// dips below it).
    var referenceScale: (hi: Double, lo: Double) {
        switch self {
        case .timeline: (1, 0)
        case .feeling: (1.3, -0.35)
        case .energy: (2.6, -0.75)
        }
    }

    /// Qualitative label for a sampled v2 model value. Anchored so exact 0 reads "Baseline",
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
