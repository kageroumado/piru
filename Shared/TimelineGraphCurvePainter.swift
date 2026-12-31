import SwiftUI

/// Draws the effect curves on the shared axis — each dose on its own, or each
/// redose stack summed — with their resting now-dots and the intake bars of
/// over-time doses along the baseline.
struct TimelineGraphCurvePainter {
    let curves: TimelineGraphCurves
    let plot: TimelineGraphPlot
    let compact: Bool
    let currentTime: Date
    let showNowIndicator: Bool
    /// Set while scrubbing: the scrub dots then stand in for the now-dots.
    let scrubX: CGFloat?
    let emphasis: Emphasis
    /// When set, a hairline drops from each dose's dot to this y, so a lane of
    /// dose labels under the graph can carry the line on to its label.
    var stemBottom: CGFloat?

    /// A dose's mark on its curve: where it was taken, at the height the curve
    /// has at that moment.
    private struct DoseDot {
        let point: CGPoint
        let color: Color
        let opacity: Double
    }

    /// Radius of a dose's dot and of the clear ring cut around it.
    private enum DoseDotMetrics {
        static let radius: CGFloat = 3.75
        static let halo: CGFloat = 1.75
    }

    /// How prominently each curve is drawn. On a busy day only the curves
    /// active *now* (or an isolated one) read at full strength; worn-off
    /// history and non-isolated curves fade back so the graph collapses to
    /// what matters.
    struct Emphasis {
        let compact: Bool
        /// The substance the legend isolates, if any.
        let highlighted: String?
        /// ``TimelineGraphRenderer/hasActiveNow``.
        let hasActiveNow: Bool

        enum Level {
            case full // active now, or the isolated substance
            case faded // worn-off history
            case dimmed // a non-isolated curve while another is isolated

            var fillOpacity: Double {
                switch self {
                case .full: 0.15
                case .faded: 0.06
                case .dimmed: 0.12
                }
            }

            var strokeOpacity: Double {
                switch self {
                case .full: 1
                case .faded, .dimmed: 0.3
                }
            }
        }

        /// Emphasis for a curve given legend isolation and whether its effect
        /// window still includes the current time. Compact contexts
        /// (thumbnails, accessory, Live Activity) and fully historical days
        /// always render at full strength — emphasis is a live,
        /// busy-full-graph declutter, not a global restyle.
        func level(name: String, isActive: Bool) -> Level {
            guard !compact else { return .full }
            if let highlighted, !highlighted.isEmpty {
                return highlighted.caseInsensitiveCompare(name) == .orderedSame ? .full : .dimmed
            }
            guard hasActiveNow else { return .full }
            return isActive ? .full : .faded
        }
    }

    private var earliestDose: Date {
        curves.earliestDose
    }

    /// Every dose's curve on its own, each with a now-dot while it is active.
    func drawOverlapping(in context: GraphicsContext) {
        let vStart = plot.visibleStart
        let vSpan = plot.visibleSpan
        let graphInset = plot.inset
        let graphTop = plot.top
        let graphWidth = plot.width
        let graphHeight = plot.height
        let substances = curves.substances
        var doseDots: [DoseDot] = []
        for substance in substances {
            let color = substance.tint.color
            let substanceOffset = substance.doseTimestamp.timeIntervalSince(earliestDose) / 60
            let scale = curves.drawnAmplitude(for: substance)
            let elapsed = currentTime.timeIntervalSince(substance.doseTimestamp) / 60
            let emph = emphasis.level(
                name: substance.substanceName,
                isActive: elapsed >= 0 && elapsed <= substance.totalMinutes,
            )

            let (fillPath, strokePath) = TimelineGraphPaths.intensityPaths(
                for: substance,
                substanceOffset: substanceOffset,
                plot: plot,
                top: graphTop,
                height: graphHeight,
                scale: scale,
                steps: compact ? 48 : 140,
            )
            // On the home-page thumbnails the area fill turns into mud
            // once several curves overlap, so drop it on busy compact
            // graphs and let the strokes carry the shape.
            if !compact || substances.count <= 3 {
                let fillAlpha = emph.fillOpacity * (substance.isShapeOnly ? 0.65 : 1)
                context.fill(fillPath, with: .color(color.opacity(fillAlpha)))
            }

            context.stroke(
                strokePath,
                with: .color(color.opacity(emph.strokeOpacity)),
                style: TimelineGraphPaths.curveStrokeStyle(isUnscaled: substance.doseIsUnscaled, compact: compact),
            )

            if !compact {
                let x = graphInset + CGFloat((substanceOffset - vStart) / vSpan) * graphWidth
                let y = graphTop + graphHeight - CGFloat(min(1, max(0, TimelineCurveModel.intensity(at: 0, for: substance) * scale))) * graphHeight * 0.93
                doseDots.append(DoseDot(point: CGPoint(x: x, y: y), color: color, opacity: emph.strokeOpacity))
            }

            // Resting now-dot: one on EVERY active curve at the current
            // instant (not just the frontmost), tinted to match each
            // curve's emphasis. Superseded by the scrub dots while scrubbing.
            if showNowIndicator, scrubX == nil, elapsed >= 0, elapsed <= substance.totalMinutes {
                let minutePos = substanceOffset + elapsed
                let x = graphInset + CGFloat((minutePos - vStart) / vSpan) * graphWidth
                let y = graphTop + graphHeight - CGFloat(TimelineCurveModel.intensity(at: elapsed, for: substance) * scale) * graphHeight * 0.93
                if x >= -5, x <= graphWidth + 5 {
                    let dotSize: CGFloat = compact ? 5 : 7
                    let dot = Path(ellipseIn: CGRect(
                        x: x - dotSize / 2,
                        y: y - dotSize / 2,
                        width: dotSize,
                        height: dotSize,
                    ))
                    context.fill(dot, with: .color(color.opacity(emph.strokeOpacity)))
                    context.stroke(dot, with: .color(.white.opacity(0.8 * emph.strokeOpacity)), lineWidth: 1)
                }
            }
        }
        draw(doseDots, in: context)
    }

    /// Every redose stack's summed curve, with a dot on the line at each dose
    /// and a now-dot while the stack is running.
    func drawStacked(in context: GraphicsContext) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphInset = plot.inset
        let graphTop = plot.top
        let graphWidth = plot.width
        let graphHeight = plot.height
        let baseline = graphTop + graphHeight
        let steps = compact ? 60 : TimelineCurveModel.stackedCurveSteps
        let yNorm = curves.yNormalization
        let stackedGroups = curves.stackedGroups

        let nowGlobal = currentTime.timeIntervalSince(earliestDose) / 60
        var doseDots: [DoseDot] = []
        for (index, group) in stackedGroups.enumerated() {
            guard let first = group.first else { continue }
            let color = first.tint.color
            let course = curves.stackedCourse(index)
            let doseCurves = curves.stackedCurves(index)
            let (gStart, gEnd) = curves.stackedGroupRange(group, course: course)
            let gSpan = gEnd - gStart
            guard gSpan > 0 else { continue }
            let activeEnd = group.map { $0.doseTimestamp.timeIntervalSince(earliestDose) / 60 + $0.totalMinutes }.max() ?? gEnd
            let emph = emphasis.level(name: first.substanceName, isActive: nowGlobal >= gStart && nowGlobal <= activeEnd)

            // Sample the merged curve `Hill(Σ magnitude·bell)`. The Hill
            // superposition is already smooth and keeps overlapping crests flat,
            // so no post-hoc envelope low-pass is needed — and spread-out redoses
            // whose bells don't overlap stay as distinct humps (correct: they're
            // separate experiences), instead of being fused into one dome.
            var vs: [Double] = []
            vs.reserveCapacity(steps + 1)
            for i in 0 ... steps {
                let t = gStart + Double(i) / Double(steps) * gSpan
                vs.append(curves.stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: doseCurves) * yNorm)
            }
            // Compress this group's amplitude (its peak) the same way the
            // non-stacked path does, scaling the whole sampled envelope by a
            // single factor so a light group lifts off the axis without
            // deforming its shape.
            let factor = curves.stackedAmplitudeFactor(index)
            if factor != 1 {
                for i in vs.indices {
                    vs[i] *= factor
                }
            }

            func curveValue(atFraction f: Double) -> Double {
                let idx = max(0, min(Double(steps), f * Double(steps)))
                let lo = Int(idx.rounded(.down))
                let hi = min(lo + 1, steps)
                let frac = idx - Double(lo)
                return min(1.0, max(0, vs[lo] * (1 - frac) + vs[hi] * frac))
            }

            var pts: [CGPoint] = []
            pts.reserveCapacity(steps + 1)
            for i in 0 ... steps {
                let t = gStart + Double(i) / Double(steps) * gSpan
                let x = graphInset + CGFloat((t - visibleStart) / visibleSpan) * graphWidth
                let y = baseline - CGFloat(min(1.0, max(0, vs[i]))) * graphHeight * 0.93
                pts.append(CGPoint(x: x, y: y))
            }

            var fillPath = Path()
            let startX = graphInset + CGFloat((gStart - visibleStart) / visibleSpan) * graphWidth
            fillPath.move(to: CGPoint(x: startX, y: baseline))
            TimelineGraphPaths.addSmoothCurve(pts, to: &fillPath, startNew: false)
            let endX = graphInset + CGFloat((gEnd - visibleStart) / visibleSpan) * graphWidth
            fillPath.addLine(to: CGPoint(x: endX, y: baseline))
            fillPath.closeSubpath()
            let isUnscaled = group.allSatisfy(\.doseIsUnscaled)
            let isShapeOnly = group.allSatisfy(\.isShapeOnly)
            // On the home-page thumbnails the fills turn into a single blob once
            // several curves overlap, so drop them on busy compact graphs and
            // let the strokes carry the shape.
            if !compact || stackedGroups.count <= 3 {
                let fillAlpha = emph.fillOpacity * (isShapeOnly ? 0.65 : 1)
                context.fill(fillPath, with: .color(color.opacity(fillAlpha)))
            }

            var strokePath = Path()
            TimelineGraphPaths.addSmoothCurve(pts, to: &strokePath, startNew: true)
            context.stroke(
                strokePath,
                with: .color(color.opacity(emph.strokeOpacity)),
                style: TimelineGraphPaths.curveStrokeStyle(isUnscaled: isUnscaled, compact: compact),
            )

            // A dot on the summed line at each dose, at the height the curve
            // already had when it was taken, so a redose reads where it lands.
            if !compact {
                for dose in group {
                    let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
                    let x = graphInset + CGFloat((offset - visibleStart) / visibleSpan) * graphWidth
                    let y = baseline - CGFloat(curveValue(atFraction: (offset - gStart) / gSpan)) * graphHeight * 0.93
                    doseDots.append(DoseDot(point: CGPoint(x: x, y: y), color: color, opacity: emph.strokeOpacity))
                }
            }

            // Current-time dot on the summed curve. Must use the SAME normalized
            // value as `point(at:)` above — `stackedIntensity * yNorm`, clamped —
            // or the dot detaches from the curve whenever `yNorm` shifts (e.g. a
            // dose is added/removed and the graph rescales to fill the height).
            // Resting now-dot: one on EVERY active group's summed curve (not just
            // the frontmost), tinted to match its emphasis. Superseded by scrub dots.
            let elapsedGlobal = currentTime.timeIntervalSince(earliestDose) / 60
            if showNowIndicator, scrubX == nil, elapsedGlobal >= gStart, elapsedGlobal <= gEnd {
                let x = graphInset + CGFloat((elapsedGlobal - visibleStart) / visibleSpan) * graphWidth
                // Read from the same smoothed sample array as the curve so the
                // dot stays glued to it.
                let v = curveValue(atFraction: (elapsedGlobal - gStart) / gSpan)
                let y = baseline - CGFloat(v) * graphHeight * 0.93
                if x >= -5, x <= graphWidth + 5 {
                    let dotSize: CGFloat = compact ? 5 : 7
                    let dot = Path(ellipseIn: CGRect(
                        x: x - dotSize / 2,
                        y: y - dotSize / 2,
                        width: dotSize,
                        height: dotSize,
                    ))
                    context.fill(dot, with: .color(color.opacity(emph.strokeOpacity)))
                    context.stroke(dot, with: .color(.white.opacity(0.8 * emph.strokeOpacity)), lineWidth: 1)
                }
            }
        }
        draw(doseDots, in: context)
    }

    /// Each dose's dot, over every curve so a later curve's fill never washes
    /// one out: a clear ring cut through what is beneath, then the dot, and
    /// first, when a lane hangs under the graph, its stem.
    private func draw(_ dots: [DoseDot], in context: GraphicsContext) {
        let visible = dots.filter { $0.point.x >= plot.inset - DoseDotMetrics.radius && $0.point.x <= plot.inset + plot.width + DoseDotMetrics.radius }
        guard !visible.isEmpty else { return }
        if let stemBottom {
            for dot in visible {
                var stem = Path()
                stem.move(to: dot.point)
                stem.addLine(to: CGPoint(x: dot.point.x, y: stemBottom))
                context.stroke(stem, with: .color(dot.color.opacity(0.45 * dot.opacity)), lineWidth: 1)
            }
        }
        var cut = context
        cut.blendMode = .destinationOut
        let outer = DoseDotMetrics.radius + DoseDotMetrics.halo
        for dot in visible {
            cut.fill(Path(ellipseIn: CGRect(x: dot.point.x - outer, y: dot.point.y - outer, width: outer * 2, height: outer * 2)), with: .color(.black))
        }
        let r = DoseDotMetrics.radius
        for dot in visible {
            context.fill(Path(ellipseIn: CGRect(x: dot.point.x - r, y: dot.point.y - r, width: r * 2, height: r * 2)), with: .color(dot.color.opacity(dot.opacity)))
        }
    }

    /// Draws horizontal baseline spans for every dose logged over time so the
    /// intake window reads clearly under the convolved effect curve.
    func drawConsumptionBars(in context: GraphicsContext) {
        let bars = TimelineGraphConsumptionBars(
            baselineY: plot.top + plot.height,
            barHeight: compact ? 2.5 : 3.5,
            visibleStart: plot.visibleStart,
            visibleSpan: plot.visibleSpan,
            graphInset: plot.inset,
            graphWidth: plot.width,
            showCaps: !compact,
        )
        for substance in curves.substances {
            guard let duration = substance.consumptionDurationMinutes, duration > 0 else { continue }
            let offset = substance.doseTimestamp.timeIntervalSince(earliestDose) / 60
            let elapsed = currentTime.timeIntervalSince(substance.doseTimestamp) / 60
            let emph = emphasis.level(
                name: substance.substanceName,
                isActive: elapsed >= 0 && elapsed <= substance.totalMinutes,
            )
            bars.draw(
                in: context,
                startMinute: offset,
                durationMinutes: duration,
                color: substance.tint.color.opacity(emph.strokeOpacity * 0.78),
            )
        }
    }
}
