import SwiftUI

/// "How long between uses, and how long has it been?" One substance's breaks
/// between days of use, counted by length, under its usual break and the one
/// running now.
///
/// The columns widen as they go (1, 2 and 3 days, then up to a week, a
/// fortnight, a month, a quarter), so a daily med's one-day breaks and a
/// twice-a-year substance's months-long ones fit one chart.
struct UsageGapsSection: View {
    let rows: [UsageGapRow]
    let style: UsageSubstanceStyle

    @State private var selected: Int?

    /// Fewer columns than this would draw a daily med as one slab.
    private static let minimumColumns = 4

    var body: some View {
        let row = rows.first { $0.substanceIndex == selected } ?? rows.first
        UsageSectionCard(title: "Time between") {
            UsageChipPicker(chips: style.chips(rows.map(\.substanceIndex)), selection: Binding(
                get: { row?.substanceIndex },
                set: { selected = $0 },
            ))
            if let row {
                let counts = row.binCounts
                let columns = max(Self.minimumColumns, (counts.lastIndex { $0 > 0 } ?? 0) + 1)
                let color = style.color(row.substanceIndex)
                UsageLead(lead: lead(row), readout: readout(row))
                UsageHistogram(
                    bars: counts.prefix(columns).map { UsageHistogramBar(value: Double($0), color: color) },
                    ticks: (0 ..< columns).map { UsageHistogramTick(position: Double($0) + 0.5, label: label(column: $0)) },
                )
            }
        }
    }

    private func lead(_ row: UsageGapRow) -> String {
        let days = Int(row.typicalGap.rounded())
        return days <= 1 ? String(localized: "Every day") : String(localized: "Every \(UsageFormat.days(days))")
    }

    private func readout(_ row: UsageGapRow) -> String {
        let longest = String(localized: "Longest break \(UsageFormat.days(row.longestGap))")
        guard row.sinceLast > 0 else { return longest }
        return "\(String(localized: "Last logged \(UsageFormat.days(row.sinceLast)) ago")) · \(longest)"
    }

    /// The lengths a column holds, in days: "1 day", "2", "4–7", "91+". The
    /// first column carries the unit for the rest.
    private func label(column: Int) -> String {
        let ceilings = UsageGapRow.binCeilings
        guard column > 0 else { return UsageFormat.days(ceilings[0]) }
        guard column < ceilings.count else { return "\((ceilings.last ?? 0) + 1)+" }
        let lower = ceilings[column - 1] + 1
        return lower == ceilings[column] ? "\(lower)" : "\(lower)–\(ceilings[column])"
    }
}
