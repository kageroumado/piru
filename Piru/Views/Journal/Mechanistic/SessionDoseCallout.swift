import SwiftUI

/// What a tapped dose shows on a session chart: its guide drawn solid, and a
/// chip at the top of the plot naming the dose and its time. Every chart on
/// Effect Estimates shares one selection, so the same dose stands out down
/// the whole stack.
enum SessionDoseCallout {
    /// How far from a dose's guide a tap still selects it.
    static let reach: CGFloat = 22

    private enum Metric {
        static let paddingX: CGFloat = 7
        static let paddingY: CGFloat = 3
        static let corner: CGFloat = 7
    }

    /// The dose whose guide is nearest `x`, within ``reach``.
    static func mark(
        at x: CGFloat, in marks: [MechanisticSessionModel.DoseMark], axis: SessionHourAxis,
    ) -> MechanisticSessionModel.DoseMark? {
        let visible = marks.filter { axis.contains($0.hours) }
        guard let nearest = visible.min(by: { abs(axis.x($0.hours) - x) < abs(axis.x($1.hours) - x) }),
              abs(axis.x(nearest.hours) - x) <= reach
        else { return nil }
        return nearest
    }

    static func draw(_ mark: MechanisticSessionModel.DoseMark, axis: SessionHourAxis, in context: inout GraphicsContext) {
        guard axis.contains(mark.hours) else { return }
        let x = axis.x(mark.hours), rect = axis.rect
        var guide = Path()
        guide.move(to: CGPoint(x: x, y: rect.minY))
        guide.addLine(to: CGPoint(x: x, y: rect.maxY))
        context.stroke(guide, with: .color(mark.tint.color), lineWidth: 1.5)

        let time = axis.startDate.addingTimeInterval(mark.hours * 3_600).formatted(date: .omitted, time: .shortened)
        let text = context.resolve(CanvasLabel(
            "\(mark.title) · \(time)",
            font: .style(.caption2, weight: .semibold),
            color: Color.platformSystemBackground,
        ))
        let size = text.measure(in: CGSize(width: rect.width, height: rect.height))
        let width = size.width + Metric.paddingX * 2, height = size.height + Metric.paddingY * 2
        // Centered on the guide, kept inside the plot.
        let midX = min(max(x, rect.minX + width / 2), max(rect.minX + width / 2, rect.maxX - width / 2))
        let chip = CGRect(x: midX - width / 2, y: rect.minY, width: width, height: height)
        context.fill(Path(roundedRect: chip, cornerRadius: Metric.corner), with: .color(.primary))
        context.draw(text, at: CGPoint(x: chip.midX, y: chip.midY))
    }
}
