import SwiftUI

/// "How does the mix of classes shift?" Each bucket of the range as a column
/// split by class, read as shares: a month of mostly stimulants against a
/// month of mostly supplements, whatever the totals were.
///
/// The few largest classes keep their names; the rest are one band, "Other",
/// so a journal of a dozen classes still reads as a handful of colors.
struct UsageClassMixSection: View {
    let mix: UsageClassMix
    /// The Entries/Common-doses lens, owned by the Usage toolbar filter.
    let metric: UsageRankMetric
    let weekly: Bool
    /// The selected range's span, which the x axis draws in full.
    let timeAxis: ClosedRange<Date>

    @State private var highlighted: Int?

    /// The most classes drawn by name.
    private static let namedClasses = 4
    /// A class under this share of the range is folded into "Other".
    private static let minimumNamedShare = 0.05
    /// The series id of "Other", which is no category's index.
    private static let otherID = -1

    var body: some View {
        // Common doses only where the range carries any; else the columns would be empty.
        let weighsCommon = metric == .commonDoses && mix.hasCommonDoses
        let stack = stack(weighsCommon: weighsCommon)
        let series = stack.series

        UsageSectionCard(title: "Classes over time") {
            UsageStackedColumns(
                slices: slices(series: series, named: stack.named, weighsCommon: weighsCommon),
                series: series, weekly: weekly, axis: UsageTimeAxis(domain: timeAxis),
                showsPercentages: true, highlighted: highlighted,
                summaryLabel: Text("Classes over time"),
                summary: series.prefix(3)
                    .map { "\($0.name) \(percent(stack.totals[$0.id] ?? 0, of: stack.sum))" }
                    .joined(separator: ", "),
            )
            UsageStackLegend(
                series: series,
                figures: Dictionary(uniqueKeysWithValues: series.map { ($0.id, percent(stack.totals[$0.id] ?? 0, of: stack.sum)) }),
                highlighted: $highlighted,
            )
        }
    }

    /// The bands the card draws, largest first with "Other" last, and what each
    /// holds of the range.
    private func stack(weighsCommon: Bool) -> (series: [UsageStackSeries], totals: [Int: Double], named: Set<Int>, sum: Double) {
        let classTotals = totals(weighsCommon: weighsCommon)
        let sum = max(classTotals.values.reduce(0, +), .leastNonzeroMagnitude)
        let named = named(classTotals, sum: sum)
        var shown = classTotals.filter { named.contains($0.key) }
        var series = named.map { index in
            let category = UsageAxes.category(index)
            return UsageStackSeries(id: index, name: String(localized: category.displayName), style: AnyShapeStyle(category.color))
        }
        if named.count < classTotals.count(where: { $0.value > 0 }) {
            shown[Self.otherID] = sum - shown.values.reduce(0, +)
            series.append(UsageStackSeries(
                id: Self.otherID, name: String(localized: "Other"), style: AnyShapeStyle(Theme.secondaryLabel.opacity(0.45)),
            ))
        }
        return (series, shown, Set(named), sum)
    }

    /// The classes drawn by name, largest first: at most ``namedClasses``, each
    /// holding ``minimumNamedShare`` of the range. A lone class left over
    /// keeps its name, since "Other" would say less about it.
    private func named(_ totals: [Int: Double], sum: Double) -> [Int] {
        // A class whose entries carry no common dose weighs nothing in that measure.
        let present = mix.categories.filter { totals[$0, default: 0] > 0 }
            .sorted { totals[$0, default: 0] > totals[$1, default: 0] }
        let large = present.filter { totals[$0, default: 0] / sum >= Self.minimumNamedShare }.prefix(Self.namedClasses)
        return present.count - large.count == 1 ? present : Array(large)
    }

    private func slices(series: [UsageStackSeries], named: Set<Int>, weighsCommon: Bool) -> [UsageStackSlice] {
        mix.buckets.flatMap { bucket -> [UsageStackSlice] in
            var values: [Int: Double] = weighsCommon ? bucket.common : bucket.counts.mapValues(Double.init)
            let total = values.values.reduce(0, +)
            guard total > 0 else { return [] }
            values[Self.otherID] = values.filter { !named.contains($0.key) }.values.reduce(0, +)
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
