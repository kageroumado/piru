import SwiftUI

/// "When does a day with this substance start and end?" Each day it was
/// logged on is a mark from its first dose to its last, on the journal clock.
struct UsageDaySpanSection: View {
    let spans: UsageDaySpans
    let style: UsageSubstanceStyle
    let frame: UsageDayFrame

    @State private var selected: Int?

    var body: some View {
        let substance = selected.flatMap { spans.bySubstance[$0] == nil ? nil : $0 } ?? spans.selectable.first
        UsageSectionCard(title: "First and last dose") {
            UsageChipPicker(chips: style.chips(spans.selectable), selection: Binding(
                get: { substance },
                set: { selected = $0 },
            ))
            if let substance, let span = spans.bySubstance[substance] {
                UsageLead(lead: lead(span), readout: readout(span))
                VStack(spacing: Spacing.xs) {
                    UsageDaySpanChart(
                        span: span, dayCount: frame.dayCount, firstHour: spans.firstHour, color: style.color(substance),
                    )
                    UsageDayAxis(ticks: frame.ticks, dayCount: frame.dayCount, leadingInset: UsageDaySpanChart.gutter)
                }
                .chartSummaryAccessibility(
                    label: Text("First and last dose"),
                    value: Text(verbatim: "\(style.name(substance)): \(lead(span)). \(readout(span))"),
                )
            }
        }
    }

    private func lead(_ span: UsageDaySpan) -> String {
        let first = UsageFormat.clock(span.typicalFirst, firstHour: spans.firstHour)
        guard span.hasSpan else { return String(localized: "Around \(first)") }
        return String(localized: "\(first) to \(UsageFormat.clock(span.typicalLast, firstHour: spans.firstHour))")
    }

    private func readout(_ span: UsageDaySpan) -> String {
        guard !span.hasSpan else { return String(localized: "Typical first and last dose") }
        return String(localized: "Half the days start within \(UsageFormat.duration(minutes: max(1, span.firstSpreadMinutes))) of it")
    }
}

/// The marks: one per day while a day is wide enough to see, else one per
/// week from the week's typical first dose to its typical last.
private struct UsageDaySpanChart: View {
    let span: UsageDaySpan
    let dayCount: Int
    let firstHour: Int
    let color: Color

    /// Room at the leading edge for the clock labels.
    static let gutter: CGFloat = 44
    private static let height: CGFloat = 150
    /// Under this many points a day, daily marks merge into a smear.
    private static let minimumDayWidth: CGFloat = 3

    var body: some View {
        Canvas { context, size in
            let plotWidth = size.width - Self.gutter
            let dayWidth = plotWidth / CGFloat(max(dayCount, 1))
            func y(_ clock: Double) -> CGFloat {
                size.height * CGFloat(min(max(clock, 0), 24) / 24)
            }
            for hour in stride(from: 0, through: 24, by: 6) {
                var line = Path()
                line.move(to: CGPoint(x: Self.gutter, y: y(Double(hour))))
                line.addLine(to: CGPoint(x: size.width, y: y(Double(hour))))
                context.stroke(line, with: .color(Color.platformQuaternaryLabel), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                let text = context.resolve(
                    Text(UsageFormat.hour(column: hour, firstHour: firstHour)).font(.caption2).foregroundStyle(Theme.secondaryLabel),
                )
                let anchor: UnitPoint = hour == 0 ? .topLeading : (hour == 24 ? .bottomLeading : .leading)
                context.draw(text, at: CGPoint(x: 0, y: y(Double(hour))), anchor: anchor)
            }
            for mark in marks(dayWidth: dayWidth) {
                let top = y(mark.first)
                let rect = CGRect(
                    x: Self.gutter + CGFloat(mark.day) * dayWidth + 0.5, y: top,
                    width: max(1.5, CGFloat(mark.days) * dayWidth - 1), height: max(3, y(mark.last) - top),
                )
                context.fill(Path(roundedRect: rect, cornerRadius: min(2, rect.width / 2)), with: .color(color))
            }
        }
        .frame(height: Self.height)
    }

    private struct Mark {
        let day: Int
        let days: Int
        let first: Double
        let last: Double
    }

    private func marks(dayWidth: CGFloat) -> [Mark] {
        guard dayWidth < Self.minimumDayWidth else {
            return span.days.map { Mark(day: $0.day, days: 1, first: $0.first, last: $0.last) }
        }
        return Dictionary(grouping: span.days) { $0.day / 7 }.compactMap { week, days in
            guard let first = UsageAnalytics.median(days.map(\.first)),
                  let last = UsageAnalytics.median(days.map(\.last)) else { return nil }
            return Mark(day: week * 7, days: 7, first: first, last: last)
        }
    }
}
