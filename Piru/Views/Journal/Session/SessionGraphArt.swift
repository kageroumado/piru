import SwiftUI

/// A line-art chart card drawn in one color (accent when selected, gray
/// otherwise), its curves sketched by the caller: the session options'
/// counterpart of ``MenuPhoneThumbnail``. The frame is the bordered session
/// chart's, a rounded card with a baseline, so each choice reads as a picture
/// of the graph it gives.
struct MenuChartThumbnail: View {
    let selected: Bool
    /// Draws the curves into the plot rect, whose bottom edge is the baseline.
    let sketch: (GraphicsContext, CGRect, Color) -> Void

    var body: some View {
        Canvas { context, size in
            let color: Color = selected ? Theme.accent : Theme.secondaryLabel
            let line = max(1.3, size.height * 0.032)
            let card = CGRect(x: line, y: line, width: size.width - line * 2, height: size.height - line * 2)
            context.stroke(
                Path(roundedRect: card, cornerRadius: size.height * 0.18, style: .continuous),
                with: .color(color), lineWidth: line,
            )
            let plot = card.insetBy(dx: card.width * 0.1, dy: card.height * 0.16)
            var baseline = Path()
            baseline.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            baseline.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            context.stroke(baseline, with: .color(color.opacity(0.45)), lineWidth: 0.7)
            sketch(context, plot, color)
        }
    }
}

/// The session graph's choices as ``MenuChartThumbnail`` sketches: repeated
/// doses drawn one curve each or summed into one, and curve heights compared
/// across substances or each scaled to its own peak.
enum SessionGraphArt {
    /// Two equal doses of one substance, each its own curve, overlapping.
    static func eachDose(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        let first = Hump(start: 0.02, end: 0.62, height: 0.6)
        let second = Hump(start: 0.34, end: 0.98, height: 0.6)
        for hump in [first, second] {
            draw(hump.path(in: rect), in: context, color: color)
        }
        dot(at: first.point(atX: first.start, in: rect), in: context, color: color)
        dot(at: second.point(atX: second.start, in: rect), in: context, color: color)
    }

    /// The same two doses summed into one curve, with a dot on it at each.
    static func combined(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        let first = Hump(start: 0.02, end: 0.62, height: 0.5)
        let second = Hump(start: 0.34, end: 0.98, height: 0.5)
        let sum = { (x: Double) in first.value(atX: x) + second.value(atX: x) }
        draw(path(of: sum, from: 0.02, to: 0.98, in: rect), in: context, color: color)
        dot(at: point(x: 0.02, value: sum(0.02), in: rect), in: context, color: color)
        dot(at: point(x: 0.34, value: sum(0.34), in: rect), in: context, color: color)
    }

    /// A heavy dose of one substance standing over a light dose of another,
    /// the second dashed.
    static func byDose(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        draw(Hump(start: 0.02, end: 0.66, height: 0.92).path(in: rect), in: context, color: color)
        draw(Hump(start: 0.3, end: 0.98, height: 0.36).path(in: rect), in: context, color: color, dashed: true)
    }

    /// The same two substances, each reaching the top line.
    static func ownPeak(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        var top = Path()
        top.move(to: CGPoint(x: rect.minX, y: rect.minY))
        top.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        context.stroke(top, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
        draw(Hump(start: 0.02, end: 0.66, height: 0.92).path(in: rect), in: context, color: color)
        draw(Hump(start: 0.3, end: 0.98, height: 0.92).path(in: rect), in: context, color: color, dashed: true)
    }

    /// One dose's curve across a stretch of the plot: a fast rise to its peak
    /// about a third of the way in, then a slower fall.
    private struct Hump {
        let start: Double
        let end: Double
        let height: Double

        func value(atX x: Double) -> Double {
            guard x > start, x < end else { return 0 }
            let progress = pow((x - start) / (end - start), 0.65)
            let swell = sin(.pi * progress)
            return height * swell * swell
        }

        func point(atX x: Double, in rect: CGRect) -> CGPoint {
            SessionGraphArt.point(x: x, value: value(atX: x), in: rect)
        }

        func path(in rect: CGRect) -> Path {
            SessionGraphArt.path(of: value(atX:), from: start, to: end, in: rect)
        }
    }

    private static let samples = 28

    private static func point(x: Double, value: Double, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * x, y: rect.maxY - rect.height * min(value, 1))
    }

    private static func path(of value: (Double) -> Double, from start: Double, to end: Double, in rect: CGRect) -> Path {
        var path = Path()
        for step in 0 ... samples {
            let x = start + (end - start) * Double(step) / Double(samples)
            let p = point(x: x, value: value(x), in: rect)
            if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    private static func draw(_ curve: Path, in context: GraphicsContext, color: Color, dashed: Bool = false) {
        var area = curve
        area.closeSubpath()
        context.fill(area, with: .color(color.opacity(dashed ? 0.1 : 0.2)))
        context.stroke(
            curve, with: .color(color),
            style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round, dash: dashed ? [2.5, 1.8] : []),
        )
    }

    private static func dot(at point: CGPoint, in context: GraphicsContext, color: Color) {
        let radius: CGFloat = 2.2
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(color),
        )
    }
}
