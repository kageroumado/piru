import SwiftUI

/// "How does the mix of classes shift?" Each bucket of the range as a column
/// split by class, read as shares: a month of mostly stimulants against a
/// month of mostly supplements, whatever the totals were.
struct UsageClassMixSection: View {
    let mix: UsageClassMix
    /// The Entries/Common-doses lens, owned by the Usage toolbar filter.
    let metric: UsageRankMetric
    let weekly: Bool
    /// The selected range's span, which the x axis draws in full.
    let timeAxis: ClosedRange<Date>
    let coverage: UsageCommonDoseCoverage

    @State private var highlighted: Int?

    var body: some View {
        // Common doses only where the range carries any; else the columns would be empty.
        let weighsCommon = metric == .commonDoses && mix.hasCommonDoses
        let totals = totals(weighsCommon: weighsCommon)
        // A class whose entries carry no common dose weighs nothing in that measure.
        let series = mix.categories.filter { totals[$0, default: 0] > 0 }.map { index in
            let category = UsageAxes.category(index)
            return UsageStackSeries(id: index, name: String(localized: category.displayName), style: AnyShapeStyle(category.color))
        }
        let sum = max(totals.values.reduce(0, +), .leastNonzeroMagnitude)

        UsageSectionCard(title: "Classes over time") {
            UsageStackedColumns(
                slices: slices(series: series, weighsCommon: weighsCommon),
                series: series, weekly: weekly, axis: UsageTimeAxis(domain: timeAxis),
                showsPercentages: true, highlighted: highlighted,
                summaryLabel: Text("Classes over time"),
                summary: series.prefix(3)
                    .map { "\($0.name) \(percent(totals[$0.id] ?? 0, of: sum))" }
                    .joined(separator: ", "),
            )
            UsageStackLegend(
                series: series,
                figures: Dictionary(uniqueKeysWithValues: series.map { ($0.id, percent(totals[$0.id] ?? 0, of: sum)) }),
                highlighted: $highlighted,
            )
            if weighsCommon {
                UsageCommonDoseCoverageNote(coverage: coverage)
            }
        }
    }

    private func slices(series: [UsageStackSeries], weighsCommon: Bool) -> [UsageStackSlice] {
        mix.buckets.flatMap { bucket -> [UsageStackSlice] in
            let values: [Int: Double] = weighsCommon ? bucket.common : bucket.counts.mapValues(Double.init)
            let total = values.values.reduce(0, +)
            guard total > 0 else { return [] }
            return series.compactMap { item in
                guard let value = values[item.id], value > 0 else { return nil }
                return UsageStackSlice(date: bucket.date, series: item.id, name: item.name, value: value / total)
            }
        }
    }

    private func totals(weighsCommon: Bool) -> [Int: Double] {
        var totals: [Int: Double] = [:]
        for bucket in mix.buckets {
            if weighsCommon {
                totals.merge(bucket.common, uniquingKeysWith: +)
            } else {
                totals.merge(bucket.counts.mapValues(Double.init), uniquingKeysWith: +)
            }
        }
        return totals
    }

    private func percent(_ value: Double, of sum: Double) -> String {
        let share = value / sum
        // A share that rounds to nothing still reads as present.
        guard share >= 0.005 else { return "<\(0.01.formatted(.percent.precision(.fractionLength(0))))" }
        return share.formatted(.percent.precision(.fractionLength(0)))
    }
}
