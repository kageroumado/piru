import Charts
import SwiftData
import SwiftUI

// The "in your body over time" chart and its scrub readout: one lane per
// substance tracing its estimated in-body amount across a range, each
// normalized to its own peak, with the readout restoring the real amount in the
// substance's own unit. Rendered by ``InYourBodyView``'s chart section.

// MARK: - Chart

struct BodyLoadChart: View {
    let series: [BodyLoadTrail.Series]
    /// Each substance's dash and symbol, by display name; drawn only under
    /// Differentiate Without Color.
    let markers: [String: ChartSeriesMarker]
    let dates: [Date]
    /// Where a drag across the chart puts the picked instant. The body hands the chart
    /// its binding and reads nothing from it: the rule and the readout do.
    let scrub: BodyLoadScrub

    /// The visible length a pinch set; `nil` is ``frame``'s opening slice.
    @State private var zoom: TimeInterval?

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    /// Below this share of its peak a curve runs along its lane's floor, so no
    /// symbol goes there.
    private static let symbolFloor = 0.15
    /// How much of its lane a curve at its own peak fills; the rest is the gap
    /// above it, so neighboring peaks never touch.
    private static let laneFill = 0.8
    private static let laneHeight: CGFloat = 34
    private static let axisHeight: CGFloat = 24

    private func marker(_ item: BodyLoadTrail.Series) -> ChartSeriesMarker {
        markers[item.displayName] ?? ChartSeriesMarker(index: 0)
    }

    /// One lane per substance, in trail order (most logged first, at the top).
    /// A substance drawn in two unit families shares its lane.
    private var laneNames: [String] {
        var seen: Set<String> = []
        return series.map(\.displayName).filter { seen.insert($0).inserted }
    }

    /// Each lane's floor on the y scale, the top lane highest.
    private var laneFloors: [String: Double] {
        let names = laneNames
        return Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, Double(names.count - 1 - $0)) })
    }

    private func symbolPoints(_ item: BodyLoadTrail.Series) -> [BodyLoadTrail.Point] {
        guard differentiate else { return [] }
        let indices = ChartSeriesMarker.symbolIndices(
            dates: item.points.map(\.date),
            values: item.points.map(\.fraction),
            window: frame.opening,
            floor: Self.symbolFloor,
        )
        return indices.map { item.points[$0] }
    }

    /// The sampled span, which the axis draws edge to edge.
    private var domain: ClosedRange<Date> {
        guard let first = dates.first, let last = dates.last, last > first else { return DebugClock.now ... DebugClock.now }
        return first ... last
    }

    /// The pinch zoom's range: the most recent quarter on opening, down to a dozen
    /// samples and never under half a day.
    private var frame: ChartTimeFrame {
        let length = domain.upperBound.timeIntervalSince(domain.lowerBound)
        let step = length / Double(max(dates.count - 1, 1))
        return ChartTimeFrame(domain: domain, opening: usageChartWindowSeconds, minimum: max(12 * 3_600, step * 12))
    }

    /// How much of ``domain`` is on screen at the pinch's zoom.
    private var visibleLength: TimeInterval {
        frame.visibleLength(zoom)
    }

    private var axisFormat: Date.FormatStyle {
        ModeledChartWindow.axisFormat(for: domain, visible: visibleLength)
    }

    var body: some View {
        let floors = laneFloors
        let names = laneNames
        Chart {
            ForEach(series) { item in
                let floor = floors[item.displayName] ?? 0
                ForEach(item.points) { point in
                    AreaMark(
                        x: .value("Date", point.date),
                        yStart: .value("Lane", floor),
                        yEnd: .value("Body load", floor + point.fraction * Self.laneFill),
                        series: .value("Substance", item.id),
                    )
                    .foregroundStyle(item.color.opacity(0.3))
                    .interpolationMethod(.linear)
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("Body load", floor + point.fraction * Self.laneFill),
                        series: .value("Substance", item.id),
                    )
                    .foregroundStyle(item.color)
                    .lineStyle(marker(item).stroke(lineWidth: 1.5, differentiate: differentiate))
                    .interpolationMethod(.linear)
                }
                ForEach(symbolPoints(item)) { point in
                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("Body load", floor + point.fraction * Self.laneFill),
                    )
                    .foregroundStyle(item.color)
                    .symbol(marker(item).chartSymbol)
                    .symbolSize(40)
                }
            }
            RuleMark(x: .value("Now", DebugClock.now))
                .foregroundStyle(Theme.accent.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .frame(height: CGFloat(names.count) * Self.laneHeight + Self.axisHeight)
        .chartXSelection(value: scrub.selection)
        .chartXScale(domain: domain)
        .chartTimeZoom($zoom, in: frame)
        .chartYScale(domain: 0 ... Double(max(names.count, 1)))
        .chartYAxis {
            // A floor line under each lane, and the lane's name at its middle. The
            // names sit on the axis, which stays put while the range scrolls.
            AxisMarks(values: Array(floors.values)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
            }
            AxisMarks(position: .leading, values: names.compactMap { floors[$0].map { $0 + 0.5 } }) { value in
                AxisValueLabel {
                    if let position = value.as(Double.self),
                       let name = names.first(where: { floors[$0].map { $0 + 0.5 } == position }) {
                        Text(name)
                            .font(.caption2)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 88, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxis {
            if let ticks = ModeledChartWindow.hourTicks(in: domain, visible: visibleLength) {
                AxisMarks(values: ticks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(verbatim: date.formatted(axisFormat)).font(.caption2)
                        }
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(verbatim: date.formatted(axisFormat)).font(.caption2)
                        }
                    }
                }
            }
        }
        .chartSummaryAccessibility(label: Text("Modeled levels over time"), value: Text(summary))
        #if !os(Android)
            .chartOverlay { proxy in BodyLoadScrubRule(scrub: scrub, proxy: proxy) }
        #endif
    }

    private var summary: String {
        guard !series.isEmpty else { return String(localized: "No data") }
        let parts = series.prefix(4).map { item -> String in
            let current = item.points.last?.amount ?? 0
            return String(localized: "\(item.displayName) now at \(current.doseFormatted) \(item.unit.unitDisplay(for: current))")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Scrub

/// The instant picked by scrubbing ``BodyLoadChart``. The rule over the plot and the
/// readout under the chart observe ``date``, so a drag re-evaluates those two views
/// and the chart keeps the marks it has.
@Observable @MainActor
final class BodyLoadScrub {
    private(set) var date: Date?
    /// ``date`` again, outside observation, for ``selection``'s getter.
    @ObservationIgnored private var picked: Date?

    func pick(_ instant: Date?) {
        guard instant != picked else { return }
        picked = instant
        date = instant
    }

    /// The binding `chartXSelection` writes through. Its getter runs as the binding is
    /// made, inside the chart's body, so it reads the copy outside observation: that
    /// body builds every mark and must take no dependency on the pick.
    var selection: Binding<Date?> {
        Binding(get: { self.picked }, set: { self.pick($0) })
    }
}

#if !os(Android)
    /// The dashed rule at the picked instant, drawn over the plot where the chart's own
    /// rule marks sit: full height, and only while the instant is inside the visible
    /// part of a scrolled plot.
    private struct BodyLoadScrubRule: View {
        let scrub: BodyLoadScrub
        let proxy: ChartProxy

        var body: some View {
            if let date = scrub.date {
                GeometryReader { geometry in
                    if let position = proxy.position(forX: date),
                       let plot = proxy.plotFrame.map({ geometry[$0] }),
                       let visible = proxy.plotContainerFrame.map({ geometry[$0] }) {
                        let x = plot.minX + position
                        if x >= visible.minX, x <= visible.maxX {
                            Path { path in
                                path.move(to: CGPoint(x: x, y: visible.minY))
                                path.addLine(to: CGPoint(x: x, y: visible.maxY))
                            }
                            .stroke(
                                Theme.secondaryLabel.opacity(Theme.Opacity.muted),
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3]),
                            )
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
#endif

// MARK: - Scrub readout

/// ``BodyLoadReadout`` for the instant ``BodyLoadScrub`` holds, and nothing while it
/// holds none.
struct BodyLoadScrubReadout: View {
    let series: [BodyLoadTrail.Series]
    let markers: [String: ChartSeriesMarker]
    let scrub: BodyLoadScrub

    var body: some View {
        if let date = scrub.date {
            BodyLoadReadout(series: series, markers: markers, date: date)
        }
    }
}

/// The tooltip for `chartXSelection`: the estimated real amount of each substance
/// in the body at the scrubbed instant — restoring the magnitude the normalized
/// lanes drop.
struct BodyLoadReadout: View {
    let series: [BodyLoadTrail.Series]
    let markers: [String: ChartSeriesMarker]
    let date: Date

    /// Below this share of its own peak in the range a substance is left out of
    /// the readout: a trace that small prints as "0 mg".
    static let traceShare = 0.005

    /// The substances in the body at `date`, most first, each above
    /// ``traceShare`` of its peak.
    static func rows(_ series: [BodyLoadTrail.Series], at date: Date) -> [(series: BodyLoadTrail.Series, amount: Double)] {
        series.compactMap { item -> (series: BodyLoadTrail.Series, amount: Double)? in
            let point = item.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            guard let point, point.amount > item.peak * traceShare else { return nil }
            return (item, point.amount)
        }
        .sorted { $0.amount > $1.amount }
    }

    var body: some View {
        let rows = Self.rows(series, at: date)

        ChartScrubReadout(
            title: date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour()),
            items: rows, id: \.series.id,
            emptyText: Text("Nothing in your body at this time"),
            name: { $0.series.displayName },
            value: { Text("\($0.amount.doseFormatted) \($0.series.unit)") },
        ) { row in
            ChartSeriesKey(
                color: row.series.color,
                marker: markers[row.series.displayName] ?? ChartSeriesMarker(index: 0),
                size: .compact,
            )
        }
    }
}
