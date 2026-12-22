import SwiftUI

// The Usage charts that are a few hundred marks of one shape. Each is a single
// `Canvas`, so a 7×24 grid or a year of day marks is one node to lay out and
// one drawing pass, where a view per mark would be hundreds of each.

// MARK: - Histogram

/// One column of a ``UsageHistogram``.
struct UsageHistogramBar {
    let value: Double
    let color: Color
}

/// A label under a ``UsageHistogram``, at `position` columns from its leading edge.
struct UsageHistogramTick {
    let position: Double
    let label: String
}

/// Columns over a baseline with labels under it.
struct UsageHistogram: View {
    let bars: [UsageHistogramBar]
    let ticks: [UsageHistogramTick]
    var height: CGFloat = 110

    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            let plotHeight = size.height - labelHeight
            guard !bars.isEmpty, plotHeight > 0 else { return }
            let highest = max(bars.map(\.value).max() ?? 0, .leastNonzeroMagnitude)
            let slot = size.width / CGFloat(bars.count)
            let gap = min(3, slot * 0.2)
            for (index, bar) in bars.enumerated() where bar.value > 0 {
                let barHeight = max(2, plotHeight * CGFloat(bar.value / highest))
                let rect = CGRect(
                    x: CGFloat(index) * slot + gap / 2, y: plotHeight - barHeight,
                    width: max(1, slot - gap), height: barHeight,
                )
                context.fill(Path(roundedRect: rect, cornerRadius: min(3, rect.width / 2)), with: .color(bar.color))
            }
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: plotHeight + 0.5))
            baseline.addLine(to: CGPoint(x: size.width, y: plotHeight + 0.5))
            context.stroke(baseline, with: .color(Color.platformQuaternaryLabel), lineWidth: 1)
            for tick in ticks {
                let text = context.resolve(Text(tick.label).font(.caption2).foregroundStyle(Theme.secondaryLabel))
                let width = text.measure(in: size).width
                let x = min(max(CGFloat(tick.position) * slot, width / 2), size.width - width / 2)
                context.draw(text, at: CGPoint(x: x, y: plotHeight + 3), anchor: .top)
            }
        }
        .frame(height: height + labelHeight)
        .accessibilityHidden(true)
    }
}

// MARK: - Hour grid

/// A cell of a ``UsageHourGridChart``.
struct UsageGridCell: Hashable {
    let row: Int
    let hour: Int
}

/// Rows by the 24 hours of the journal clock, each cell tinted by its share of
/// the fullest. A tap picks a cell; a second tap on it lets it go.
struct UsageHourGridChart: View {
    /// `rows × 24` strengths, `0…1`, row-major.
    let strengths: [Double]
    let rows: Int
    let firstHour: Int
    let rowHeight: CGFloat
    let color: (Int) -> Color
    @Binding var selection: UsageGridCell?

    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 16

    private static let gap: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let cell = cellSize(in: size)
            for row in 0 ..< rows {
                for hour in 0 ..< 24 {
                    let strength = strengths[row * 24 + hour]
                    let rect = CGRect(
                        x: CGFloat(hour) * (cell.width + Self.gap), y: CGFloat(row) * (cell.height + Self.gap),
                        width: cell.width, height: cell.height,
                    )
                    let path = Path(roundedRect: rect, cornerRadius: 2)
                    if strength > 0 {
                        // A floor, so one entry in a busy journal still shows.
                        context.fill(path, with: .color(color(row).opacity(0.12 + 0.88 * strength)))
                    } else {
                        context.fill(path, with: .color(Color.platformTertiarySystemFill))
                    }
                    if selection == UsageGridCell(row: row, hour: hour) {
                        context.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.primary), lineWidth: 1.5)
                    }
                }
            }
            let labelY = CGFloat(rows) * (cell.height + Self.gap) + 2
            for hour in stride(from: 0, to: 24, by: 6) {
                let text = context.resolve(
                    Text(UsageFormat.hour(column: hour, firstHour: firstHour)).font(.caption2).foregroundStyle(Theme.secondaryLabel),
                )
                context.draw(text, at: CGPoint(x: CGFloat(hour) * (cell.width + Self.gap), y: labelY), anchor: .topLeading)
            }
        }
        .frame(height: CGFloat(rows) * (rowHeight + Self.gap) + labelHeight)
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { geometry in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let cell = cellSize(in: geometry.size)
                        let hour = Int(location.x / (cell.width + Self.gap))
                        let row = Int(location.y / (cell.height + Self.gap))
                        guard (0 ..< 24).contains(hour), (0 ..< rows).contains(row) else {
                            selection = nil
                            return
                        }
                        let tapped = UsageGridCell(row: row, hour: hour)
                        selection = selection == tapped ? nil : tapped
                    }
            }
        }
        .accessibilityHidden(true)
    }

    private func cellSize(in size: CGSize) -> CGSize {
        CGSize(width: (size.width - Self.gap * 23) / 24, height: rowHeight)
    }
}

// MARK: - Dot strip

/// Values as dots along one scaled line: every break between uses, every
/// reading of a change. `ring` is the hollow mark of a value still running,
/// `marker` the tick of the typical one, `origin` the faint line of zero.
struct UsageDotStrip: View {
    /// Positions along the line, `0…1`.
    let dots: [Double]
    var ring: Double?
    var marker: Double?
    var origin: Double?
    let color: Color
    var height: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            let radius: CGFloat = 3
            let span = size.width - radius * 2
            let middle = size.height / 2
            var track = Path()
            track.move(to: CGPoint(x: 0, y: middle))
            track.addLine(to: CGPoint(x: size.width, y: middle))
            context.stroke(track, with: .color(Color.platformTertiarySystemFill), lineWidth: 2)
            if let origin {
                let x = radius + span * CGFloat(min(max(origin, 0), 1))
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(Color.platformQuaternaryLabel), lineWidth: 1)
            }
            if let marker {
                let x = radius + span * CGFloat(min(max(marker, 0), 1))
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: 1))
                tick.addLine(to: CGPoint(x: x, y: size.height - 1))
                context.stroke(tick, with: .color(Theme.secondaryLabel), lineWidth: 1.5)
            }
            // Overlapping dots darken, so a pile of equal values reads as a pile.
            for dot in dots {
                let x = radius + span * CGFloat(min(max(dot, 0), 1))
                let rect = CGRect(x: x - radius, y: middle - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.55)))
            }
            if let ring {
                let x = radius + span * CGFloat(min(max(ring, 0), 1))
                let rect = CGRect(x: x - radius - 1.5, y: middle - radius - 1.5, width: radius * 2 + 3, height: radius * 2 + 3)
                context.fill(Path(ellipseIn: rect), with: .color(Color.platformSystemBackground))
                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 1.5)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Day strips

/// Stretches of days drawn along a range: one substance's row on the timeline.
struct UsageRunStrip: View {
    let runs: [ClosedRange<Int>]
    let dayCount: Int
    let color: Color
    var height: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            context.fill(
                Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2),
                with: .color(Color.platformTertiarySystemFill),
            )
            let dayWidth = size.width / CGFloat(max(dayCount, 1))
            for run in runs {
                let x = CGFloat(run.lowerBound) * dayWidth
                // At least a point and a half, so one day in a year is still a mark.
                let width = max(1.5, CGFloat(run.count) * dayWidth)
                let rect = CGRect(x: min(x, size.width - width), y: 0, width: width, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: min(2, width / 2)), with: .color(color))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The date labels under charts drawn across a range's journal days.
struct UsageDayAxis: View {
    let ticks: [UsageDayTick]
    let dayCount: Int
    /// Space the chart above keeps at its leading edge, for its own labels.
    var leadingInset: CGFloat = 0

    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let dayWidth = (size.width - leadingInset) / CGFloat(max(dayCount, 1))
            var lastEnd = -CGFloat.infinity
            for tick in ticks {
                let text = context.resolve(Text(tick.label).font(.caption2).foregroundStyle(Theme.secondaryLabel))
                let width = text.measure(in: size).width
                let x = min(leadingInset + CGFloat(tick.day) * dayWidth, size.width - width)
                // A label that would run into the one before it is left out.
                guard x >= lastEnd + 6 else { continue }
                context.draw(text, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                lastEnd = x + width
            }
        }
        .frame(height: labelHeight)
        .accessibilityHidden(true)
    }
}
