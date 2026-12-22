import SwiftUI

/// "Which of a pair comes first?" Pairs whose first doses of a day keep one
/// order, with the typical wait from the first to the second. Used together
/// says which substances share a day; this says which way round.
struct UsageOrderSection: View {
    let pairs: [UsageOrderPair]
    let style: UsageSubstanceStyle

    @State private var isExpanded = false

    private static let collapsedRows = 6

    var body: some View {
        UsageSectionCard(title: "What comes first") {
            VStack(spacing: Spacing.xl) {
                ForEach(pairs.shown(expanded: isExpanded, collapsed: Self.collapsedRows)) { pair in
                    UsageOrderRow(pair: pair, style: style)
                }
            }
            if pairs.count > Self.collapsedRows {
                UsageShowAllButton(total: pairs.count, isExpanded: $isExpanded)
            }
        }
    }
}

private struct UsageOrderRow: View {
    let pair: UsageOrderPair
    let style: UsageSubstanceStyle

    var body: some View {
        let first = style.name(pair.firstIndex)
        let second = style.name(pair.secondIndex)
        let lag = UsageFormat.duration(minutes: pair.typicalLagMinutes)

        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                HStack(spacing: -3) {
                    LegendDot(color: style.color(pair.firstIndex), size: .large)
                    LegendDot(color: style.color(pair.secondIndex), size: .large)
                }
                Text("\(first) → \(second)")
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            HStack(spacing: Spacing.md) {
                // The wait against the window a pair is read in.
                UsageMeter(
                    fraction: pair.typicalLagMinutes / (UsageAnalytics.orderWindowHours * 60),
                    color: style.color(pair.firstIndex),
                )
                .frame(minWidth: 48, maxWidth: 120)
                Text("\(lag) later · \(pair.orderedDays) of \(pair.days) days")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(first), then \(second)"))
        .accessibilityValue(Text("\(lag) later, on \(pair.orderedDays) of \(pair.days) days"))
    }
}
