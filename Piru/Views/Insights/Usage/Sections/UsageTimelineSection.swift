import SwiftUI

/// "When was each substance in use?" A row per substance across the range,
/// filled on the days it was logged: a course that ended, a habit that
/// started, a month off.
struct UsageTimelineSection: View {
    let timeline: UsageTimeline
    let style: UsageSubstanceStyle
    let frame: UsageDayFrame

    @State private var isExpanded = false

    private static let collapsedRows = 8

    var body: some View {
        UsageSectionCard(title: "Substance timeline") {
            VStack(spacing: Spacing.lg) {
                ForEach(timeline.rows.shown(expanded: isExpanded, collapsed: Self.collapsedRows)) { row in
                    VStack(spacing: Spacing.xs) {
                        HStack(spacing: Spacing.sm) {
                            LegendDot(color: style.color(row.substanceIndex))
                            Text(style.name(row.substanceIndex))
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: Spacing.md)
                            Text(UsageFormat.days(row.dayCount))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.secondaryLabel)
                                .monospacedDigit()
                        }
                        UsageRunStrip(runs: row.runs, dayCount: frame.dayCount, color: style.color(row.substanceIndex))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(style.name(row.substanceIndex)))
                    .accessibilityValue(Text(spoken(row)))
                }
                UsageDayAxis(ticks: frame.ticks, dayCount: frame.dayCount)
            }
            if timeline.rows.count > Self.collapsedRows {
                UsageShowAllButton(total: timeline.rows.count, isExpanded: $isExpanded)
            }
        }
    }

    private func spoken(_ row: UsageTimelineRow) -> String {
        guard let first = row.runs.first, let last = row.runs.last else { return UsageFormat.days(row.dayCount) }
        let from = UsageFormat.day(frame.date(ofDay: first.lowerBound))
        let to = UsageFormat.day(frame.date(ofDay: last.upperBound))
        return String(localized: "\(UsageFormat.days(row.dayCount)), from \(from) to \(to)")
    }
}
