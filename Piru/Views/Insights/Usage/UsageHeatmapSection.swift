import Charts
import SwiftUI

/// §2 — "when do I tend to use?" A GitHub-style contribution grid (columns are
/// weeks, rows are weekdays) over an hour-of-day histogram.
///
/// The grid is a grid, not a chart, so it is drawn with rectangles rather than
/// Swift Charts; the histogram underneath is a real chart with 24 bins.
struct UsageHeatmapSection: View {
    let heatmap: UsageHeatmap
    let hours: UsageHourProfile
    let categories: [(categoryIndex: Int, count: Int)]
    /// The Entries/Common-doses lens, owned globally by the Usage toolbar filter.
    let metric: UsageRankMetric
    /// The selected range, which the hour histogram covers. The grid covers
    /// every logged day and draws the range's days at full strength.
    let range: UsageTimeRange
    let coverage: UsageCommonDoseCoverage
    /// Category index → entries with a common dose, for the note under a pill.
    let commonDoseEntriesByCategory: [Int: Int]

    @State private var categoryFilter: Int?
    @State private var selectedDay: Date?

    private var accent: Color {
        categoryFilter.map { UsageAxes.category($0).color } ?? Theme.accent
    }

    var body: some View {
        // The weeks the journal spans; the columns padding a short journal
        // out to the card's width hold no history and are not counted. The
        // key has no singular form, so a one-week journal shows the bare title.
        UsageSectionCard(title: heatmap.weekStarts.count > 1 ? "Activity · \(heatmap.weekStarts.count) weeks" : "Activity") {
            if offersFilters {
                UsageCategoryFilterBar(categories: filterCategories, selection: $categoryFilter)
            }

            UsageHeatmapGrid(
                heatmap: heatmap,
                categoryFilter: categoryFilter,
                metric: metric,
                accent: accent,
                selectedDay: $selectedDay,
            )

            UsageHourHistogram(
                bins: activeBins,
                metric: metric,
                accent: accent,
                selectedDay: selectedDay,
                range: range,
                onClearDay: { selectedDay = nil },
            )

            UsageCommonDoseCoverageNote(coverage: activeCoverage)
        }
        .onChange(of: heatmap.weekStarts.first) { selectedDay = nil }
        .onChange(of: metric) {
            if let categoryFilter, !filterCategories.contains(where: { $0.categoryIndex == categoryFilter }) {
                self.categoryFilter = nil
            }
        }
        .onChange(of: categoryFilter) {
            // The grid can't select a day the new pill has nothing on, so the
            // hour chart doesn't narrow to it either.
            if let selectedDay, hours.byDay[selectedDay]?.bins(category: categoryFilter).contains(where: { $0 > 0 }) != true {
                self.selectedDay = nil
            }
        }
    }

    /// The coverage of what the charts draw: under a pill, that class's entries.
    private var activeCoverage: UsageCommonDoseCoverage {
        guard let categoryFilter, let pill = categories.first(where: { $0.categoryIndex == categoryFilter }) else {
            return coverage
        }
        return UsageCommonDoseCoverage(
            metric: coverage.metric, covered: commonDoseEntriesByCategory[categoryFilter] ?? 0, total: pill.count,
        )
    }

    /// The categories offered as filters in the active metric. Under common doses
    /// a category whose doses have no common dose (a prescription class shipped
    /// without a dose ladder, such as endocrine) weighs nothing, and its filter
    /// would draw an empty grid and histogram, so it is left out of that lens,
    /// unless All leaves the class out too: then its pill is the only place its
    /// days show, and the note under it says why the histogram is empty.
    private var filterCategories: [(categoryIndex: Int, count: Int)] {
        guard metric == .commonDoses else { return categories }
        return categories.filter {
            isLeftOut($0.categoryIndex) || hours.all.commonBins(category: $0.categoryIndex).contains { $0 > 0 }
        }
    }

    /// A lone pill would draw All over again, unless its class is one All
    /// leaves out: then the pill is the only way to see those entries.
    private var offersFilters: Bool {
        filterCategories.count > 1 || filterCategories.contains { isLeftOut($0.categoryIndex) }
    }

    private func isLeftOut(_ category: Int) -> Bool {
        heatmap.leftOutMaxCount[category] != nil
    }

    /// The histogram's data in the active metric: the selected day's hours if a
    /// cell is tapped, else the whole range — either way narrowed by the filter.
    private var activeBins: [Double] {
        let source = selectedDay.flatMap { hours.byDay[$0] } ?? hours.all
        return metric == .commonDoses
            ? source.commonBins(category: categoryFilter)
            : source.bins(category: categoryFilter).map(Double.init)
    }
}

// MARK: - The grid

/// The contribution grid itself: one column per week, seven rows per column.
///
/// GitHub-style: the grid **fills the card width**. A short history (a few weeks
/// of data) is padded on the left with earlier week columns so the block spans
/// the card instead of floating in the top-left; a long one sizes its cells so
/// whole columns fill the viewport and scrolls, anchored to the most recent
/// week. Every past day is a square — colored by intensity when something was
/// logged, gray when nothing was — so an empty stretch reads as a real quiet
/// run, not a hole. Days outside the selected range, and the padding before
/// the journal began, draw faded. Only future days (the rest of the current
/// week) stay blank.
private struct UsageHeatmapGrid: View {
    let heatmap: UsageHeatmap
    let categoryFilter: Int?
    let metric: UsageRankMetric
    let accent: Color
    @Binding var selectedDay: Date?

    /// Width of the whole grid area (card content width). Measured on the outer
    /// container — not the ScrollView, whose width feeds back through its content.
    @State private var containerWidth: CGFloat = 0

    private let cellSpacing: CGFloat = 3
    /// The cell edge a filled grid aims for; the actual size stretches a little
    /// past this to divide the width evenly, and holds here when scrolling.
    private let baseCell: CGFloat = 15
    /// Width of the leading weekday-label sidebar — wide enough for a three-letter
    /// abbreviation ("Wed") rather than an ambiguous single letter.
    private let labelWidth: CGFloat = 30
    /// How strongly a day outside the selected range draws.
    private static let outsideRangeOpacity = 0.4

    var body: some View {
        let layout = layout(for: containerWidth)
        // The weekday labels are a *fixed* sidebar, outside the ScrollView: the
        // grid opens scrolled to the most recent week, and labels riding inside
        // the scroll content would scroll off the leading edge with it. The grid
        // always fills or overflows the remaining width, so the sidebar never
        // floats next to a narrower grid.
        HStack(alignment: .top, spacing: cellSpacing) {
            weekdayLabels(cellSize: layout.cell)
                .frame(width: labelWidth)
            ScrollView(.horizontal) {
                ScrollViewReader { proxy in
                    HStack(alignment: .top, spacing: cellSpacing) {
                        ForEach(Array(layout.weekStarts.enumerated()), id: \.offset) { column, weekStart in
                            VStack(spacing: cellSpacing) {
                                monthLabel(weekStarts: layout.weekStarts, column: column, weekStart: weekStart, cellSize: layout.cell)
                                ForEach(0 ..< 7, id: \.self) { row in
                                    cell(weekStart: weekStart, row: row, layout: layout)
                                }
                            }
                            .id(column)
                        }
                    }
                    .padding(.vertical, 1)
                    .onAppear {
                        // A year of columns opens on the most recent week; a range
                        // that already fills the width doesn't move.
                        proxy.scrollTo(layout.weekStarts.count - 1, anchor: .trailing)
                    }
                }
            }
            // Pin the scroll viewport to the exact remaining width. Without it the
            // ScrollView's width is inferred from its (wide) content, which pushed
            // the grid past the card and floated the sidebar inward.
            .frame(width: max(0, containerWidth - labelWidth - cellSpacing))
            .scrollBounceBehavior(.basedOnSize)
            // A history wider than the card opens on its newest weeks; the
            // indicator's flash says there is more to the left.
            .scrollIndicatorsFlash(onAppear: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            containerWidth = width
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Activity heatmap"))
        .accessibilityHint(Text("Days with entries are listed one by one. Select a day to filter the hour chart below."))
    }

    // MARK: Layout

    /// The columns to draw and the cell size, resolved against the available
    /// width. Short histories gain leading gray weeks and a slightly larger cell
    /// to fill the card; long ones stretch ``baseCell`` so a whole number of
    /// columns fills the viewport, and scroll.
    private struct GridLayout {
        let weekStarts: [Date]
        let cell: CGFloat
        /// Session-day start → its cell, for an O(1) lookup from any drawn day.
        let cellByDate: [Date: UsageHeatmapCell]
        /// The most recent day inside the selected range — days past it are the
        /// future and stay blank rather than gray.
        let lastInRange: Date
    }

    private func layout(for width: CGFloat) -> GridLayout {
        let cellByDate = heatmap.cellByDate
        let lastInRange = heatmap.lastInRange
        let actual = heatmap.weekStarts

        // Before the first geometry pass, draw the range's own weeks at the base
        // size; the measured pass immediately refines it. `width` is the whole
        // grid area; the fixed sidebar and its gutter come off the top.
        guard width > labelWidth + baseCell, !actual.isEmpty else {
            return GridLayout(weekStarts: actual, cell: baseCell, cellByDate: cellByDate, lastInRange: lastInRange)
        }

        let available = width - labelWidth - cellSpacing
        let fit = max(1, Int((available + cellSpacing) / (baseCell + cellSpacing)))
        // Sized so `fit` whole columns fill the viewport: scrolled to the
        // newest week, the leading edge falls between two columns rather than
        // through one.
        let fitted = (available - CGFloat(fit - 1) * cellSpacing) / CGFloat(fit)
        guard actual.count < fit, let first = actual.first else {
            return GridLayout(weekStarts: actual, cell: fitted, cellByDate: cellByDate, lastInRange: lastInRange)
        }

        // Pad on the left with empty earlier weeks to reach the fill count, and
        // divide the width evenly so the block spans the card exactly.
        let calendar = Calendar.current
        let padded = stride(from: fit - actual.count, through: 1, by: -1)
            .compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: first) }
        return GridLayout(weekStarts: padded + actual, cell: fitted, cellByDate: cellByDate, lastInRange: lastInRange)
    }

    // MARK: Cells

    private func cell(weekStart: Date, row: Int, layout: GridLayout) -> some View {
        let day = dayDate(weekStart: weekStart, row: row)
        let cellData = layout.cellByDate[day]
        let value = displayValue(cellData)
        let isLogged = entryCount(cellData) > 0
        // The hour chart below covers the selected range, so only a logged
        // day inside it can narrow the chart.
        let isSelectable = isLogged && cellData?.inWindow == true
        let isFuture = day > layout.lastInRange
        let isSelected = cellData.map { selectedDay == $0.date && isSelectable } ?? false
        return RoundedRectangle(cornerRadius: Theme.CornerRadius.tiny)
            .fill(fill(value: value, isLogged: isLogged, isFuture: isFuture))
            .opacity(cellData?.inWindow == true ? 1 : Self.outsideRangeOpacity)
            .frame(width: layout.cell, height: layout.cell)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.CornerRadius.tiny)
                        .stroke(Color.primary, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard let cellData, isSelectable else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedDay = selectedDay == cellData.date ? nil : cellData.date
                }
            }
            .accessibilityHidden(!isSelectable)
            .accessibilityLabel(cellData.map { Text($0.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) } ?? Text(""))
            .accessibilityValue(Text(valueLabel(cellData)))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The active metric's spoken value for a cell.
    private func valueLabel(_ cell: UsageHeatmapCell?) -> String {
        switch metric {
        case .entries:
            return String(localized: "\(entryCount(cell)) entries")
        case .commonDoses:
            let v = displayValue(cell).formatted(.number.precision(.fractionLength(0 ... 1)))
            return String(localized: "\(v) common-dose units")
        }
    }

    /// The session-day start a `(weekStart, row)` cell stands for. Noon before
    /// the day-start conversion so adding days never lands on a DST-skipped hour —
    /// the same construction the aggregation used to build the cells.
    private func dayDate(weekStart: Date, row: Int) -> Date {
        let calendar = Calendar.current
        let noon = calendar.date(byAdding: .day, value: row, to: weekStart)?
            .addingTimeInterval(12 * 3_600) ?? weekStart
        return calendar.sessionDayStart(for: noon)
    }

    private func weekdayLabels(cellSize: CGFloat) -> some View {
        // Short names ("Sun", "Tue") rather than single letters, which repeat —
        // "S T T S" reads the same for Sunday/Saturday and Tuesday/Thursday.
        let symbols = Calendar.current.shortStandaloneWeekdaySymbols
        return VStack(spacing: cellSpacing) {
            // Matches the month-label row atop each column so the letters line up
            // with their rows.
            Color.clear.frame(height: 11)
            ForEach(Array(heatmap.rowWeekdays.enumerated()), id: \.offset) { row, weekday in
                Group {
                    // Every other row, so the labels don't crowd the cell stack;
                    // the gaps between named rows are unambiguous once the names
                    // are spelled out.
                    if row.isMultiple(of: 2), symbols.indices.contains(weekday - 1) {
                        Text(symbols[weekday - 1])
                            .font(.chartAnnotation)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: labelWidth, height: cellSize, alignment: .leading)
            }
        }
        .padding(.vertical, 1)
        .accessibilityHidden(true)
    }

    /// A month abbreviation above the first column that starts a new month.
    private func monthLabel(weekStarts: [Date], column: Int, weekStart: Date, cellSize: CGFloat) -> some View {
        let calendar = Calendar.current
        let previous = column > 0 ? weekStarts[column - 1] : nil
        let isNewMonth = previous.map {
            calendar.component(.month, from: $0) != calendar.component(.month, from: weekStart)
        } ?? true
        return Text(isNewMonth ? weekStart.formatted(.dateTime.month(.abbreviated)) : "")
            .font(.system(size: 8))
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize()
            .frame(width: cellSize, height: 11, alignment: .leading)
            .accessibilityHidden(true)
    }

    /// The active metric's value for the cell — narrowed to the filtered
    /// category when one is active. `nil` (a padded, out-of-range day) reads as
    /// zero, as does a day with entries but no common-dose data in common mode.
    private func displayValue(_ cell: UsageHeatmapCell?) -> Double {
        guard let cell, cell.inRange else { return 0 }
        switch metric {
        case .entries:
            return Double(categoryFilter.map { cell.byCategory[$0] ?? 0 } ?? cell.total)
        case .commonDoses:
            return categoryFilter.map { cell.byCategoryCommon[$0] ?? 0 } ?? cell.commonTotal
        }
    }

    /// Entries logged on the cell's day, narrowed to the filtered category:
    /// what decides whether the day is gray, whatever the lens weighs.
    private func entryCount(_ cell: UsageHeatmapCell?) -> Int {
        guard let cell, cell.inRange else { return 0 }
        return categoryFilter.map { cell.byCategory[$0] ?? 0 } ?? cell.total
    }

    private func fill(value: Double, isLogged: Bool, isFuture: Bool) -> Color {
        // Future days (the rest of the current week) haven't happened — blank,
        // not gray. Every past day is a square: gray when empty, so a quiet run
        // reads as a real absence rather than a gap in the grid. Gray means
        // nothing was logged: a day whose entries have no common dose takes
        // the lightest step of the ramp under that lens.
        if isFuture { return .clear }
        guard isLogged else { return Color.platformTertiarySystemFill }
        // A left-out class's pill has a ramp of its own; All and the counted
        // classes share theirs.
        let peak = metric == .commonDoses
            ? categoryFilter.flatMap { heatmap.leftOutMaxCommon[$0] } ?? heatmap.maxCommon
            : Double(categoryFilter.flatMap { heatmap.leftOutMaxCount[$0] } ?? heatmap.maxCount)
        let fraction = min(1, value / max(peak, 0.0001))
        return accent.opacity(0.28 + 0.72 * fraction)
    }
}

// MARK: - Hour histogram

/// Twenty-four bins across the clock.
private struct UsageHourHistogram: View {
    let bins: [Double]
    let metric: UsageRankMetric
    let accent: Color
    let selectedDay: Date?
    let range: UsageTimeRange
    let onClearDay: () -> Void

    private struct Bin: Identifiable {
        let hour: Int
        let value: Double
        var id: Int {
            hour
        }

        /// The plotted x. `Double`, not `Int`: the axis domain below is a
        /// `ClosedRange<Double>`, and mixing the two silently produces a chart
        /// with axes and no marks.
        var x: Double {
            Double(hour)
        }
    }

    var body: some View {
        let items = bins.enumerated().map { Bin(hour: $0.offset, value: $0.element) }
        let total = bins.reduce(0, +)

        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text("Hour of day")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                if let selectedDay {
                    Button {
                        onClearDay()
                    } label: {
                        HStack(spacing: 3) {
                            Text(selectedDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    }
                    .accessibilityLabel(Text("Clear selected day"))
                } else {
                    Text(range.windowName)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }

            Chart(items) { bin in
                BarMark(
                    x: .value("Hour", bin.x),
                    y: .value("Amount", bin.value),
                    // `.fixed`, not `.ratio`: the x-axis here is continuous
                    // (hours 0–23 as numbers, so the axis can label 0/6/12/18),
                    // and a ratio width has no step to be a ratio *of* — it
                    // resolves to zero and the chart draws axes with no bars.
                    width: .fixed(8),
                )
                .foregroundStyle(accent)
                .cornerRadius(2)
            }
            .frame(height: 110)
            .chartXScale(domain: -0.5 ... 23.5)
            .chartXAxis {
                AxisMarks(values: [0.0, 6.0, 12.0, 18.0]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                    AxisValueLabel {
                        if let hour = value.as(Double.self) {
                            Text(hourLabel(Int(hour)))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel()
                        .font(.caption2)
                }
            }
            .chartSummaryAccessibility(
                label: Text("Entries by hour of day"),
                value: Text(summary(total: total)),
            )
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let components = DateComponents(hour: hour)
        guard let date = Calendar.current.date(from: components) else { return "\(hour)" }
        return date.formatted(JournalClockFormat.hourStyle)
    }

    private func summary(total: Double) -> String {
        guard total > 0, let peak = bins.indices.max(by: { bins[$0] < bins[$1] }) else {
            return String(localized: "No entries in this window")
        }
        switch metric {
        case .entries:
            return String(localized: "\(Int(total)) entries, busiest around \(hourLabel(peak))")
        case .commonDoses:
            let t = total.formatted(.number.precision(.fractionLength(0 ... 1)))
            return String(localized: "\(t) common-dose units, busiest around \(hourLabel(peak))")
        }
    }
}
