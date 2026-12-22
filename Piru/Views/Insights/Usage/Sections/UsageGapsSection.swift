import SwiftUI

/// "How long between uses, and how long has it been?" Every break between two
/// days of use is a dot on a scale of days, with a tick at the typical one and
/// a ring for the break running now. The scale is logarithmic: a daily med's
/// one-day gaps and a twice-a-year substance's six-month ones share a line.
struct UsageGapsSection: View {
    let rows: [UsageGapRow]
    let style: UsageSubstanceStyle

    @State private var isExpanded = false

    private static let collapsedRows = 6

    var body: some View {
        let shown = rows.shown(expanded: isExpanded, collapsed: Self.collapsedRows)
        // One scale for the rows on screen, at least a week long.
        let longest = max(7, shown.map { max($0.longestGap, $0.sinceLast) }.max() ?? 7)

        UsageSectionCard(title: "Time between") {
            VStack(spacing: Spacing.xl) {
                ForEach(shown) { row in
                    UsageGapRowView(row: row, longest: longest, name: style.name(row.substanceIndex), color: style.color(row.substanceIndex))
                }
                HStack {
                    Text(UsageFormat.days(1))
                    Spacer()
                    Text(UsageFormat.days(longest))
                }
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            }
            UsageCaption(text: "Each dot is a break between two days of use. The ring is the break running now.")
            if rows.count > Self.collapsedRows {
                UsageShowAllButton(total: rows.count, isExpanded: $isExpanded)
            }
        }
    }
}

private struct UsageGapRowView: View {
    let row: UsageGapRow
    /// The scale's far end, in days.
    let longest: Int
    let name: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                LegendDot(color: color)
                Text(name)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            HStack {
                Text(typical)
                Spacer(minLength: Spacing.md)
                if row.sinceLast > 0 {
                    Text("Last logged \(UsageFormat.days(row.sinceLast)) ago")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryLabel)
            .monospacedDigit()
            UsageDotStrip(
                dots: row.gaps.map(position),
                ring: row.sinceLast > 0 ? position(row.sinceLast) : nil,
                marker: position(Int(row.typicalGap.rounded())),
                color: color,
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(spoken))
    }

    private var typical: String {
        let days = Int(row.typicalGap.rounded())
        return days <= 1 ? String(localized: "Every day") : String(localized: "Every \(UsageFormat.days(days))")
    }

    private var spoken: String {
        let breaks = String(localized: "\(typical), longest break \(UsageFormat.days(row.longestGap))")
        guard row.sinceLast > 0 else { return breaks }
        return "\(breaks), \(String(localized: "Last logged \(UsageFormat.days(row.sinceLast)) ago"))"
    }

    /// A count of days along the logarithmic scale, one day at its start.
    private func position(_ days: Int) -> Double {
        guard longest > 1 else { return 0 }
        return log(Double(max(days, 1))) / log(Double(longest))
    }
}
