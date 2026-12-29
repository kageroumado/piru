import SwiftUI

/// The groupings' screen sketches for ``MenuPhoneThumbnail``, each the shape
/// of its journal layout: the timeline as one unbroken axis with its curves
/// on the left and the sessions beside it, Days as a short card per day under
/// its date, and Grouped as a few sections, each a header over one card of
/// rows.
enum JournalGroupingArt {
    static func sketch(for grouping: JournalGrouping) -> (GraphicsContext, CGRect, Color) -> Void {
        switch grouping {
        case .timeline: drawTimeline
        case .byDay: drawDayGroups
        case .grouped: drawSectionGroups
        }
    }

    /// One axis running the full height with hour ticks, two dose curves
    /// swelling off it, and a session card to the right of each, level with
    /// the curve's start. Nothing breaks the column: the days run into one
    /// another.
    private static func drawTimeline(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        let unit = rect.height / 26
        let axisX = rect.minX + unit * 1.2

        for hour in stride(from: 1, to: 26, by: 3) {
            let y = rect.minY + unit * CGFloat(hour)
            line(context, x: axisX - unit * 1.1, y: y, width: unit * 0.8, height: 0.6, color: color.opacity(0.45))
        }
        var axis = Path()
        axis.move(to: CGPoint(x: axisX, y: rect.minY))
        axis.addLine(to: CGPoint(x: axisX, y: rect.maxY))
        context.stroke(axis, with: .color(color), lineWidth: 0.9)

        let cardX = axisX + unit * 4.4
        let sessions: [(top: CGFloat, length: CGFloat, swell: CGFloat, card: CGFloat)] = [
            (top: 2, length: 10, swell: 3.4, card: 5.5),
            (top: 14, length: 11, swell: 2.6, card: 7),
        ]
        for session in sessions {
            let top = rect.minY + unit * session.top
            let bottom = top + unit * session.length
            let swell = unit * session.swell
            var curve = Path()
            curve.move(to: CGPoint(x: axisX, y: top))
            curve.addCurve(
                to: CGPoint(x: axisX, y: bottom),
                control1: CGPoint(x: axisX + swell * 1.7, y: top + unit * session.length * 0.1),
                control2: CGPoint(x: axisX + swell * 0.4, y: top + unit * session.length * 0.75),
            )
            curve.closeSubpath()
            context.fill(curve, with: .color(color.opacity(0.35)))
            context.stroke(curve, with: .color(color.opacity(0.8)), lineWidth: 0.6)

            context.fill(
                Path(ellipseIn: CGRect(x: axisX - unit * 0.7, y: top - unit * 0.7, width: unit * 1.4, height: unit * 1.4)),
                with: .color(color),
            )
            let cardRect = CGRect(x: cardX, y: top - unit * 0.6, width: rect.maxX - cardX, height: unit * session.card)
            card(context, cardRect, unit: unit, color: color)
            line(context, x: cardX + unit, y: cardRect.minY + unit * 1.1, width: cardRect.width * 0.6, height: unit * 0.9, color: color)
            line(context, x: cardX + unit, y: cardRect.minY + unit * 2.7, width: cardRect.width * 0.4, height: unit * 0.7, color: color.opacity(0.5))
        }
    }

    /// Three days, each a date line over its own short card holding one
    /// session: the list cut into separate blocks, newest first.
    private static func drawDayGroups(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        let unit = rect.height / 26
        for dayTop in [0, 9, 18] as [CGFloat] {
            let top = rect.minY + unit * dayTop
            line(context, x: rect.minX + unit * 0.4, y: top, width: rect.width * 0.45, height: unit * 1.0, color: color)
            let cardRect = CGRect(x: rect.minX, y: top + unit * 1.8, width: rect.width, height: unit * 5.4)
            card(context, cardRect, unit: unit, color: color)
            let inset = unit * 1.1
            line(context, x: cardRect.minX + inset, y: cardRect.minY + unit * 1.2, width: cardRect.width * 0.6, height: unit * 1.0, color: color.opacity(0.8))
            line(context, x: cardRect.minX + inset, y: cardRect.minY + unit * 3.1, width: cardRect.width * 0.4, height: unit * 0.8, color: color.opacity(0.4))
        }
    }

    /// Two sections, each a colored dot and name with a disclosure chevron
    /// over one card of three rows: the log gathered under a substance or a
    /// class rather than a day.
    private static func drawSectionGroups(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        let unit = rect.height / 26
        for groupTop in [0, 13.5] as [CGFloat] {
            let top = rect.minY + unit * groupTop
            let dot = unit * 1.4
            context.fill(Path(ellipseIn: CGRect(x: rect.minX, y: top - unit * 0.1, width: dot, height: dot)), with: .color(color))
            line(context, x: rect.minX + dot + unit * 0.8, y: top, width: rect.width * 0.45, height: unit * 1.2, color: color)
            let chevron = unit * 1.2
            var disclosure = Path()
            disclosure.move(to: CGPoint(x: rect.maxX - chevron, y: top + unit * 0.2))
            disclosure.addLine(to: CGPoint(x: rect.maxX - chevron / 2, y: top + unit * 0.2 + chevron / 2))
            disclosure.addLine(to: CGPoint(x: rect.maxX, y: top + unit * 0.2))
            context.stroke(disclosure, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round, lineJoin: .round))

            let cardRect = CGRect(x: rect.minX, y: top + unit * 2.4, width: rect.width, height: unit * 9.6)
            card(context, cardRect, unit: unit, color: color)
            let inset = unit * 1.1
            let rowHeight = cardRect.height / 3
            for row in 0 ..< 3 {
                let rowTop = cardRect.minY + rowHeight * CGFloat(row)
                line(context, x: cardRect.minX + inset, y: rowTop + unit * 1.1, width: cardRect.width * 0.55, height: unit * 0.9, color: color.opacity(0.8))
                if row > 0 {
                    line(context, x: cardRect.minX + inset, y: rowTop, width: cardRect.width - inset * 2, height: 0.5, color: color.opacity(0.3))
                }
            }
        }
    }

    /// A session or section card: a faint fill under a thin rim.
    private static func card(_ context: GraphicsContext, _ rect: CGRect, unit: CGFloat, color: Color) {
        let shape = Path(roundedRect: rect, cornerRadius: unit * 1.2)
        context.fill(shape, with: .color(color.opacity(0.12)))
        context.stroke(shape, with: .color(color.opacity(0.45)), lineWidth: 0.6)
    }

    private static func line(_ context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, color: Color) {
        context.fill(
            Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: height / 2),
            with: .color(color),
        )
    }
}
