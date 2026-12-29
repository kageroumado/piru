import SwiftUI

/// Draws the graph's time axis: the phase bands behind a lone dose, the
/// gridlines and ticks, the clock times below and the hours since the first
/// dose above.
struct TimelineGraphAxisPainter {
    let plot: TimelineGraphPlot
    /// The whole canvas: the labels run past the plot column into its insets.
    let size: CGSize
    let earliestDose: Date
    let compact: Bool
    /// The bordered-chart host: square band corners, no top ticks.
    let chartFrame: Bool

    /// Shaded onset / come-up / peak / offset regions behind the curve, mirroring
    /// the curve tuner's legend so the phases are legible at a glance. Drawn only
    /// for a **single substance's single dose** (the "open a card for it" case) —
    /// multiple curves or a redose stack would overlap into mud, so they stay
    /// unbanded. Compact thumbnails skip it (too small for labels).
    func drawPhaseBands(in context: GraphicsContext, substances: [ActiveSubstanceState]) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphTop = plot.top
        let graphHeight = plot.height
        let graphInset = plot.inset
        guard !compact, substances.count == 1, let s = substances.first else { return }
        let graphWidth = size.width - graphInset * 2
        guard graphWidth > 0, visibleSpan > 0 else { return }
        let doseOffset = s.doseTimestamp.timeIntervalSince(earliestDose) / 60

        // The state's boundaries are the curve's anchors, so the come-up band
        // tracks the rendered rise even when the source data lists no come-up.
        // Bands are non-text marks, so they take the phase scale's `accent`
        // variant. These were inline hexes duplicated across three files; the
        // hues are unchanged, only lightness and chroma moved to clear the
        // contrast gates. See `design-system/color/`.
        let bands: [(start: Double, end: Double, color: Color)] = [
            (0, s.onsetEndMinutes, .Phase.Onset.accent),
            (s.onsetEndMinutes, s.comeupEndMinutes, .Phase.Comeup.accent),
            (s.comeupEndMinutes, s.peakEndMinutes, .Phase.Peak.accent),
            (s.peakEndMinutes, s.offsetEndMinutes, .Phase.Offset.accent),
        ]

        let leftBound = graphInset
        let rightBound = graphInset + graphWidth

        // Clip the whole band block to a rounded rect so its outer corners are
        // concentric with the hosting card instead of square against it. Scoped to
        // a layer so the rounding affects only the bands, not the curve/gridlines.
        // Internal phase boundaries stay crisp — only edges meeting a corner round.
        let plotRect = CGRect(x: graphInset, y: graphTop, width: graphWidth, height: graphHeight)
        // Square corners in the bordered-chart host (the drawn frame is square);
        // rounded to sit concentric with the card everywhere else.
        let bandCorner: CGFloat = chartFrame ? 0 : 10
        context.drawLayer { layer in
            layer.clip(to: Path(roundedRect: plotRect, cornerRadius: bandCorner, style: .continuous))
            for band in bands {
                guard band.end > band.start else { continue }
                let gStart = doseOffset + band.start
                let gEnd = doseOffset + band.end
                let rawX0 = graphInset + CGFloat((gStart - visibleStart) / visibleSpan) * graphWidth
                let rawX1 = graphInset + CGFloat((gEnd - visibleStart) / visibleSpan) * graphWidth
                let x0 = min(max(rawX0, leftBound), rightBound)
                let x1 = min(max(rawX1, leftBound), rightBound)
                guard x1 - x0 > 0.5 else { continue }

                // Background tint only — the curve's shape already names the phases,
                // and labels would collide with the line.
                layer.fill(
                    Path(CGRect(x: x0, y: graphTop, width: x1 - x0, height: graphHeight)),
                    with: .color(band.color.opacity(0.12)),
                )
            }
        }
    }

    /// A faint gridline at every tick of the axis's interval, with a short
    /// tick at the plot's bottom edge (and its top, outside the bordered
    /// chart).
    func drawTickMarks(in context: GraphicsContext) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphTop = plot.top
        let graphHeight = plot.height
        let graphInset = plot.inset
        let graphWidth = size.width - graphInset * 2
        let calendar = Calendar.current
        let interval = TimelineCurveModel.intervalForSpan(visibleSpan)

        let graphOrigin = earliestDose
        let windowStart = graphOrigin.addingTimeInterval(visibleStart * 60)
        let windowEnd = graphOrigin.addingTimeInterval((visibleStart + visibleSpan) * 60)

        let startHour = calendar.component(.hour, from: windowStart)
        let startMinute = calendar.component(.minute, from: windowStart)
        let totalStartMinutes = Double(startHour * 60 + startMinute)
        let firstTickMinutes = ceil(totalStartMinutes / interval) * interval
        let firstTickDate = calendar.startOfDay(for: windowStart)
            .addingTimeInterval(firstTickMinutes * 60)

        var tickDate = firstTickDate

        while tickDate <= windowEnd {
            let minuteOffset = tickDate.timeIntervalSince(graphOrigin) / 60
            let x = graphInset + CGFloat((minuteOffset - visibleStart) / visibleSpan) * graphWidth

            if x >= graphInset, x <= size.width - graphInset {
                // Subtle full-height gridline
                var gridLine = Path()
                gridLine.move(to: CGPoint(x: x, y: graphTop))
                gridLine.addLine(to: CGPoint(x: x, y: graphTop + graphHeight))
                context.stroke(gridLine, with: .color(.primary.opacity(0.08)), lineWidth: 0.5)

                // Small tick mark at bottom edge
                var bottomTick = Path()
                bottomTick.move(to: CGPoint(x: x, y: graphTop + graphHeight))
                bottomTick.addLine(to: CGPoint(x: x, y: graphTop + graphHeight + 4))
                context.stroke(bottomTick, with: .color(.primary.opacity(0.25)), lineWidth: 0.75)

                // Small tick mark at top edge — skipped in the bordered-chart host,
                // where the full-height gridline already marks the hour under each
                // duration label (the tick just doubles it).
                if !chartFrame {
                    var topTick = Path()
                    topTick.move(to: CGPoint(x: x, y: graphTop))
                    topTick.addLine(to: CGPoint(x: x, y: graphTop - 3))
                    context.stroke(topTick, with: .color(.primary.opacity(0.2)), lineWidth: 0.5)
                }
            }
            tickDate = tickDate.addingTimeInterval(interval * 60)
        }
    }

    /// The clock time under each whole hour, in a row `labelAreaHeight` tall
    /// below everything the plot stacks under its curves, `belowCurves` tall.
    func drawTimeLabels(in context: GraphicsContext, belowCurves: CGFloat, labelAreaHeight: CGFloat) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let inset = plot.inset
        let top = plot.top
        let graphHeight = plot.height + belowCurves
        let graphWidth = size.width - inset * 2
        let labelY = top + graphHeight + labelAreaHeight / 2 + 2
        let calendar = Calendar.current

        let interval = TimelineCurveModel.intervalForSpan(visibleSpan)

        // Graph origin is earliestDose shifted left by padding
        let graphOrigin = earliestDose
        let windowStart = graphOrigin.addingTimeInterval(visibleStart * 60)
        let windowEnd = graphOrigin.addingTimeInterval((visibleStart + visibleSpan) * 60)

        // First tick is at the graph origin (already clock-aligned)
        let startHour = calendar.component(.hour, from: windowStart)
        let startMinute = calendar.component(.minute, from: windowStart)
        let totalStartMinutes = Double(startHour * 60 + startMinute)
        let firstTickMinutes = ceil(totalStartMinutes / interval) * interval
        let firstTickDate = calendar.startOfDay(for: windowStart)
            .addingTimeInterval(firstTickMinutes * 60)

        var tickDate = firstTickDate
        let minLabelSpacing: CGFloat = 8
        var lastLabelRight: CGFloat = -.infinity

        // Deep zoom can frame a window that straddles no whole hour at all
        // (e.g. 12:05–12:50 at a 15-min tick stride) — labeling only whole
        // hours would leave the axis blank, so fall back to minute labels then.
        let nextWholeHour = calendar.dateInterval(of: .hour, for: windowStart)?.end ?? windowStart
        let windowHasWholeHour = nextWholeHour <= windowEnd

        while tickDate <= windowEnd {
            let minuteOffset = tickDate.timeIntervalSince(graphOrigin) / 60
            let x = inset + CGFloat((minuteOffset - visibleStart) / visibleSpan) * graphWidth

            // Only whole hours get a *label*; the sub-hour marks (`:15`/`:30`)
            // stay as bare ticks (drawn in `drawTickMarks`) so a zoomed-in axis
            // isn't crowded with "12:30 PM"-style labels.
            let minute = calendar.component(.minute, from: tickDate)
            if x >= 0, x <= size.width, minute == 0 || !windowHasWholeHour {
                let label = minute == 0
                    ? AppDateText.string(from: tickDate, template: "j")
                    : AppDateText.string(from: tickDate, template: "j:mm")

                let text = Text(label).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.primary.legibleOpacity(0.6))
                let resolved = context.resolve(text)
                let labelWidth = resolved.measure(in: size).width

                let labelLeft: CGFloat = if x < 20 {
                    x
                } else if x > size.width - 20 {
                    x - labelWidth
                } else {
                    x - labelWidth / 2
                }

                if labelLeft >= lastLabelRight + minLabelSpacing {
                    let anchor: UnitPoint = if x < 20 {
                        .leading
                    } else if x > size.width - 20 {
                        .trailing
                    } else {
                        .center
                    }
                    context.draw(resolved, at: CGPoint(x: x, y: labelY), anchor: anchor)
                    lastLabelRight = labelLeft + labelWidth
                }
            }
            tickDate = tickDate.addingTimeInterval(interval * 60)
        }
    }

    /// The hours since the first dose along the top row, over `dataSpan`
    /// minutes, clear of the dose markers at `markerXs` and of
    /// `milestoneFrames`.
    func drawRelativeTimeLabels(
        in context: GraphicsContext,
        dataSpan: Double,
        avoiding markerXs: [CGFloat] = [],
        milestoneFrames: [CGRect] = [],
    ) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let inset = plot.inset
        let graphWidth = size.width - inset * 2
        let labelY: CGFloat = 12
        // Determine hour step based on visible span
        let hourStep: Int
        let visibleHours = visibleSpan / 60
        if visibleHours <= 4 { hourStep = 1 } else if visibleHours <= 12 { hourStep = 2 } else if visibleHours <= 24 { hourStep = 4 } else { hourStep = 6 }

        // Always step in whole hours to avoid duplicates
        var hour = 0
        let maxHours = Int(ceil(dataSpan / 60))
        var lastLabelRight: CGFloat = -.infinity
        let minSpacing: CGFloat = 8
        // A milestone riding a curve near the top reaches up into this row
        // (`milestoneFrames`); the hour label yields to it, since the milestone
        // already names the time.

        while hour <= maxHours {
            let minutePos = Double(hour) * 60
            let x = inset + CGFloat((minutePos - visibleStart) / visibleSpan) * graphWidth

            // Skip labels that would run past the drawable width and get sliced
            // by the canvas clip (the trailing anchor only kicks in at width-15,
            // so a label landing between there and the edge still spills).
            if x >= 8, x <= size.width - 8, markerXs.allSatisfy({ abs($0 - x) > 16 }) {
                let label = String(localized: "\(hour)h")

                let text = Text(label)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.legibleOpacity(0.6))
                let resolved = context.resolve(text)
                let labelSize = resolved.measure(in: size)
                let labelWidth = labelSize.width

                let labelLeft: CGFloat = if x < 15 {
                    x
                } else if x > size.width - 15 {
                    x - labelWidth
                } else {
                    x - labelWidth / 2
                }
                let labelFrame = CGRect(
                    x: labelLeft, y: labelY - labelSize.height / 2,
                    width: labelWidth, height: labelSize.height,
                ).insetBy(dx: -2, dy: -1)

                if labelLeft >= lastLabelRight + minSpacing,
                   !milestoneFrames.contains(where: { $0.intersects(labelFrame) }) {
                    let anchor: UnitPoint = if x < 15 {
                        .leading
                    } else if x > size.width - 15 {
                        .trailing
                    } else {
                        .center
                    }
                    context.draw(resolved, at: CGPoint(x: x, y: labelY), anchor: anchor)
                    lastLabelRight = labelLeft + labelWidth
                }
            }
            hour += hourStep
        }
    }
}
