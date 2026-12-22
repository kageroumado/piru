import SwiftUI

/// How many entries carry each label of one kind: tags, meal states, places,
/// injection sites. One view for the four, since each is a name and a count.
struct UsageLabelSection: View {
    let title: LocalizedStringKey
    let storageKey: String
    let counts: UsageLabelCounts
    /// The table the counts' label indices point into.
    let labels: [String]
    /// The range's entries, for the share that carry a label.
    let entryCount: Int

    @State private var isExpanded = false

    private static let collapsedRows = 8

    var body: some View {
        let most = max(counts.items.first?.count ?? 1, 1)
        UsageCollapsibleCard(title: title, storageKey: storageKey) {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                UsageBarList(items: counts.items.shown(expanded: isExpanded, collapsed: Self.collapsedRows).map { item in
                    UsageBarItem(
                        id: item.labelIndex,
                        label: labels.indices.contains(item.labelIndex) ? labels[item.labelIndex] : "—",
                        value: "\(item.count)",
                        fraction: Double(item.count) / Double(most),
                        color: Theme.accent,
                        spoken: String(localized: "\(item.count) entries"),
                    )
                })
                if counts.items.count > Self.collapsedRows {
                    UsageShowAllButton(total: counts.items.count, isExpanded: $isExpanded)
                }
                Text("Based on \(counts.labeled) of \(entryCount) entries")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}
