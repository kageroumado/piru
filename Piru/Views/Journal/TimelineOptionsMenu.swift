import SwiftUI

/// The vertical timeline's zoom scale: its named steps, the pinch bounds, and
/// the step a factor reads as in Settings ▸ Timeline.
nonisolated enum TimelineZoom {
    /// The steps Settings offers, ~×1.6 apart up to the pinch ceiling.
    static let presets: [Double] = [0.6, 1.0, 1.6, 2.5, 5.0]

    /// Pinch-to-zoom bounds; the top preset sits at the ceiling.
    static let range: ClosedRange<Double> = 0.5 ... 5.0

    /// `factor` held to ``range``, for a pinch and for laying the strip out.
    /// The stored factor is a default a restored backup can set to anything,
    /// and the strip's height and its tile count grow with it.
    static func clamped(_ factor: Double) -> Double {
        factor.isFinite ? min(max(factor, range.lowerBound), range.upperBound) : 1
    }

    /// The next preset above or below `factor`, or the end of the ladder.
    /// A pinch leaves the factor between presets, so a step lands on the next
    /// one past it.
    static func step(from factor: Double, up: Bool) -> Double {
        let current = clamped(factor)
        if up {
            return presets.first { $0 > current * 1.01 } ?? presets[presets.count - 1]
        }
        return presets.last { $0 < current / 1.01 } ?? presets[0]
    }

    /// The name of the preset nearest `factor`, measured as a ratio.
    static func levelName(_ factor: Double) -> LocalizedStringResource {
        let current = clamped(factor)
        let nearest = presets.indices.min { abs(log(presets[$0] / current)) < abs(log(presets[$1] / current)) } ?? 1
        return switch nearest {
        case 0: "Small"
        case 1: "Standard"
        case 2: "Large"
        case 3: "Larger"
        default: "Largest"
        }
    }
}

/// How much of a dose the timeline's bubbles spell out. Persisted as
/// `timelineBubbleStyle` in the app-group defaults.
nonisolated enum TimelineBubbleStyle: String, Codable, Sendable {
    /// Name over dose + route chip; the trailing readout beside them.
    case full
    /// Name and dose on one line, no route chip — the bubble demoted to a
    /// label so the curve lane keeps more of the width.
    case compact
}

/// What an effect curve's width is measured against. Persisted as
/// `timelineCurveScale` in the app-group defaults.
nonisolated enum TimelineCurveScale: String, Codable, CaseIterable, Sendable {
    /// The dose's strength on its substance's own ladder (`amount / heavy`),
    /// so widths compare across substances.
    case doseStrength
    /// Relative to the largest dose of the same substance in the week, month
    /// or quarter up to and including this one, so a substance's usual dose
    /// fills the lane and a lighter one reads as lighter.
    case week
    case month
    case quarter
    /// Relative to the largest dose of the substance in the whole log.
    case allTime

    /// How far back a dose looks for the largest dose to measure against;
    /// `nil` for the ladder, `.infinity` for the whole log.
    var lookback: TimeInterval? {
        switch self {
        case .doseStrength: nil
        case .week: 7 * 86400
        case .month: 30 * 86400
        case .quarter: 90 * 86400
        case .allTime: .infinity
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .doseStrength: "Heavy Dose"
        case .week: "Largest Dose, 7 Days"
        case .month: "Largest Dose, 30 Days"
        case .quarter: "Largest Dose, 90 Days"
        case .allTime: "Largest Dose Ever"
        }
    }
}

/// The timeline's quick display toggles and the way to the rest of its
/// options, as the first section of ``JournalFilterMenu``. Both surfaces that
/// draw the strip (the pushed Timeline screen and the Journal's Timeline view)
/// present these rows over the same app-group defaults, so a change made on
/// either shows on the other. Zoom, the curves and the hour axis live in
/// Settings ▸ Timeline (``TimelineSettingsView``), each with a line saying
/// what it changes.
///
/// Every row carries a symbol, like the filter rows beneath, so the menu's
/// titles line up.
struct TimelineOptionsMenuContent: View {
    @Environment(\.appNavigator) private var navigator
    @Binding var compressGaps: Bool
    let showsAxis: Bool
    @Binding var bubbleStyle: TimelineBubbleStyle

    private var compactEntries: Binding<Bool> {
        Binding(
            get: { bubbleStyle == .compact },
            set: { bubbleStyle = $0 ? .compact : .full },
        )
    }

    var body: some View {
        Toggle(isOn: compactEntries) {
            Label("Compact Entries", systemImage: "list.bullet")
        }
        // Gap compression shapes the strip along its hours; a list without the
        // axis has none to compress.
        if showsAxis {
            Toggle(isOn: $compressGaps) {
                Label("Compress Empty Time", systemImage: "arrow.down.right.and.arrow.up.left")
            }
        }
        Button {
            navigator.present(.timelineSettings)
        } label: {
            Label("Timeline Settings\u{2026}", systemImage: "gearshape")
        }
    }
}
