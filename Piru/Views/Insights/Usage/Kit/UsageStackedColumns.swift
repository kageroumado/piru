import Charts
import SwiftUI

/// One series of a ``UsageStackedColumns`` chart: a dose level, a class.
struct UsageStackSeries: Identifiable {
    let id: Int
    /// The band's identity in the chart: Swift Charts stacks by the plottable
    /// a mark is styled by, so this is also the name shown.
    let name: String
    let style: AnyShapeStyle
}

/// One band of one column.
struct UsageStackSlice: Identifiable {
    let date: Date
    let series: Int
    let name: String
    let value: Double

    var id: String {
        "\(date.timeIntervalSince1970)-\(series)"
    }
}

/// Stacked columns over the range's time axis, one column per bucket: the
/// chart Dose levels and Classes over time share.
///
/// Columns, not a stacked area: counts per bucket are discrete, and a smooth
/// line between them would cross its own bands.
struct UsageStackedColumns: View {
    let slices: [UsageStackSlice]
    /// Bottom band first.
    let series: [UsageStackSeries]
    let weekly: Bool
    let axis: UsageTimeAxis
    /// The y axis reads as shares of each column.
    let showsPercentages: Bool
    /// The series drawn at full strength; `nil` draws them all so.
    var highlighted: Int?
    let summaryLabel: Text
    let summary: String

    /// The visible length a pinch set; `nil` is the axis frame's opening slice.
    @State private var zoom: TimeInterval?

    var body: some View {
        let frame = axis.frame
        Chart(slices) { slice in
            BarMark(
                x: .value("Date", slice.date, unit: weekly ? .weekOfYear : .day),
                y: .value(showsPercentages ? "Share" : "Entries", slice.value),
                stacking: .standard,
            )
            .foregroundStyle(by: .value("Series", slice.name))
            .opacity(highlighted == nil || highlighted == slice.series ? 1 : 0.18)
        }
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.style))
        .frame(height: 170)
        .chartXScale(domain: axis.domain)
        // Shares that sum a hair past 1 would round the axis up to 150%.
        .chartYScale(domain: .automatic(includesZero: true, dataType: Double.self) { domain in
            if showsPercentages { domain = [0, 1] }
        })
        .chartTimeZoom($zoom, in: frame)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel {
                    if showsPercentages, let fraction = value.as(Double.self) {
                        Text("\(Int(fraction * 100))%")
                            .font(.caption2)
                    } else {
                        Text(value.as(Double.self)?.formatted(.number.precision(.fractionLength(0))) ?? "")
                            .font(.caption2)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel(format: axis.tickFormat(visible: frame.visibleLength(zoom)))
                    .font(.caption2)
            }
        }
        .chartLegend(.hidden)
        .chartSummaryAccessibility(label: summaryLabel, value: Text(summary))
    }
}

/// The legend under a ``UsageStackedColumns`` chart. A tap on a series draws
/// it alone at full strength; a second tap lets it go.
struct UsageStackLegend: View {
    let series: [UsageStackSeries]
    /// Series id → the figure beside its name.
    let figures: [Int: String]
    /// Series id → what VoiceOver reads for it; its figure when absent.
    var spoken: [Int: String] = [:]
    @Binding var highlighted: Int?
    var swatchSize: CGFloat = 9

    var body: some View {
        FlowLayout(spacing: Spacing.md) {
            ForEach(series) { item in
                let isDimmed = highlighted != nil && highlighted != item.id
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        highlighted = highlighted == item.id ? nil : item.id
                    }
                } label: {
                    HStack(spacing: Spacing.xs) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(item.style)
                            .frame(width: swatchSize, height: swatchSize)
                        Text(item.name)
                            .font(.caption2)
                        if let figure = figures[item.id] {
                            Text(figure)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }
                    .opacity(isDimmed ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(item.name))
                .accessibilityValue(Text(spoken[item.id] ?? figures[item.id] ?? ""))
                .accessibilityAddTraits(highlighted == item.id ? [.isSelected] : [])
            }
        }
    }
}
