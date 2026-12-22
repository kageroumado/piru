import SwiftUI

/// "When did each substance enter the journal?" The substances whose first
/// entry falls in the range, newest first.
struct UsageFirstsSection: View {
    let debuts: [UsageDebut]
    let style: UsageSubstanceStyle

    @State private var isExpanded = false

    private static let collapsedRows = 6

    var body: some View {
        UsageCollapsibleCard(title: "First logged", storageKey: "firsts") {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ForEach(debuts.shown(expanded: isExpanded, collapsed: Self.collapsedRows)) { debut in
                    HStack(spacing: Spacing.sm) {
                        LegendDot(color: style.color(debut.substanceIndex))
                        Text(style.moleculeName(debut.substanceIndex))
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer(minLength: Spacing.md)
                        Text(debut.date.formatted(.dateTime.month(.abbreviated).day().year()))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.secondaryLabel)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                if debuts.count > Self.collapsedRows {
                    UsageShowAllButton(total: debuts.count, isExpanded: $isExpanded)
                }
            }
        }
    }
}
