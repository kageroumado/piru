import SwiftUI

/// "What is the longest stretch of consecutive days?" Per substance, its
/// longest run of days in a row, and whether that run is the one still going.
struct UsageRunsSection: View {
    let rows: [UsageRunRow]
    let style: UsageSubstanceStyle
    let frame: UsageDayFrame

    @State private var isExpanded = false

    private static let collapsedRows = 6

    var body: some View {
        let longest = rows.map(\.longest).max() ?? 1
        UsageCollapsibleCard(title: "Days in a row", storageKey: "runs") {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                UsageBarList(items: rows.shown(expanded: isExpanded, collapsed: Self.collapsedRows).map { row in
                    UsageBarItem(
                        id: row.substanceIndex,
                        label: style.name(row.substanceIndex),
                        value: value(row),
                        fraction: Double(row.longest) / Double(longest),
                        color: style.color(row.substanceIndex),
                        showsDot: true,
                    )
                })
                if rows.count > Self.collapsedRows {
                    UsageShowAllButton(total: rows.count, isExpanded: $isExpanded)
                }
            }
        }
    }

    private func value(_ row: UsageRunRow) -> String {
        let days = UsageFormat.days(row.longest)
        if row.isRunning { return String(localized: "\(days) · running now") }
        let ended = frame.date(ofDay: row.longestEnd).formatted(.dateTime.month(.abbreviated).day())
        return String(localized: "\(days) · ended \(ended)")
    }
}
