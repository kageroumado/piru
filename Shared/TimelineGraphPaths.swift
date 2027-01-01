import SwiftUI

/// The plot column one draw pass paints into, with the stretch of the time
/// axis it shows: a minute `m` after the first dose sits at
/// `inset + (m - visibleStart) / visibleSpan * width`.
nonisolated struct TimelineGraphPlot {
    let inset: CGFloat
    let top: CGFloat
    let width: CGFloat
    let height: CGFloat
    let visibleStart: Double
    let visibleSpan: Double
}

/// The curve shapes and marks every timeline-graph painter draws with.
enum TimelineGraphPaths {
    /// A dose's curve sampled once in `steps` steps, as the area under it and
    /// its outline, for a curve whose baseline is `top + height`.
    static func intensityPaths(
        for substance: ActiveSubstanceState,
        substanceOffset: Double,
        plot: TimelineGraphPlot,
        top graphTop: CGFloat,
        height graphHeight: CGFloat,
        scale: Double = 1.0,
        steps: Int,
    ) -> (fill: Path, stroke: Path) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphWidth = plot.width
        let graphInset = plot.inset
        let baseline = graphTop + graphHeight
        let drawEnd = TimelineCurveModel.curveExtent(for: substance)
        let curve = TimelineCurveModel.IntensityCurve(for: substance)
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            let t = Double(i) / Double(steps) * drawEnd
            let x = graphInset + CGFloat((substanceOffset + t - visibleStart) / visibleSpan) * graphWidth
            let y = graphTop + graphHeight - CGFloat(curve.value(at: t) * scale) * graphHeight * 0.93
            pts.append(CGPoint(x: x, y: y))
        }
        let fill = Path { path in
            let startX = graphInset + CGFloat((substanceOffset - visibleStart) / visibleSpan) * graphWidth
            path.move(to: CGPoint(x: startX, y: baseline))
            addSmoothCurve(pts, to: &path, startNew: false)
            let endX = graphInset + CGFloat((substanceOffset + drawEnd - visibleStart) / visibleSpan) * graphWidth
            path.addLine(to: CGPoint(x: endX, y: baseline))
            path.closeSubpath()
        }
        let stroke = Path { path in
            addSmoothCurve(pts, to: &path, startNew: true)
        }
        return (fill, stroke)
    }

    /// Append a smooth curve through `pts` using a **monotone** cubic Hermite
    /// spline (Fritsch–Carlson tangents) converted to cubic Bézier segments.
    ///
    /// Never interpolate with a tangent scheme that isn't monotone-clamped: a
    /// fast-onset dose (kratom) sits flat at baseline through the onset, then
    /// rises near-vertically, and an averaged tangent at that corner dips the
    /// spline *below the baseline* before the rise or bulges *above* the flat
    /// peak plateau. Fritsch–Carlson clamps each tangent so the interpolant
    /// stays monotone within every monotone data run: zero slope at extrema (a
    /// rounded peak, a clean baseline touchdown) and no excursion past the data.
    /// Because x is strictly increasing for a sampled curve we interpolate y as a
    /// function of x, so the guarantee holds in screen space directly.
    ///
    /// When `startNew` is false the current point is assumed to be `pts[0]` (used
    /// by the fill path, which has already moved to the baseline start).
    static func addSmoothCurve(_ pts: [CGPoint], to path: inout Path, startNew: Bool) {
        guard pts.count >= 2 else {
            if let p = pts.first {
                if startNew {
                    path.move(to: p)
                } else {
                    path.addLine(to: p)
                }
            }
            return
        }
        let n = pts.count

        // Secant slopes dy/dx between consecutive samples. x increases left→right,
        // so dx > 0; guard against a degenerate coincident pair anyway.
        var delta = [Double](repeating: 0, count: n - 1)
        for i in 0 ..< n - 1 {
            let dx = Double(pts[i + 1].x - pts[i].x)
            delta[i] = dx != 0 ? Double(pts[i + 1].y - pts[i].y) / dx : 0
        }

        // Fritsch–Carlson tangents: average adjacent secants, force zero at any
        // sign change (local extremum), and cap magnitude at 3× the smaller
        // neighbouring secant so a cubic segment can't overshoot its endpoints.
        var m = [Double](repeating: 0, count: n)
        m[0] = delta[0]
        m[n - 1] = delta[n - 2]
        for i in 1 ..< n - 1 {
            if delta[i - 1] * delta[i] <= 0 {
                m[i] = 0
            } else {
                let avg = (delta[i - 1] + delta[i]) / 2
                let lim = 3 * min(abs(delta[i - 1]), abs(delta[i]))
                m[i] = min(max(avg, -lim), lim)
            }
        }

        if startNew { path.move(to: pts[0]) } else { path.addLine(to: pts[0]) }
        for i in 0 ..< n - 1 {
            let dx = Double(pts[i + 1].x - pts[i].x)
            let c1 = CGPoint(x: pts[i].x + CGFloat(dx / 3), y: pts[i].y + CGFloat(m[i] * dx / 3))
            let c2 = CGPoint(x: pts[i + 1].x - CGFloat(dx / 3), y: pts[i + 1].y - CGFloat(m[i + 1] * dx / 3))
            path.addCurve(to: pts[i + 1], control1: c1, control2: c2)
        }
    }

    /// Stroke style for an effect curve: solid for a measured dose on a ladder,
    /// round dots for an unscaled or shape-only curve (unknown amount,
    /// level-based dose, or a substance without a dose ladder) so the curve
    /// shows onset, come-up, peak, and end timing without claiming an intensity.
    nonisolated static func curveStrokeStyle(
        isUnscaled: Bool,
        compact: Bool,
        laneMode: Bool = false,
    ) -> StrokeStyle {
        if isUnscaled {
            let dotSize: CGFloat = compact ? 1.8 : (laneMode ? 2.0 : 2.4)
            let spacing: CGFloat = compact ? 4.0 : 5.5
            return StrokeStyle(lineWidth: dotSize, lineCap: .round, dash: [0, spacing])
        }
        let width: CGFloat = laneMode ? 1.6 : (compact ? 1.5 : 2.0)
        return StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    /// The "you are here" dot: a filled, white-ringed circle on a curve at the
    /// current moment, as the lane and stacked-lane renderers mark the present.
    static func drawNowDot(_ context: GraphicsContext, x: CGFloat, y: CGFloat, color: Color, size: CGFloat = 7) {
        let dot = Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
        context.fill(dot, with: .color(color))
        context.stroke(dot, with: .color(.white.opacity(0.85)), lineWidth: 1)
    }
}

/// A baseline that over-time doses draw their intake windows on: a rounded
/// bar from the start of consumption to its end, with a cap at each end that
/// lies in the plot when `showCaps`.
struct TimelineGraphConsumptionBars {
    let baselineY: CGFloat
    let barHeight: CGFloat
    let visibleStart: Double
    let visibleSpan: Double
    let graphInset: CGFloat
    let graphWidth: CGFloat
    let showCaps: Bool

    func draw(
        in context: GraphicsContext,
        startMinute: Double,
        durationMinutes: Double,
        color: Color,
    ) {
        guard visibleSpan > 0, graphWidth > 0 else { return }
        let rawStart = graphInset + CGFloat((startMinute - visibleStart) / visibleSpan) * graphWidth
        let rawEnd = graphInset + CGFloat((startMinute + durationMinutes - visibleStart) / visibleSpan) * graphWidth
        let left = max(graphInset, rawStart)
        let right = min(graphInset + graphWidth, rawEnd)
        guard right - left >= 1 else { return }
        let rect = CGRect(
            x: left,
            y: baselineY - barHeight,
            width: right - left,
            height: barHeight,
        )
        context.fill(Path(roundedRect: rect, cornerRadius: barHeight / 2), with: .color(color))
        if showCaps {
            let capRadius: CGFloat = 2.5
            let capY = baselineY - barHeight / 2
            if rawStart >= graphInset, rawStart <= graphInset + graphWidth {
                let startCap = CGRect(x: rawStart - capRadius, y: capY - capRadius, width: capRadius * 2, height: capRadius * 2)
                context.fill(Path(ellipseIn: startCap), with: .color(color))
            }
            if rawEnd >= graphInset, rawEnd <= graphInset + graphWidth {
                let endCap = CGRect(x: rawEnd - capRadius, y: capY - capRadius, width: capRadius * 2, height: capRadius * 2)
                context.fill(Path(ellipseIn: endCap), with: .color(color))
            }
        }
    }
}
