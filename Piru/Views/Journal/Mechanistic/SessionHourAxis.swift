import SwiftUI

/// The clock-hour axis every session chart on Effect Estimates draws: the
/// hours it frames, where an hour falls across the plot, and the dotted hour
/// lines with clock labels under the plot and two minor ticks between them.
/// The lens charts and the dopamine charts all frame and draw through it, so
/// one time sits at one x down the whole stack.
struct SessionHourAxis {
    /// The plot area; the window's hours map across its width.
    let rect: CGRect
    /// The first hour (since session start) at the plot's leading edge.
    let start: Double
    /// The hours across the plot.
    let width: Double
    let startDate: Date

    /// Horizontal inset of the plot from the card's edges. Strokes and labels
    /// drawn into the card's corner arcs get sliced, so the plot keeps a
    /// concentric margin.
    static let edge: CGFloat = 14
    /// Room under the plot for the clock labels.
    static let labelBand: CGFloat = 18
    /// Points of breathing room before the first dose, constant on screen at
    /// any zoom.
    static let endPad: CGFloat = 16
    /// The shortest content a chart frames, in hours.
    static let minContentLength: Double = 0.75

    func x(_ hour: Double) -> CGFloat {
        rect.minX + CGFloat((hour - start) / max(width, 0.0001)) * rect.width
    }

    func contains(_ hour: Double) -> Bool {
        hour >= start && hour <= start + width
    }

    /// The labeled hour step for the window's width.
    var step: Double {
        width > 8 ? 4 : width > 4 ? 2 : 1
    }

    /// The hours a session's charts frame: from its first dose to `span`.
    static func content(span: Double, doseHours: [Double]) -> (start: Double, length: Double) {
        let start = min(max(0, doseHours.min() ?? 0), span)
        return (start, max(minContentLength, span - start))
    }

    /// The window that frames a session's content whole on a chart
    /// `chartWidth` points wide: the content's length, starting ``endPad``
    /// points before the first dose.
    static func framedWindow(contentStart: Double, contentLength: Double, chartWidth: CGFloat) -> (start: Double, width: Double) {
        let pad = Double(endPad / max(1, chartWidth)) * contentLength
        return (contentStart - pad, contentLength)
    }

    /// Dotted hour lines across the plot, clock labels under it and two
    /// minor ticks between each labeled hour and the next.
    func draw(in context: inout GraphicsContext) {
        let end = start + width
        var hour = (start / step).rounded(.up) * step
        while hour <= end {
            let lineX = x(hour)
            var line = Path()
            line.move(to: CGPoint(x: lineX, y: rect.minY))
            line.addLine(to: CGPoint(x: lineX, y: rect.maxY))
            context.stroke(line, with: .color(.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            // A label whose text would spill past the plot's margin into the
            // card's corner zone is skipped; its line and ticks still draw.
            if lineX >= rect.minX + 8, lineX <= rect.maxX - 8 {
                var label = context.resolve(Text(Self.hourFormatter.string(from: startDate.addingTimeInterval(hour * 3_600))).font(.system(size: 10)))
                label.shading = .color(.secondary)
                context.draw(label, at: CGPoint(x: lineX, y: rect.maxY + 10))
            }
            for frac in [1.0 / 3.0, 2.0 / 3.0] {
                let tx = x(hour + step * frac)
                guard tx >= rect.minX, tx <= rect.maxX else { continue }
                var tick = Path()
                tick.move(to: CGPoint(x: tx, y: rect.maxY))
                tick.addLine(to: CGPoint(x: tx, y: rect.maxY - 4))
                context.stroke(tick, with: .color(.secondary.opacity(Theme.Opacity.muted)), lineWidth: 1)
            }
            hour += step
        }
    }

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter
    }()
}
