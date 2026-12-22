import SwiftUI

/// "How does heart rate move after a dose?" Per substance, the change from
/// the reading at each dose to the furthest one in its response window, from
/// Apple Health. A dose taken while another substance was still coming up has
/// no reading of its own and is left out, as are samples inside a workout.
struct UsageHeartSection: View {
    let rows: [UsageHeartRow]
    /// The days of the range the readings come from.
    let days: Int
    let style: UsageSubstanceStyle

    @State private var isExpanded = false

    private static let collapsedRows = 6

    var body: some View {
        let shown = rows.shown(expanded: isExpanded, collapsed: Self.collapsedRows)
        // One scale for the rows on screen, zero always on it.
        let lowest = min(0, shown.compactMap(\.deltas.first).min() ?? 0)
        let highest = max(10, shown.compactMap(\.deltas.last).max() ?? 10)
        let scale = UsageHeartScale(lowest: lowest, highest: highest)

        UsageSectionCard(title: "Heart rate after a dose") {
            VStack(spacing: Spacing.xl) {
                ForEach(shown) { row in
                    UsageHeartRowView(row: row, scale: scale, name: style.name(row.substanceIndex), color: style.color(row.substanceIndex))
                }
                HStack {
                    Text(UsageFormat.bpm(Double(lowest)))
                    Spacer()
                    Text(UsageFormat.bpm(Double(highest)))
                }
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .monospacedDigit()
                .accessibilityHidden(true)
            }
            if rows.count > Self.collapsedRows {
                UsageShowAllButton(total: rows.count, isExpanded: $isExpanded)
            }
            Text("Apple Health readings from the last \(days) days. Each dot is one dose. Workouts are left out, and so are doses taken while another substance was coming up.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The line every row's readings sit on.
private struct UsageHeartScale {
    let lowest: Int
    let highest: Int

    func position(_ delta: Double) -> Double {
        (delta - Double(lowest)) / Double(max(highest - lowest, 1))
    }
}

private struct UsageHeartRowView: View {
    let row: UsageHeartRow
    let scale: UsageHeartScale
    let name: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                LegendDot(color: color)
                Text(name)
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer(minLength: Spacing.md)
                Text(figure)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            UsageDotStrip(
                dots: row.deltas.map { scale.position(Double($0)) },
                marker: scale.position(row.typical),
                origin: scale.position(0),
                color: color,
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(figure))
    }

    private var figure: String {
        String(localized: "\(UsageFormat.bpm(row.typical)) typical · \(row.deltas.count) doses")
    }
}
