import Charts
import SwiftData
import SwiftUI

/// Insights → Receptor Load. The historic
/// counterpart to the "now"-only Tolerance tool: one card per mechanism class,
/// laid out like the Tolerance tool's, each tracing how hard that class's
/// receptors have been driven across the range, so drug holidays read as
/// troughs and sustained heavy use as a high plateau. Every card shares the
/// range's time axis and the 0–100% value axis.
///
/// The value is `ToleranceLoadTrails.loadTrail`'s relative load — each point measured
/// against the drive peak of its own surrounding weeks — so it reads as
/// "intensity relative to your recent baseline", not an absolute occupancy.
struct ReceptorLoadView: View {
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }

    /// Opens on a week: the curves rise and fall within a day, and a month of them
    /// in one card's width is a solid block.
    @State private var range: UsageTimeRange = .sevenDays
    @State private var series: [ReceptorLoadSeries] = []
    @State private var loaded = false
    /// The span the charts draw, ending now: the selected range, or from the first dose when the
    /// log is younger than the range.
    @State private var window = ModeledChartWindow(range: .sevenDays, firstDose: nil, now: .now)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                if allEntries.isEmpty {
                    empty(
                        "No Logged Entries",
                        "Add entries to see modeled receptor load.",
                    )
                } else if !loaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if series.isEmpty {
                    // The card keeps its range title, so the reader sees which span was searched.
                    UsageSectionCard(title: Text(range.windowName)) {
                        ContentUnavailableView(
                            "Nothing to Model",
                            systemImage: "chart.xyaxis.line",
                            description: Text("None of your logged substances in this range act on a modeled mechanism."),
                        )
                    }
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        // The heading names the span, the one thing the toolbar menu changes.
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(range.windowName)
                                .sectionHeader()
                            Text("Modeled load relative to your recent peak")
                                .captionSecondary()
                        }
                        .padding(.leading, Spacing.xs)
                        ForEach(series) { item in
                            ReceptorLoadCard(series: item, window: window)
                        }
                    }
                }
            }
            .padding()
            .padding(.bottom, 40)
        }
        .skinBackdrop()
        .toolbar {
            if !allEntries.isEmpty {
                ToolbarItem(placement: .platformTopBarTrailing) { rangeMenu }
            }
        }
        .task(id: token) { await load() }
    }

    private var token: Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(range)
        return hasher.finalize()
    }

    // MARK: - Load

    private func load() async {
        guard !allEntries.isEmpty else {
            series = []
            loaded = true
            return
        }
        await ToleranceStore.shared.recompute(from: allEntries)
        let classes = Set(ToleranceStore.shared.states.keys)

        let now = Date.now
        // The trails replay the last `defaultLookbackDays`, so an older log's "All" starts there.
        let window = ModeledChartWindow(
            range: range, firstDose: allEntries.last?.timestamp, now: now,
            reach: ToleranceReplay.defaultLookbackDays * 86_400,
        )

        let trails = await ToleranceLoadTrails.loadTrails(
            for: classes, from: allEntries, now: now,
            pastHorizon: window.length, step: window.receptorLoadStep,
        )
        // A newer range or log revision has started its own load; this one's result is stale.
        guard !Task.isCancelled else { return }
        var built: [ReceptorLoadSeries] = []
        for (receptorClass, trail) in trails {
            guard let peak = trail.map(\.load).max(), peak > 0.02 else { continue }
            let points = trail.enumerated().map { index, sample in
                ReceptorLoadSeries.Point(id: index, date: sample.date, load: sample.load)
            }
            built.append(ReceptorLoadSeries(
                id: receptorClass.rawValue,
                name: receptorClass.casualName,
                color: receptorClass.familyColor,
                peak: peak,
                points: points,
            ))
        }
        // Highest peak first; the class order breaks ties so the cards hold still between loads.
        series = built.sorted { $0.peak != $1.peak ? $0.peak > $1.peak : $0.id < $1.id }
        self.window = window
        loaded = true
    }

    // MARK: - Chrome

    /// The Usage screen's filter menu, holding only the time range here: each
    /// mechanism has its own card.
    private var rangeMenu: some View {
        InsightsFilterMenu(range: $range, selectedCount: 0, offersSubstances: false, showSubstances: {})
    }

    private func empty(_ title: LocalizedStringKey, _ description: LocalizedStringKey) -> some View {
        ContentUnavailableView(title, systemImage: "chart.xyaxis.line", description: Text(description))
            .padding(.top, 40)
    }
}

// MARK: - Data

struct ReceptorLoadSeries: Identifiable {
    struct Point: Identifiable {
        let id: Int
        let date: Date
        let load: Double
    }

    let id: String
    let name: LocalizedStringResource
    let color: Color
    let peak: Double
    let points: [Point]

    /// The load at the newest sample, which is now.
    var current: Double {
        points.last?.load ?? 0
    }
}

// MARK: - Card

/// One mechanism's card, in the Tolerance tool's pattern: the family dot and
/// name with the load now beside it, the chart, and the readout while a point
/// is picked.
private struct ReceptorLoadCard: View {
    let series: ReceptorLoadSeries
    let window: ModeledChartWindow

    @State private var selectedDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            ToleranceCardHeader(color: series.color, name: series.name, level: series.current)
            ReceptorLoadChart(series: series, selectedDate: $selectedDate, window: window)
            if let selectedDate {
                ReceptorLoadReadout(series: series, date: selectedDate, step: window.receptorLoadStep)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .themeCard()
        .onChange(of: window) { selectedDate = nil }
        #if DEBUG
            .task { selectedDate = ScreenshotTour.takeStagedSelection(.receptorLoad) ?? selectedDate }
        #endif
    }
}

// MARK: - Chart view

private struct ReceptorLoadChart: View {
    let series: ReceptorLoadSeries
    @Binding var selectedDate: Date?
    let window: ModeledChartWindow

    /// The visible length a pinch set; `nil` is the whole window.
    @State private var zoom: TimeInterval?

    /// The pinch zoom's range: the whole window on opening, down to a dozen
    /// samples and never under six hours.
    private var frame: ChartTimeFrame {
        ChartTimeFrame(domain: window.span, minimum: max(6 * 3_600, window.receptorLoadStep * 12))
    }

    var body: some View {
        let frame = self.frame
        let visible = frame.visibleLength(zoom)
        let axisFormat = window.axisFormat(visible: visible)
        Chart {
            ForEach(series.points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Load", point.load),
                )
                .foregroundStyle(series.color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
            if let selectedDate {
                RuleMark(x: .value("Selected", selectedDate))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.muted))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(height: 120)
        .chartXSelection(value: $selectedDate)
        .chartXScale(domain: window.span)
        .chartTimeZoom($zoom, in: frame)
        .chartYScale(domain: 0 ... 1)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 0.5, 1]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel {
                    if let fraction = value.as(Double.self) {
                        Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption2)
                    }
                }
            }
        }
        .chartXAxis {
            if let ticks = window.axisTicks(visible: visible) {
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
        .chartSummaryAccessibility(label: Text("Receptor Load"), value: Text(summary))
    }

    private var summary: String {
        let name = String(localized: series.name)
        let pct = series.current.formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "\(name) now at \(pct)")
    }
}

// MARK: - Scrub readout

private struct ReceptorLoadReadout: View {
    let series: ReceptorLoadSeries
    let date: Date
    /// The trails' sample spacing: a sample further than this from `date` belongs to another time.
    let step: TimeInterval

    var body: some View {
        let load = nearestPoint(in: series)?.load ?? 0
        let rows: [(series: ReceptorLoadSeries, load: Double)] = load > 0.005 ? [(series, load)] : []

        ChartScrubReadout(
            title: date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour()),
            items: rows, id: \.series.id,
            emptyText: Text("No modeled receptor load at this time"),
            name: { String(localized: $0.series.name) },
            value: { Text($0.load.formatted(.percent.precision(.fractionLength(0)))) },
        ) { row in
            Circle()
                .fill(row.series.color)
                .frame(width: 6, height: 6)
        }
    }

    private func nearestPoint(in item: ReceptorLoadSeries) -> ReceptorLoadSeries.Point? {
        let nearest = item.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= step else { return nil }
        return nearest
    }
}
