import SwiftUI

/// Where the marks over the curves sit in one window of the graph: the note
/// glyphs in the band above the plot, and each dose's phase milestones, a
/// glyph over its clock time lifted above its own curve. The view draws both;
/// the canvas breaks its Now rule and steps its relative-hour row around them.
struct TimelineGraphAnnotations {
    private typealias Metrics = TimelineGraphRenderer.MilestoneMetrics

    let curves: TimelineGraphCurves
    let noteMarkers: [NoteMarker]
    let geom: TimelineGraphRenderer.GraphGeometry
    let visibleStart: Double
    let visibleSpan: Double

    /// One phase-boundary mark: the phase glyph stacked over its clock time,
    /// the stack centered at (`x`, `y`) in canvas points.
    struct Placement: Identifiable {
        let id: String
        let x: CGFloat
        let y: CGFloat
        let symbol: String
        let color: Color
        /// The clock time under the glyph, with its `~` prefix.
        let label: String
        /// `false` where a note glyph or another milestone holds the time's
        /// place: the phase glyph alone marks the moment there.
        var showsLabel: Bool
    }

    // MARK: Notes

    /// The frame of each visible note glyph, in canvas points.
    func noteGlyphFrames() -> [CGRect] {
        guard !noteMarkers.isEmpty, geom.width > 0, visibleSpan > 0 else { return [] }
        let size = TimelineGraphRenderer.NoteGlyphMetrics.size
        let y = TimelineGraphRenderer.NoteGlyphMetrics.centerY(geom: geom)
        return noteMarkers.compactMap { marker in
            let minute = marker.timestamp.timeIntervalSince(curves.earliestDose) / 60
            let x = geom.inset + CGFloat((minute - visibleStart) / visibleSpan) * geom.width
            guard x >= geom.inset - size / 2, x <= geom.inset + geom.width + size / 2 else { return nil }
            return CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
        }
    }

    /// A dashed hairline from each note glyph down to the baseline, behind the
    /// curves, so a note can be read against the moment on every curve.
    func drawNoteRules(in context: GraphicsContext) {
        for frame in noteGlyphFrames()
            where frame.midX >= geom.inset && frame.midX <= geom.inset + geom.width {
            var rule = Path()
            rule.move(to: CGPoint(x: frame.midX, y: frame.maxY))
            rule.addLine(to: CGPoint(x: frame.midX, y: geom.top + geom.height))
            context.stroke(rule, with: .color(.accentColor.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    // MARK: Milestones

    /// Every visible milestone, placed: the glyph at the height its own curve
    /// has there, the clock time under it.
    func milestonePlacements() -> [Placement] {
        guard geom.width > 0, visibleSpan > 0 else { return [] }
        let notes = noteGlyphFrames()
        var placements: [Placement] = []
        for (doseIndex, dose) in curves.substances.enumerated() {
            let offset = dose.doseTimestamp.timeIntervalSince(curves.earliestDose) / 60
            for milestone in Self.milestones(of: dose) {
                let global = offset + milestone.minutes
                let x = geom.inset + CGFloat((global - visibleStart) / visibleSpan) * geom.width
                guard x >= geom.inset, x <= geom.inset + geom.width else { continue }
                // The sample for *this* curve, not the tallest one there: with
                // two doses drawn, `scrubSamples` is sorted strongest-first and
                // its head can easily belong to the other one.
                let label = "~\(curves.clockTime(atMinute: global))"
                let labelWidth = Metrics.labelWidth(label)
                let curveValue: (CGFloat) -> Double? = { px in
                    let minute = visibleStart + Double((px - geom.inset) / geom.width) * visibleSpan
                    return curves.scrubSamples(atMinute: minute).first(where: { $0.name == dose.substanceName })?.value
                }
                guard let y = Self.centerY(
                    x: x,
                    labelCenterX: TimelineGraphRenderer.milestoneLabelCenterX(x, labelWidth: labelWidth, geom: geom),
                    labelWidth: labelWidth,
                    geom: geom,
                    curveValue: curveValue,
                ) else { continue }
                let yield = Self.yield(x: x, y: y, label: label, geom: geom, notes: notes)
                guard yield != .hidden else { continue }
                placements.append(Placement(
                    id: "\(doseIndex)|\(milestone.minutes)",
                    x: x,
                    y: y,
                    symbol: milestone.symbol,
                    color: dose.tint.color,
                    label: label,
                    showsLabel: yield == .whole,
                ))
            }
        }
        Self.resolveTimeCollisions(&placements, geom: geom)
        return placements
    }

    /// Each milestone's glyph-and-time stack as the view draws it, in canvas
    /// points: what the Now rule breaks around and the relative-hour row
    /// yields to.
    func frames(of milestones: [Placement], context: GraphicsContext, size: CGSize) -> [CGRect] {
        milestones.map { milestone in
            let labelWidth = context.resolve(Text(verbatim: milestone.label).font(Metrics.labelFont()))
                .measure(in: size).width
            let top = milestone.y - Metrics.stackHeight / 2
            let labelCenter = TimelineGraphRenderer.milestoneLabelCenterX(milestone.x, labelWidth: labelWidth, geom: geom)
            let label = milestone.showsLabel
                ? CGRect(
                    x: labelCenter - labelWidth / 2, y: top,
                    width: labelWidth, height: Metrics.stackHeight,
                )
                : CGRect.null
            let glyph = CGRect(
                x: milestone.x - Metrics.glyphSize, y: top,
                width: Metrics.glyphSize * 2, height: Metrics.stackHeight,
            )
            return label.union(glyph)
        }
    }

    /// What a milestone at (`x`, `y`) keeps beside the note glyphs. A note is
    /// the person's own record and a button, so the modeled mark gives way: it
    /// loses its time where the time would print over a note, and is left out
    /// where its glyph would.
    nonisolated enum Yield: Equatable {
        case whole
        case glyphOnly
        case hidden
    }

    nonisolated static func yield(
        x: CGFloat, y: CGFloat, label: String, geom: TimelineGraphRenderer.GraphGeometry, notes: [CGRect],
    ) -> Yield {
        guard !notes.isEmpty else { return .whole }
        let clearance = Metrics.noteClearance
        let taken = notes.map { $0.insetBy(dx: -clearance, dy: -clearance) }
        let top = y - Metrics.stackHeight / 2
        let half = Metrics.stackHeight / 2
        let glyph = CGRect(x: x - Metrics.glyphSize, y: top, width: Metrics.glyphSize * 2, height: half)
        if taken.contains(where: { $0.intersects(glyph) }) { return .hidden }
        let time = timeFrame(x: x, y: y, label: label, geom: geom)
        return taken.contains(where: { $0.intersects(time) }) ? .glyphOnly : .whole
    }

    /// Where a milestone's clock time prints, at its estimated width: the lower
    /// half of the stack centered at `y`.
    nonisolated static func timeFrame(x: CGFloat, y: CGFloat, label: String, geom: TimelineGraphRenderer.GraphGeometry) -> CGRect {
        let width = Metrics.labelWidth(label)
        let center = TimelineGraphRenderer.milestoneLabelCenterX(x, labelWidth: width, geom: geom)
        return CGRect(x: center - width / 2, y: y, width: width, height: Metrics.stackHeight / 2)
    }

    /// Which moments keep their clock time when two would print over each
    /// other: the peak and the end answer the most, and the offset follows from
    /// them.
    private nonisolated static let timePriority = [
        DosePhaseGlyph.peak, DosePhaseGlyph.ended, DosePhaseGlyph.comeup, DosePhaseGlyph.offset,
    ]

    /// Takes the time off every milestone whose time would print over that of a
    /// more important one, or over another's glyph. Every glyph stays, and
    /// zooming in brings the time back once there is room for it.
    static func resolveTimeCollisions(_ placements: inout [Placement], geom: TimelineGraphRenderer.GraphGeometry) {
        let glyphSize = Metrics.glyphSize
        let glyphs = placements.map { placement in
            CGRect(
                x: placement.x - glyphSize / 2,
                y: placement.y - (Metrics.stackHeight / 2 + glyphSize) / 2,
                width: glyphSize, height: glyphSize,
            )
        }
        let byImportance = placements.indices.sorted { lhs, rhs in
            let ranks = [lhs, rhs].map { timePriority.firstIndex(of: placements[$0].symbol) ?? timePriority.count }
            return ranks[0] == ranks[1] ? lhs < rhs : ranks[0] < ranks[1]
        }
        var times: [CGRect] = []
        for index in byImportance where placements[index].showsLabel {
            let placement = placements[index]
            let time = timeFrame(x: placement.x, y: placement.y, label: placement.label, geom: geom)
            let spaced = time.insetBy(dx: -Metrics.timeGap, dy: 0)
            let isBlocked = times.contains { $0.intersects(spaced) }
                || glyphs.indices.contains { $0 != index && glyphs[$0].intersects(time) }
            if isBlocked {
                placements[index].showsLabel = false
            } else {
                times.append(time)
            }
        }
    }

    /// The center y of a milestone's glyph-and-time stack: lifted above its own
    /// curve at `x`, and higher still where the curve climbs under the time's
    /// width, so the stroke never runs through the time. `curveValue` is the
    /// curve's normalized height at a canvas x, nil where it is not drawn. Nil
    /// when the curve is not drawn at `x`.
    nonisolated static func centerY(
        x: CGFloat,
        labelCenterX: CGFloat,
        labelWidth: CGFloat,
        geom: TimelineGraphRenderer.GraphGeometry,
        curveValue: (CGFloat) -> Double?,
    ) -> CGFloat? {
        guard let here = curveValue(x) else { return nil }
        let half = Metrics.stackHeight / 2
        let left = min(labelCenterX - labelWidth / 2, x - Metrics.glyphSize)
        let right = max(labelCenterX + labelWidth / 2, x + Metrics.glyphSize)
        let samples = 8
        var peak = here
        for step in 0 ... samples {
            let px = left + (right - left) * CGFloat(step) / CGFloat(samples)
            if let value = curveValue(px) { peak = max(peak, value) }
        }
        let lifted = geom.top + geom.height * CGFloat(1 - here) - Metrics.liftAboveCurve
        let clearOfSpan = geom.top + geom.height * CGFloat(1 - peak) - Metrics.labelClearance - half
        return max(Metrics.minimumCenterY, min(lifted, clearOfSpan))
    }

    /// A dose's four modeled moments, in minutes from the dose.
    ///
    /// Boundaries at or past the curve's end contribute nothing, and two that
    /// land within a few minutes of each other are the same pixel — the later
    /// one is dropped rather than drawn on top of the earlier.
    private static func milestones(of dose: ActiveSubstanceState) -> [(minutes: Double, symbol: String)] {
        let candidates: [(Double, String)] = [
            (dose.onsetEndMinutes, DosePhaseGlyph.comeup),
            (dose.comeupEndMinutes, DosePhaseGlyph.peak),
            (dose.peakEndMinutes, DosePhaseGlyph.offset),
            (dose.totalMinutes, DosePhaseGlyph.ended),
        ]
        var kept: [(minutes: Double, symbol: String)] = []
        for (minutes, symbol) in candidates where minutes > 0 {
            if let last = kept.last, minutes - last.minutes < dose.totalMinutes * 0.06 { continue }
            kept.append((minutes, symbol))
        }
        return kept
    }
}
