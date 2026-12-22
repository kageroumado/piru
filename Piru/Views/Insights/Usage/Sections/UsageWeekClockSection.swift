import SwiftUI

/// "Which hours of which weekdays?" Seven rows of journal days by the 24 hours
/// of the journal clock, so a 2 AM dose sits at the end of the night it
/// belongs to. The figure after each row is that weekday's average, which is
/// what ranks the days: a 30-day range holds five of some weekdays and four
/// of others.
struct UsageWeekClockSection: View {
    let clock: UsageWeekClock
    let categories: [(categoryIndex: Int, count: Int)]
    /// The Entries/Common-doses lens, owned by the Usage toolbar filter.
    let metric: UsageRankMetric
    let coverage: UsageCommonDoseCoverage

    @State private var categoryFilter: Int?
    @State private var selection: UsageGridCell?

    private static let rowHeight: CGFloat = 18

    var body: some View {
        let grid = clock.grid(category: categoryFilter)
        let values = (0 ..< 7 * 24).map { value(grid, row: $0 / 24, hour: $0 % 24) }
        let highest = values.max() ?? 0
        let tint = categoryFilter.map { UsageAxes.category($0).color } ?? Theme.accent

        UsageSectionCard(title: "Hour by weekday") {
            if categories.count > 1 {
                UsageCategoryFilterBar(categories: categories, selection: $categoryFilter)
            }
            Text(readout(values))
                .captionSecondary()
                .monospacedDigit()
                .contentTransition(.numericText())
            HStack(alignment: .top, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(clock.rowWeekdays, id: \.self) { weekday in
                        Text(UsageFormat.weekday(weekday))
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryLabel)
                            .frame(height: Self.rowHeight)
                    }
                }
                .fixedSize()
                UsageHourGridChart(
                    strengths: values.map { highest > 0 ? $0 / highest : 0 },
                    rows: 7, firstHour: clock.firstHour, rowHeight: Self.rowHeight,
                    color: { _ in tint }, selection: $selection,
                )
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(0 ..< 7, id: \.self) { row in
                        Text(average(grid, row: row).formatted(.number.precision(.fractionLength(0 ... 1))))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .frame(height: Self.rowHeight)
                    }
                }
                .fixedSize()
            }
            .chartSummaryAccessibility(label: Text("Hour by weekday"), value: Text(summary(values)))
            UsageCaption(text: "Each row is a journal day. The figure after it is that weekday's average.")
            UsageCommonDoseCoverageNote(coverage: coverage)
        }
        .onChange(of: categoryFilter) { selection = nil }
    }

    private func value(_ grid: UsageHourGrid, row: Int, hour: Int) -> Double {
        metric == .commonDoses ? grid.common(row: row, hour: hour) : Double(grid.count(row: row, hour: hour))
    }

    /// The row's total over the times its weekday came around.
    private func average(_ grid: UsageHourGrid, row: Int) -> Double {
        let occurrences = clock.occurrences[row]
        guard occurrences > 0 else { return 0 }
        let total = metric == .commonDoses ? grid.rowCommon(row) : Double(grid.rowCount(row))
        return total / Double(occurrences)
    }

    private func amountText(_ value: Double) -> String {
        metric == .commonDoses
            ? String(localized: "\(value.formatted(.number.precision(.fractionLength(0 ... 1)))) common-dose units")
            : String(localized: "\(Int(value)) entries")
    }

    private func cellText(_ cell: UsageGridCell, values: [Double], wide: Bool = false) -> String {
        let weekday = UsageFormat.weekday(clock.rowWeekdays[cell.row], wide: wide)
        let hours = UsageFormat.hourSpan(column: cell.hour, firstHour: clock.firstHour)
        return "\(weekday) \(hours) · \(amountText(values[cell.row * 24 + cell.hour]))"
    }

    private func busiest(_ values: [Double]) -> UsageGridCell? {
        guard let index = values.indices.max(by: { values[$0] < values[$1] }), values[index] > 0 else { return nil }
        return UsageGridCell(row: index / 24, hour: index % 24)
    }

    private func readout(_ values: [Double]) -> String {
        if let selection { return cellText(selection, values: values) }
        guard let busiest = busiest(values) else { return String(localized: "No entries in this class") }
        return String(localized: "Busiest: \(cellText(busiest, values: values))")
    }

    private func summary(_ values: [Double]) -> String {
        guard let busiest = busiest(values) else { return String(localized: "No entries in this class") }
        return String(localized: "Busiest: \(cellText(busiest, values: values, wide: true))")
    }
}
