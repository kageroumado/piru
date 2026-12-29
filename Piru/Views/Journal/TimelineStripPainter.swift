import SwiftUI

/// Paints one tile of a day slice's strip: hour gridlines, the axis, intake
/// spans, the heart-rate trace, the curves, milestone rungs, connectors, the
/// Now line, the live edge's fade and the hour pills, back to front.
struct TimelineStripPainter {
    let day: TimelineDayLayout
    /// The whole slice: the tile translates its context so slice coordinates
    /// draw in place.
    let size: CGSize
    /// The tile's span (plus overdraw) in slice coordinates: the repeated
    /// marks are drawn only there, so a tall slice costs each tile its own
    /// marks, never the whole slice's.
    let visibleY: ClosedRange<CGFloat>
    let bubbleLeft: CGFloat
    let columnX: CGFloat
    /// The color of the slice's milestones (``TimelineStripDayContent``).
    let milestoneColor: Color
    let differentiateWithoutColor: Bool
    /// The hour pills' text size, which the canvas cannot scale itself.
    let hourMarkFontSize: CGFloat

    /// A curve's full amplitude, as a fraction of the width available beyond
    /// the axis — wider would add precision the model doesn't have.
    private static let maxAmplitudeFraction: CGFloat = 0.38

    /// The width a curve at full amplitude reaches past the axis, in a strip
    /// `stripWidth` wide. The note and milestone lanes sit against it.
    static func curveWidth(stripWidth: CGFloat) -> CGFloat {
        max(0, maxAmplitudeFraction * (stripWidth - TimelineGutter.axisX))
    }

    /// Gridlines end this far before the bubbles' left edge.
    private static let gridlineInset: CGFloat = 12
    /// A curve's fill fades to nothing this far right of its peak.
    private static let fillFadeOverrun: CGFloat = 40
    /// Stroke width of a solid curve.
    private static let curveLineWidth: CGFloat = 1.5
    /// A dotted curve (a substance with no dose ladder): round dots this
    /// wide, centers this far apart along the line.
    private static let dottedCurveDotSize: CGFloat = 2.2
    private static let dottedCurveSpacing: CGFloat = 5

    /// Draws the slice into one tile.
    func draw(in context: inout GraphicsContext) {
        let mapHeight = day.mapHeight
        guard mapHeight > 0 else { return }

        let axisX = TimelineGutter.axisX
        let curveWidth = Self.curveWidth(stripWidth: size.width)

        // Nothing draws in the break: the skipped days are an empty run.
        if day.breakAbove > 0 {
            context.clip(to: Path(CGRect(x: 0, y: day.breakAbove, width: size.width, height: size.height - day.breakAbove)))
        }

        // Hour gridlines across the strip, stopping short of the bubbles where
        // a card stands at that hour and running to the trailing edge where
        // none does; in a compressed gap they bunch together beside the axis
        // break.
        let cardGridlineEnd = max(axisX, bubbleLeft - Self.gridlineInset)
        let openGridlineEnd = max(axisX, size.width - TimelineGutter.edgeInset)
        for tick in day.hourTicks where visibleY.contains(tick.y) {
            let inset = Self.gridlineInset
            let besideCard = day.cardGroups.contains { $0.topY - inset < tick.y && $0.bottomY + inset > tick.y }
                || day.envelopes.contains { $0.yStart - inset < tick.y && $0.yEnd + inset > tick.y }
            var line = Path()
            line.move(to: CGPoint(x: axisX, y: tick.y))
            line.addLine(to: CGPoint(x: besideCard ? cardGridlineEnd : openGridlineEnd, y: tick.y))
            context.stroke(line, with: .color(Color.primary.opacity(0.06)), lineWidth: 0.5)
        }

        drawAxis(in: &context, axisX: axisX)
        drawConsumptionSpans(in: &context, axisX: axisX)
        drawHeartRate(in: &context, axisX: axisX, laneWidth: curveWidth)

        // Per-substance curves, as wide as the dose is strong (see
        // `StripEffectCurves.series(from:to:grid:)`). The fill fades from the axis
        // toward the peak so the lane stays airy under the bubbles.
        for series in day.series {
            guard series.points.count > 1 else { continue }
            let peakX = axisX + curveWidth * CGFloat(series.points.map(\.v).max() ?? 0)

            var fill = Path()
            fill.move(to: CGPoint(x: axisX, y: series.points[0].y))
            for p in series.points {
                fill.addLine(to: CGPoint(x: axisX + curveWidth * CGFloat(p.v), y: p.y))
            }
            fill.addLine(to: CGPoint(x: axisX, y: series.points[series.points.count - 1].y))
            fill.closeSubpath()
            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [series.color.opacity(Theme.Opacity.tintActive), series.color.opacity(0)]),
                    startPoint: CGPoint(x: axisX, y: 0),
                    endPoint: CGPoint(x: peakX + Self.fillFadeOverrun, y: 0),
                ),
            )

            strokeCurve(
                in: &context,
                series: series,
                palette: TimelineCurvePalette(base: series.color, environment: context.environment),
                axisX: axisX,
                curveWidth: curveWidth,
            )
        }

        drawMilestones(
            in: &context, axisX: axisX, curveWidth: curveWidth,
            bubbleLeft: bubbleLeft, trailingEdge: size.width - TimelineGutter.edgeInset,
        )
        drawConnectors(in: &context, axisX: axisX, bubbleLeft: bubbleLeft)
        if differentiateWithoutColor {
            drawCurveLabels(
                in: &context, axisX: axisX, curveWidth: curveWidth,
                bubbleLeft: bubbleLeft, trailingEdge: size.width - TimelineGutter.edgeInset,
            )
        }

        if let y = day.nowY {
            var nowLine = Path()
            nowLine.move(to: CGPoint(x: axisX, y: y))
            nowLine.addLine(to: CGPoint(x: max(axisX, columnX), y: y))
            context.stroke(nowLine, with: .color(Theme.accent.opacity(0.65)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }

        // Only the strip's very top edge cuts curves mid-flight — fade
        // them into the background there. Day boundaries fade nothing;
        // the strip continues.
        // Erased (destination-out), never painted: a skin's backdrop behind
        // the strip is a gradient, so a band of the flat background color
        // would read as a darker stripe across the top.
        if day.showsLiveEdge {
            let fadeHeight: CGFloat = 28
            context.blendMode = .destinationOut
            context.fill(
                Path(CGRect(x: 0, y: 0, width: size.width, height: fadeHeight)),
                with: .linearGradient(
                    Gradient(colors: [.black, .black.opacity(0)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: fadeHeight),
                ),
            )
            context.blendMode = .normal
        }

        drawHourMarks(in: &context)
    }

    /// The hour pills, last: opaque, each covers the axis, the gridline and
    /// the curves it hangs across, and the live edge's fade leaves it whole.
    private func drawHourMarks(in context: inout GraphicsContext) {
        let fontSize = min(hourMarkFontSize, TimelineGutterFont.primary.maximumSize)
        for tick in day.hourTicks where visibleY.contains(tick.y) {
            guard let label = tick.label else { continue }
            TimelineHourMark.draw(label, atY: tick.y, fontSize: fontSize, in: &context)
        }
    }

    /// A milestone's dot on the curve, and the hairline rung out to its mark
    /// in the lane. The rung fades toward the mark so the dot — the moment
    /// itself — stays the darker end.
    private func drawMilestones(
        in context: inout GraphicsContext,
        axisX: CGFloat,
        curveWidth: CGFloat,
        bubbleLeft: CGFloat,
        trailingEdge: CGFloat,
    ) {
        let markX = TimelineMilestoneLane.markX(axisX: axisX, curveWidth: curveWidth)
        let color = milestoneColor
        for milestone in day.milestones where TimelineMilestoneLane.fits(
            markX: markX, bubbleLeft: bubbleLeft,
            trailingEdge: trailingEdge, clearOfCards: milestone.clearOfCards,
        ) {
            let dotX = axisX + curveWidth * CGFloat(milestone.curveFraction)
            var rung = Path()
            rung.move(to: CGPoint(x: dotX, y: milestone.y))
            rung.addLine(to: CGPoint(x: markX, y: milestone.y))
            context.stroke(
                rung,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.45), color.opacity(0.12)]),
                    startPoint: CGPoint(x: dotX, y: 0),
                    endPoint: CGPoint(x: markX, y: 0),
                ),
                lineWidth: 1,
            )
            let r = TimelineMilestoneLane.dotRadius
            context.fill(
                Path(ellipseIn: CGRect(x: dotX - r, y: milestone.y - r, width: r * 2, height: r * 2)),
                with: .color(color),
            )
        }
    }

    /// Gap between a curve's peak and its name label.
    private static let curveLabelGap: CGFloat = 4
    private static let curveLabelPadding: CGFloat = 3

    /// Each curve's substance name at its peak, on a background plate — the
    /// Differentiate Without Color reading of a lane where overlapping curves
    /// are otherwise told apart by hue alone. A label sits right of the peak,
    /// running on past the bubbles' edge where no bubble stands at its height;
    /// beside a bubble it slides left to end at the bubble's edge, over the
    /// curve's own fill rather than into the hour gutter. It steps down past
    /// any label already placed.
    private func drawCurveLabels(
        in context: inout GraphicsContext,
        axisX: CGFloat,
        curveWidth: CGFloat,
        bubbleLeft: CGFloat,
        trailingEdge: CGFloat,
    ) {
        var placed: [CGRect] = []
        let plate = Color.platformSystemBackground.opacity(0.85)
        for series in day.series where !series.label.isEmpty {
            guard let peak = series.labelPeak else { continue }
            let text = context.resolve(
                Text(verbatim: series.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.primary),
            )
            let textSize = text.measure(in: CGSize(width: max(0, bubbleLeft - axisX), height: .infinity))
            let pad = Self.curveLabelPadding
            let width = textSize.width + pad * 2
            let height = textSize.height + pad * 2
            // Inside the slice: the row ends at its edge, and a plate running
            // over it would be cut in two by the next day's row.
            let y = min(max(peak.y - height / 2, 0), day.totalHeight - height)
            let besideBubble = day.cardGroups.contains { $0.topY < y + height && $0.bottomY > y }
            let limit = besideBubble ? bubbleLeft - Self.curveLabelGap : trailingEdge
            let rightX = axisX + curveWidth * CGFloat(peak.v) + Self.curveLabelGap
            let x = max(axisX + Self.curveLabelGap, min(rightX, limit - width))
            var rect = CGRect(x: x, y: y, width: width, height: height)
            while let clash = placed.first(where: { $0.intersects(rect) }) {
                rect.origin.y = clash.maxY + 1
            }
            placed.append(rect)
            context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(plate))
            context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(series.color), lineWidth: 1)
            context.draw(text, in: rect.insetBy(dx: pad, dy: pad))
        }
    }

    /// Opacity of a curve's stroke.
    private static let curveStrokeOpacity = 0.75

    /// The heart-rate trace's share of the curve lane.
    private static let heartRateLaneFraction: CGFloat = 0.5

    /// Heart rate as a thin second trace in the lane — texture under the
    /// curves, never a chart: no labels, no fill, and it draws only where
    /// enough was recorded to make a line.
    private func drawHeartRate(in context: inout GraphicsContext, axisX: CGFloat, laneWidth: CGFloat) {
        guard day.heartRate.count > 1 else { return }
        let width = laneWidth * Self.heartRateLaneFraction
        var path = Path()
        for (i, point) in day.heartRate.enumerated() {
            let pt = CGPoint(x: axisX + width * CGFloat(point.v), y: point.y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(
            path,
            with: .color(Color.secondary.opacity(0.35)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round),
        )
    }

    /// One curve's stroke, split at its phase boundaries: each run of points
    /// in one phase is stroked in that phase's color and blends into the next
    /// run's color over the last tenth of its length, so the arc reads as a
    /// shift along the line rather than a stack of bands.
    private func strokeCurve(
        in context: inout GraphicsContext,
        series: TimelineDayLayout.CurveSeries,
        palette: TimelineCurvePalette,
        axisX: CGFloat,
        curveWidth: CGFloat,
    ) {
        let points = series.points.map { CGPoint(x: axisX + curveWidth * CGFloat($0.v), y: $0.y) }
        let segments = TimelineCurveSegment.segments(of: series.points.map(\.phase))
        // Arc length walked so far, so a dotted curve's dots keep one even
        // spacing across the phase segments instead of restarting at each.
        var travelled: CGFloat = 0

        for (index, segment) in segments.enumerated() {
            guard segment.range.count > 1 else { continue }
            var path = Path()
            path.move(to: points[segment.range.lowerBound])
            var length: CGFloat = 0
            for i in segment.range.dropFirst() {
                path.addLine(to: points[i])
                length += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            }
            let style = series.isUnscaled
                ? StrokeStyle(
                    lineWidth: Self.dottedCurveDotSize,
                    lineCap: .round,
                    dash: [0, Self.dottedCurveSpacing],
                    dashPhase: travelled,
                )
                : StrokeStyle(lineWidth: Self.curveLineWidth, lineCap: .round, lineJoin: .round)
            travelled += length

            let color = palette.color(for: segment.phase).opacity(Self.curveStrokeOpacity)
            let next = segments.count > index + 1 ? segments[index + 1].phase : segment.phase
            let shading: GraphicsContext.Shading
            if next == segment.phase {
                shading = .color(color)
            } else {
                let blended = palette.color(for: next).opacity(Self.curveStrokeOpacity)
                shading = .linearGradient(
                    Gradient(stops: [
                        .init(color: color, location: 0),
                        .init(color: color, location: 1 - TimelineCurvePalette.transitionFraction),
                        .init(color: blended, location: 1),
                    ]),
                    startPoint: CGPoint(x: 0, y: points[segment.range.lowerBound].y),
                    endPoint: CGPoint(x: 0, y: points[segment.range.upperBound].y),
                )
            }
            context.stroke(path, with: shading, style: style)
        }
    }

    /// Consumption-window bars on the vertical axis for doses taken over
    /// time: a rounded pill spanning `[endY, y]` with a small end-cap dot at
    /// `endY`, while the start dose dot anchors the bottom edge.
    /// Bar, cap and start dot share the axis as their center line.
    private func drawConsumptionSpans(in context: inout GraphicsContext, axisX: CGFloat) {
        let barWidth: CGFloat = 3.5
        let barX = axisX - barWidth / 2
        let capRadius: CGFloat = 2.5
        for dot in day.doseDots {
            guard let endY = dot.endY, dot.y - endY >= 2 else { continue }
            guard dot.y >= visibleY.lowerBound, endY <= visibleY.upperBound else { continue }
            let rect = CGRect(x: barX, y: endY, width: barWidth, height: dot.y - endY)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(dot.color.opacity(0.6)))
            let capX = barX + barWidth / 2
            let cap = CGRect(x: capX - capRadius, y: endY - capRadius, width: capRadius * 2, height: capRadius * 2)
            context.fill(Path(ellipseIn: cap), with: .color(dot.color.opacity(0.95)))
        }
    }

    /// Connectors from each dose's position on the axis to its bubble's left
    /// edge: a gentle S-curve (control points at 40 % and 60 % of the run, on
    /// the dot's y and the bubble's y) that fades out by the midpoint, so the
    /// dot side says which bubble is whose and the bubble side stays clean.
    private func drawConnectors(in context: inout GraphicsContext, axisX: CGFloat, bubbleLeft: CGFloat) {
        let run = bubbleLeft - axisX
        guard run > 0 else { return }
        for connector in day.connectors {
            var path = Path()
            path.move(to: CGPoint(x: axisX, y: connector.fromY))
            path.addCurve(
                to: CGPoint(x: bubbleLeft, y: connector.toY),
                control1: CGPoint(x: axisX + run * 0.4, y: connector.fromY),
                control2: CGPoint(x: axisX + run * 0.6, y: connector.toY),
            )
            context.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: [connector.color.opacity(0.5), connector.color.opacity(0.12)]),
                    startPoint: CGPoint(x: axisX, y: 0),
                    endPoint: CGPoint(x: bubbleLeft, y: 0),
                ),
                lineWidth: 1,
            )
        }
    }

    /// Length of the axis fade into a break below the slice.
    private static let axisFadeLength: CGFloat = 40
    /// Half the gap the axis leaves at a compressed stretch.
    private static let axisBreakHalfGap: CGFloat = 3

    /// The time axis, running the slice below any break at its top (bubbles
    /// can spill past the mapped span; the axis keeps going so the strip
    /// reads as unbroken). The newest slice carries an arrowhead at the top —
    /// the axis runs past "now" to where the active doses wind down, and the
    /// arrow says it keeps going up from there. Above a break the axis fades
    /// to transparent, so skipped days read as a gap rather than a line. The
    /// hour marks along it already say which way time runs, so the axis
    /// carries no direction marks of its own.
    private func drawAxis(in context: inout GraphicsContext, axisX: CGFloat) {
        let axisTop: CGFloat = day.breakAbove + (day.showsLiveEdge ? 16 : 0)
        // The live stretch, the newest slice and today's under it, draws heavier.
        let isLive = day.showsLiveEdge || day.isToday
        let axisColor = Color.primary.opacity(isLive ? 0.22 : 0.12)
        // The axis breaks at each compressed stretch: a gap between two short
        // slanted strokes, the chart convention for "time is cut here".
        let breaks = day.compressionMarks.filter { $0 > axisTop + Self.axisBreakHalfGap }.sorted()
        var axisLine = Path()
        var segmentTop = axisTop
        for y in breaks {
            axisLine.move(to: CGPoint(x: axisX, y: segmentTop))
            axisLine.addLine(to: CGPoint(x: axisX, y: y - Self.axisBreakHalfGap))
            segmentTop = y + Self.axisBreakHalfGap
        }
        axisLine.move(to: CGPoint(x: axisX, y: segmentTop))
        axisLine.addLine(to: CGPoint(x: axisX, y: size.height))
        let shading: GraphicsContext.Shading = if day.fadesAxisBelow, size.height > axisTop + Self.axisFadeLength {
            .linearGradient(
                Gradient(stops: [
                    .init(color: axisColor, location: 0),
                    .init(color: axisColor, location: 1 - Self.axisFadeLength / (size.height - axisTop)),
                    .init(color: axisColor.opacity(0), location: 1),
                ]),
                startPoint: CGPoint(x: axisX, y: axisTop),
                endPoint: CGPoint(x: axisX, y: size.height),
            )
        } else {
            .color(axisColor)
        }
        context.stroke(axisLine, with: shading, lineWidth: isLive ? 1 : 0.7)
        var breakMarks = Path()
        for y in breaks {
            for edge in [y - Self.axisBreakHalfGap, y + Self.axisBreakHalfGap] {
                breakMarks.move(to: CGPoint(x: axisX - 4, y: edge + 1.5))
                breakMarks.addLine(to: CGPoint(x: axisX + 4, y: edge - 1.5))
            }
        }
        context.stroke(breakMarks, with: .color(Color.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        if day.showsLiveEdge {
            var arrow = Path()
            arrow.move(to: CGPoint(x: axisX - 4.5, y: axisTop + 6))
            arrow.addLine(to: CGPoint(x: axisX, y: axisTop - 2))
            arrow.addLine(to: CGPoint(x: axisX + 4.5, y: axisTop + 6))
            context.stroke(arrow, with: .color(Color.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}
