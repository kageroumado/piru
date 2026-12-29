import SwiftUI

/// Draws a busy day as small multiples: one labeled horizon strip per
/// substance, each with its own baseline and vertical scale, and a strip of
/// lollipops for each substance whose doses draw no curve.
struct TimelineGraphLanePainter {
    let curves: TimelineGraphCurves
    let markers: [DoseMarker]
    let plot: TimelineGraphPlot
    let compact: Bool
    let stackRedoses: Bool
    let currentTime: Date
    let showNowIndicator: Bool
    /// Set while scrubbing: the scrub rule then stands in for the now-dots.
    let scrubX: CGFloat?

    private var earliestDose: Date {
        curves.earliestDose
    }

    /// Render a busy day as stacked per-substance lanes. Each lane is an
    /// independent horizon strip: its own baseline, its own vertical scale (so a
    /// faint dose reads as a real hump beside a heavy one), the substance name
    /// inline as a label. The lanes share the x-axis, the gridlines, the now-line
    /// and the scrub rule — only the y-mapping is partitioned. Reuses the same
    /// Bateman path builders, just handed a lane-local top/height.
    func draw(in context: GraphicsContext) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphWidth = plot.width
        let graphHeight = plot.height
        let graphInset = plot.inset
        let graphTop = plot.top
        let curveLanes = curves.laneGroups
        // Duration-less substances get their own labeled lanes too, rather than
        // an unlabelled cluster of dots dumped at the graph's foot — which read
        // as stray, disconnected points overlapping the bottom lane. Every
        // substance is one labeled horizon strip: curves get a hump, instant
        // doses get a baseline row of dots.
        let markerLanes = TimelineCurveModel.markerOnlyLanes(excluding: curveLanes, markers: markers)
        let rowCount = curveLanes.count + markerLanes.count
        guard rowCount > 0 else { return }
        // Pin lanes take a fixed strip; the curves divide what's left. Splitting
        // the canvas evenly gave a two-dot row the same height as a full Bateman
        // hump, so a session with several duration-less substances squeezed
        // every curve flat to pay for them. Capped at half the canvas so a
        // pin-heavy day can't starve the curves either.
        let markerBlock = min(
            CGFloat(markerLanes.count) * GraphMetrics.markerLaneHeight,
            curveLanes.isEmpty ? graphHeight : graphHeight * 0.5,
        )
        let markerLaneHeight = markerLanes.isEmpty ? 0 : markerBlock / CGFloat(markerLanes.count)
        let curveLaneHeight = curveLanes.isEmpty
            ? 0
            : (graphHeight - markerBlock) / CGFloat(curveLanes.count)
        let curveBlock = CGFloat(curveLanes.count) * curveLaneHeight
        // Headroom above each curve and a gap above the baseline keep adjacent
        // lanes from touching; floored so very tight lanes still draw.
        let topHeadroom: CGFloat = min(10, curveLaneHeight * 0.28)
        let bottomGap: CGFloat = 2
        let labelInset: CGFloat = 4

        for (i, lane) in curveLanes.enumerated() {
            let laneTop = graphTop + CGFloat(i) * curveLaneHeight
            let baseline = laneTop + curveLaneHeight - bottomGap
            let amplitude = max(curveLaneHeight - topHeadroom - bottomGap, 6)
            let laneGraphTop = baseline - amplitude
            let color = lane.tint.color

            // Hairline separating this lane from the one above.
            if i > 0 {
                var sep = Path()
                sep.move(to: CGPoint(x: graphInset, y: laneTop))
                sep.addLine(to: CGPoint(x: graphInset + graphWidth, y: laneTop))
                context.stroke(sep, with: .color(.secondary.opacity(0.12)), lineWidth: 0.5)
            }

            // With redose stacking on, the lane shows one summed envelope per
            // route (matching the global stacked view) instead of a pile of
            // overlapping per-dose humps; otherwise each dose draws on its own.
            if stackRedoses {
                let groups = TimelineCurveModel.stackedGroups(of: lane.doses)
                let courses = groups.map(TimelineCurveModel.zeroOrderCourse(for:))
                let doseCurves = groups.map { $0.map(TimelineCurveModel.IntensityCurve.init(for:)) }
                // Per-lane peak across the summed envelopes so this substance's
                // tallest moment fills the lane, independent of the others.
                var peak = 1e-6
                for index in groups.indices {
                    let (group, course) = (groups[index], courses[index])
                    let (gs, ge) = curves.stackedGroupRange(group, course: course)
                    guard ge > gs else { continue }
                    let steps = 40
                    for j in 0 ... steps {
                        let t = gs + Double(j) / Double(steps) * (ge - gs)
                        peak = max(peak, curves.stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: doseCurves[index]))
                    }
                }
                let norm = 1.0 / peak
                for index in groups.indices {
                    drawStackedLaneGroup(groups[index], course: courses[index], curves: doseCurves[index], context: context, color: color, norm: norm, baseline: baseline, amplitude: amplitude)
                }
            } else {
                // Per-lane peak so this substance's tallest moment fills the lane,
                // regardless of how it compares to other substances.
                var peak = 1e-6
                for dose in lane.doses {
                    let hs = curves.heightScale(for: dose)
                    let end = TimelineCurveModel.curveExtent(for: dose)
                    let curve = TimelineCurveModel.IntensityCurve(for: dose)
                    let steps = 40
                    for j in 0 ... steps {
                        let t = Double(j) / Double(steps) * end
                        peak = max(peak, curve.value(at: t) * hs)
                    }
                }
                let norm = 1.0 / peak

                for dose in lane.doses {
                    let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
                    let scale = curves.heightScale(for: dose) * norm
                    let (fill, stroke) = TimelineGraphPaths.intensityPaths(
                        for: dose,
                        substanceOffset: offset,
                        plot: plot,
                        top: laneGraphTop,
                        height: amplitude,
                        scale: scale,
                        steps: compact ? 48 : 140,
                    )
                    context.fill(fill, with: .color(color.opacity(dose.isShapeOnly ? 0.10 : 0.16)))
                    context.stroke(
                        stroke,
                        with: .color(color.opacity(0.9)),
                        style: TimelineGraphPaths.curveStrokeStyle(isUnscaled: dose.doseIsUnscaled, compact: compact, laneMode: true),
                    )
                }

                // "You are here" dot on this lane's frontmost active dose, so a
                // busy day still marks the present per-substance — matching the
                // overlapping/stacked renderers.
                if showNowIndicator, scrubX == nil {
                    let nowGlobal = currentTime.timeIntervalSince(earliestDose) / 60
                    let nowX = graphInset + CGFloat((nowGlobal - visibleStart) / visibleSpan) * graphWidth
                    if nowX >= graphInset, nowX <= graphInset + graphWidth {
                        var bestV = -1.0
                        for dose in lane.doses {
                            let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
                            let elapsed = nowGlobal - offset
                            guard elapsed >= 0, elapsed <= dose.totalMinutes else { continue }
                            let v = TimelineCurveModel.intensity(at: elapsed, for: dose) * curves.heightScale(for: dose) * norm
                            bestV = max(bestV, v)
                        }
                        if bestV >= 0 {
                            let y = baseline - CGFloat(min(1, max(0, bestV))) * amplitude * 0.93
                            TimelineGraphPaths.drawNowDot(context, x: nowX, y: y, color: color)
                        }
                    }
                }
            }

            drawLaneLabel(lane.name, color: color, context: context, laneTop: laneTop, graphInset: graphInset, labelInset: labelInset)

            // Baseline consumption bars for over-time doses in this lane.
            let laneAxis = TimelineGraphConsumptionBars(
                baselineY: baseline,
                barHeight: 3,
                visibleStart: visibleStart,
                visibleSpan: visibleSpan,
                graphInset: graphInset,
                graphWidth: graphWidth,
                showCaps: false,
            )
            for dose in lane.doses {
                guard let duration = dose.consumptionDurationMinutes, duration > 0 else { continue }
                let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
                laneAxis.draw(
                    in: context,
                    startMinute: offset,
                    durationMinutes: duration,
                    color: color.opacity(0.75),
                )
            }

            // A substance can carry both curve doses and duration-less doses (a
            // route with no duration data); draw the latter as low lollipops on
            // this lane's own baseline so they stay attached to their substance
            // without the head punching up through the curve above.
            let attachedLabelWidth = labelInset + 10 + CGFloat(lane.name.count) * 5.5
            let attached = LollipopRow(
                baseline: baseline, laneTop: laneTop, amplitude: min(amplitude, 46), liftFraction: 0.3,
                labelWidth: attachedLabelWidth, radius: 3.5, color: color,
            )
            for marker in markers where marker.substanceName.lowercased() == lane.name.lowercased() {
                drawMarkerLollipop(marker, row: attached, context: context)
            }
        }

        // Each duration-less substance as its own labeled lane below the curves.
        for (j, lane) in markerLanes.enumerated() {
            let i = curveLanes.count + j
            let laneTop = graphTop + curveBlock + CGFloat(j) * markerLaneHeight
            let baseline = laneTop + markerLaneHeight - bottomGap
            let color = lane.tint.color

            if i > 0 {
                var sep = Path()
                sep.move(to: CGPoint(x: graphInset, y: laneTop))
                sep.addLine(to: CGPoint(x: graphInset + graphWidth, y: laneTop))
                context.stroke(sep, with: .color(.secondary.opacity(0.12)), lineWidth: 0.5)
            }

            drawLaneLabel(lane.name, color: color, context: context, laneTop: laneTop, graphInset: graphInset, labelInset: labelInset)

            // Heads ride high in the lane so a real stem drops to the baseline;
            // only markers that actually fall under the name label (near the left
            // edge) are held down to clear it — the rest get the full lane.
            let amplitude = max(markerLaneHeight - bottomGap - 2, 6)
            let r = min(5.5, max(3.5, amplitude * 0.34))
            let labelWidth = labelInset + 10 + CGFloat(lane.name.count) * 5.5
            let row = LollipopRow(
                baseline: baseline, laneTop: laneTop, amplitude: amplitude, liftFraction: 0.72,
                labelWidth: labelWidth, radius: r, color: color,
            )
            for marker in lane.markers {
                drawMarkerLollipop(marker, row: row, context: context)
            }
        }
    }

    /// Draw one stacked redose group's summed envelope inside a lane, normalized
    /// by the lane's own peak (`norm`) and mapped to the lane's `baseline` and
    /// `amplitude`. Mirrors ``TimelineGraphCurvePainter/drawStacked(in:)`` — superpose the per-dose
    /// intensities, then (for a genuine redose stack) pass the envelope through
    /// the effect-site low-pass so frequent redoses read as one smooth session
    /// hump rather than a spiky sawtooth.
    private func drawStackedLaneGroup(
        _ group: [ActiveSubstanceState],
        course: PKModel.ZeroOrderCourse?,
        curves doseCurves: [TimelineCurveModel.IntensityCurve],
        context: GraphicsContext,
        color: Color,
        norm: Double,
        baseline: CGFloat,
        amplitude: CGFloat,
    ) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphWidth = plot.width
        let graphInset = plot.inset
        let (gStart, gEnd) = curves.stackedGroupRange(group, course: course)
        let gSpan = gEnd - gStart
        guard gSpan > 0 else { return }
        let steps = compact ? 48 : 140

        var vs: [Double] = []
        vs.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            let t = gStart + Double(i) / Double(steps) * gSpan
            vs.append(curves.stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: doseCurves) * norm)
        }

        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            let t = gStart + Double(i) / Double(steps) * gSpan
            let x = graphInset + CGFloat((t - visibleStart) / visibleSpan) * graphWidth
            let y = baseline - CGFloat(min(1.0, max(0, vs[i]))) * amplitude * 0.93
            pts.append(CGPoint(x: x, y: y))
        }

        var fill = Path()
        let startX = graphInset + CGFloat((gStart - visibleStart) / visibleSpan) * graphWidth
        fill.move(to: CGPoint(x: startX, y: baseline))
        TimelineGraphPaths.addSmoothCurve(pts, to: &fill, startNew: false)
        let endX = graphInset + CGFloat((gEnd - visibleStart) / visibleSpan) * graphWidth
        fill.addLine(to: CGPoint(x: endX, y: baseline))
        fill.closeSubpath()
        let isUnscaled = group.allSatisfy(\.doseIsUnscaled)
        let isShapeOnly = group.allSatisfy(\.isShapeOnly)
        context.fill(fill, with: .color(color.opacity(isShapeOnly ? 0.10 : 0.16)))

        var stroke = Path()
        TimelineGraphPaths.addSmoothCurve(pts, to: &stroke, startNew: true)
        context.stroke(
            stroke,
            with: .color(color.opacity(0.9)),
            style: TimelineGraphPaths.curveStrokeStyle(isUnscaled: isUnscaled, compact: compact, laneMode: true),
        )

        // "You are here" dot, read from the same smoothed sample array so it
        // stays glued to the rendered envelope.
        if showNowIndicator, scrubX == nil {
            let nowGlobal = currentTime.timeIntervalSince(earliestDose) / 60
            if nowGlobal >= gStart, nowGlobal <= gEnd {
                let nowX = graphInset + CGFloat((nowGlobal - visibleStart) / visibleSpan) * graphWidth
                if nowX >= graphInset, nowX <= graphInset + graphWidth {
                    let idx = max(0, min(Double(steps), (nowGlobal - gStart) / gSpan * Double(steps)))
                    let lo = Int(idx.rounded(.down))
                    let hi = min(lo + 1, steps)
                    let frac = idx - Double(lo)
                    let v = min(1, max(0, vs[lo] * (1 - frac) + vs[hi] * frac))
                    let y = baseline - CGFloat(v) * amplitude * 0.93
                    TimelineGraphPaths.drawNowDot(context, x: nowX, y: y, color: color)
                }
            }
        }
    }

    /// Color swatch + substance name at a lane's top-left.
    private func drawLaneLabel(_ name: String, color: Color, context: GraphicsContext, laneTop: CGFloat, graphInset: CGFloat, labelInset: CGFloat) {
        let dotR: CGFloat = 3
        let dot = Path(ellipseIn: CGRect(x: graphInset + labelInset, y: laneTop + labelInset, width: dotR * 2, height: dotR * 2))
        context.fill(dot, with: .color(color))
        let label = context.resolve(
            Text(name)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary),
        )
        context.draw(label, at: CGPoint(x: graphInset + labelInset + dotR * 2 + 4, y: laneTop + labelInset + dotR), anchor: .leading)
    }

    /// Where a lane draws its lollipops: its baseline and top, how high a head
    /// floats (`liftFraction` of `amplitude`), the width of the name label the
    /// heads keep under, and the heads' radius and color.
    private struct LollipopRow {
        let baseline: CGFloat
        let laneTop: CGFloat
        let amplitude: CGFloat
        let liftFraction: CGFloat
        let labelWidth: CGFloat
        let radius: CGFloat
        let color: Color
    }

    /// A single duration-less dose as a lollipop: a thin stem rising from the
    /// lane baseline to a filled, ringed head at `headCenterY`. The stem grounds
    /// the dose to the time axis while the head gives it the vertical presence of
    /// a curve's hump, so an instant dose reads as a real logged event rather
    /// than a stray fleck on an otherwise empty lane. Mirrors the marker-line +
    /// circle treatment the non-lane overlay already uses.
    private func drawMarkerLollipop(_ marker: DoseMarker, row: LollipopRow, context: GraphicsContext) {
        let baseline = row.baseline, laneTop = row.laneTop, amplitude = row.amplitude
        let liftFraction = row.liftFraction, labelWidth = row.labelWidth, r = row.radius, color = row.color
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphWidth = plot.width
        let graphInset = plot.inset
        let off = marker.timestamp.timeIntervalSince(earliestDose) / 60
        let rawX = graphInset + CGFloat((off - visibleStart) / visibleSpan) * graphWidth
        guard rawX >= graphInset - 1, rawX <= graphInset + graphWidth + 1 else { return }
        let x = min(max(graphInset + r, rawX), graphInset + graphWidth - r)

        // Float the head at a fraction of the lane height, but never higher than
        // the name label allows — and only markers whose x falls under the label
        // (near the left edge) are held down; the rest float free for a full stem.
        let lifted = baseline - amplitude * liftFraction
        let minHeadY = x < graphInset + labelWidth ? laneTop + 13 + r : laneTop + r + 2
        let headCenterY = min(max(lifted, minHeadY), baseline - r * 0.4)

        // Stem fades toward the foot so it reads as grounded rather than a hard
        // full-strength rule competing with the curves.
        var stem = Path()
        stem.move(to: CGPoint(x: x, y: baseline))
        stem.addLine(to: CGPoint(x: x, y: headCenterY))
        context.stroke(
            stem,
            with: .linearGradient(
                Gradient(colors: [color.opacity(0.2), color.opacity(0.85)]),
                startPoint: CGPoint(x: x, y: baseline),
                endPoint: CGPoint(x: x, y: headCenterY),
            ),
            lineWidth: 3,
        )

        let head = Path(ellipseIn: CGRect(x: x - r, y: headCenterY - r, width: r * 2, height: r * 2))
        context.fill(head, with: .color(color))
    }
}
