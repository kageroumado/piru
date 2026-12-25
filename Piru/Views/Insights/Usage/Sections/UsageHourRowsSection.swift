import SwiftUI

/// "At what hours is each substance logged?" A row per substance over the 24
/// hours of the journal clock, each tinted against its own fullest hour, so a
/// substance logged ten times shows its shape beside one logged a thousand.
struct UsageHourRowsSection: View {
    let hours: UsageHourRows
    let style: UsageSubstanceStyle

    @State private var isExpanded = false
    @State private var selection: UsageGridCell?

    private static let rowHeight: CGFloat = 16
    private static let collapsedRows = 6

    var body: some View {
        let rows = hours.rows.shown(expanded: isExpanded, collapsed: Self.collapsedRows)
        UsageCollapsibleCard(title: "Hours by substance", storageKey: "hourRows") {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        ForEach(rows) { row in
                            Text(style.name(row.substanceIndex))
                                .font(.caption)
                                .lineLimit(1)
                                .frame(height: Self.rowHeight)
                        }
                    }
                    .frame(maxWidth: 104, alignment: .leading)
                    UsageHourGridChart(
                        strengths: rows.flatMap { row in
                            let highest = Double(row.counts.max() ?? 0)
                            return row.counts.map { highest > 0 ? Double($0) / highest : 0 }
                        },
                        rows: rows.count, firstHour: hours.firstHour, rowHeight: Self.rowHeight,
                        color: { style.color(rows[$0].substanceIndex) }, selection: $selection,
                    )
                }
                .chartSummaryAccessibility(label: Text("Hours by substance"), value: Text(summary(rows)))
                // Under the grid, so picking a cell never moves the cell.
                if let readout = readout(rows) {
                    Text(readout)
                        .captionSecondary()
                        .monospacedDigit()
                }
                if hours.rows.count > Self.collapsedRows {
                    UsageShowAllButton(total: hours.rows.count, isExpanded: $isExpanded)
                }
            }
        }
        .onChange(of: isExpanded) { selection = nil }
    }

    /// The picked cell in words.
    private func readout(_ rows: [UsageHourRow]) -> String? {
        guard let selection, rows.indices.contains(selection.row) else { return nil }
        let row = rows[selection.row]
        let span = UsageFormat.hourSpan(column: selection.hour, firstHour: hours.firstHour)
        return "\(style.name(row.substanceIndex)) · \(span) · \(String(localized: "\(row.counts[selection.hour]) entries"))"
    }

    private func summary(_ rows: [UsageHourRow]) -> String {
        rows.prefix(4).map { row in
            String(localized: "\(style.name(row.substanceIndex)) mostly around \(UsageFormat.hour(column: row.peakHour, firstHour: hours.firstHour))")
        }
        .joined(separator: ", ")
    }
}
