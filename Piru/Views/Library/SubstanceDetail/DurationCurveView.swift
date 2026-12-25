import SwiftUI

/// The effect-over-time curve for the redesigned Dose & Duration card: an
/// accent-tinted, theme-aware area curve of idealized intensity vs time for the
/// selected route, derived from the ``DurationProfile``'s phase boundaries
/// (rise · plateau · fall), with hour gridlines and faint phase bands.
///
/// Shares its curve math (``EffectCurveShape``) with the share card's monochrome
/// `MonochromeDoseGraph` so the two never drift; this is the in-app color version
/// that reads on the light detail background. Renders nothing meaningful when the
/// route has only a total and no phases — callers gate on ``canRender(_:)`` and
/// keep the onset/peak/total trio instead.
struct DurationCurveView: View {
    let boundaries: PhaseBoundaries
    var accent: Color = Theme.accent

    /// True when the profile has a shaped curve worth drawing — i.e. the phases
    /// span more than roughly the onset alone. A total-only route collapses to a
    /// spike and should show the trio without the curve.
    static func canRender(_ boundaries: PhaseBoundaries) -> Bool {
        boundaries.offsetEnd > boundaries.onsetEnd + 1
    }

    /// The boundaries to draw for `duration`, or nil when they make no shaped
    /// curve. With a `category`, phases the profile leaves out are shaped the way
    /// the journal shapes them, so every chart of the same profile agrees.
    static func boundaries(for duration: DurationProfile, category: SubstanceCategory?) -> PhaseBoundaries? {
        let profile = category.map { duration.fillingMissingPhases(for: $0) } ?? duration
        let boundaries = profile.phaseBoundaries
        return canRender(boundaries) ? boundaries : nil
    }

    private struct Band: Identifiable {
        let id: Int
        let start: Double
        let end: Double
        let opacity: Double
    }

    private var anchors: TimelineCurveModel.CurveAnchors {
        EffectCurveShape.curveAnchors(for: boundaries)
    }

    private var bands: [Band] {
        let a = anchors
        return [
            Band(id: 0, start: 0, end: a.onsetEnd, opacity: 0.28),
            Band(id: 1, start: a.onsetEnd, end: a.comeupEnd, opacity: 0.40),
            Band(id: 2, start: a.comeupEnd, end: a.peakEnd, opacity: 0.60),
            Band(id: 3, start: a.peakEnd, end: a.offsetEnd, opacity: 0.34),
        ]
    }

    var body: some View {
        GeometryReader { geo in
            let total = max(anchors.offsetEnd, 1)
            let width = geo.size.width
            let plotTop: CGFloat = 14
            let plotH = max(geo.size.height - plotTop, 1)
            let xf: (Double) -> CGFloat = { CGFloat($0 / total) * width }

            ZStack(alignment: .topLeading) {
                // Faint phase bands — deepen toward the peak so the plateau reads.
                // Masked to the area *under* the curve: drawn to the full plot
                // height they put tint above the line, which reads as the fill
                // bleeding out of the chart rather than as phase shading.
                ZStack(alignment: .topLeading) {
                    ForEach(bands) { band in
                        Rectangle().fill(accent.opacity(band.opacity * 0.20))
                            .frame(width: max(xf(band.end) - xf(band.start), 0), height: plotH)
                            .offset(x: xf(band.start), y: plotTop)
                    }
                }
                .frame(width: width, height: geo.size.height, alignment: .topLeading)
                .mask(alignment: .topLeading) {
                    EffectCurveShape(boundaries: boundaries)
                        .frame(width: width, height: plotH)
                        .offset(y: plotTop)
                }
                // Hour gridlines + labels.
                ForEach(hourMarks(total, width: width), id: \.self) { hour in
                    let hx = xf(Double(hour) * 60)
                    Rectangle().fill(Color.primary.opacity(Theme.Opacity.hairline))
                        .frame(width: 1, height: plotH).offset(x: hx, y: plotTop)
                    Text(verbatim: "\(hour)h")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.secondaryLabel)
                        .offset(x: hx + 3, y: plotTop + plotH - 12)
                }
                // Filled area under the curve.
                EffectCurveShape(boundaries: boundaries)
                    .fill(LinearGradient(
                        colors: [accent.opacity(0.20), accent.opacity(0.0)],
                        startPoint: .top, endPoint: .bottom,
                    ))
                    .frame(height: plotH).offset(y: plotTop)
                // The intensity line itself.
                EffectCurveShape(boundaries: boundaries, strokeOnly: true)
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .frame(height: plotH).offset(y: plotTop)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Effect over time: rises over the come-up, plateaus at peak, then falls.")
    }

    /// Room a label needs right of its gridline: the 3-pt gap plus "12h" at 8 pt.
    private static let hourLabelRoom: CGFloat = 18

    /// Whole hours inside the curve whose label fits before the chart's end, so
    /// a short chart never draws a label cut off by its own edge.
    private func hourMarks(_ total: Double, width: CGFloat) -> [Int] {
        var out: [Int] = []
        var hour = 1
        while Double(hour) * 60 < total {
            if CGFloat(Double(hour) * 60 / total) * width + Self.hourLabelRoom <= width {
                out.append(hour)
            }
            hour += 1
        }
        return out
    }
}

/// Idealized effect-over-time curve derived from a duration profile's phase
/// boundaries using ``TimelineCurveModel/EffectCurveParams``: flat through
/// onset, rising across come-up, gently domed across peak, and falling across
/// offset. The x-axis stops at `offsetEnd` (the acute end). `strokeOnly` traces
/// just the top line; otherwise it closes to the baseline for a fill.
///
/// Shared by ``DurationCurveView`` (in-app, accent) and the share card's
/// `MonochromeDoseGraph` (plate, monochrome) so both agree with the dose
/// timeline.
nonisolated struct EffectCurveShape: Shape {
    let boundaries: PhaseBoundaries
    var strokeOnly: Bool = false

    static func curveAnchors(for boundaries: PhaseBoundaries) -> TimelineCurveModel.CurveAnchors {
        TimelineCurveModel.curveAnchors(
            onsetEnd: boundaries.onsetEnd,
            comeupEnd: boundaries.comeupEnd,
            peakEnd: boundaries.peakEnd,
            offsetEnd: boundaries.offsetEnd,
            comeupSpread: nil,
            offsetSpread: nil,
        )
    }

    static func intensity(at minutes: Double, boundaries: PhaseBoundaries) -> Double {
        guard minutes >= 0 else { return 0 }
        let anchors = curveAnchors(for: boundaries)
        return TimelineCurveModel.EffectCurveParams(anchors: anchors, peakSpreadMinutes: nil)
            .value(at: minutes)
    }

    func path(in rect: CGRect) -> Path {
        let anchors = Self.curveAnchors(for: boundaries)
        let params = TimelineCurveModel.EffectCurveParams(anchors: anchors, peakSpreadMinutes: nil)
        let total = max(anchors.offsetEnd, 1)
        let steps = 96
        // Inset the baseline slightly so the 2.2 pt stroke stays unclipped across the flat onset lag.
        let strokePad = min(CGFloat(1.5), rect.height * 0.04)
        let usableH = max(rect.height - strokePad, 1)
        var path = Path()
        if !strokeOnly { path.move(to: CGPoint(x: rect.minX, y: rect.maxY)) }
        for i in 0 ... steps {
            let f = Double(i) / Double(steps)
            let x = rect.minX + rect.width * CGFloat(f)
            let value = min(max(params.value(at: f * total), 0), 1)
            let y = rect.maxY - strokePad - usableH * CGFloat(value)
            if i == 0, strokeOnly {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if !strokeOnly {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
