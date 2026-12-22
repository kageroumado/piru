import Charts
import SwiftUI

/// §4 — where the period's doses sat on each substance's own ladder, over time.
///
/// Two honesty rules from the spec are load-bearing here:
///
/// - The footnote always states **how many** of the period's entries could be
///   placed on a ladder. A dose logged in mL against a ladder written in mg is
///   not comparable, and neither is a substance the catalog doesn't carry; those
///   entries are excluded rather than guessed at.
/// - Below 30% coverage the whole section demotes itself to a collapsed
///   disclosure, because a chart built from a minority of the data reads as if
///   it described all of it.
struct UsageDoseLevelSection: View {
    let breakdown: UsageDoseLevelBreakdown
    let style: UsageSubstanceStyle
    let weekly: Bool
    /// The selected range's span, which the x axis draws in full.
    let timeAxis: ClosedRange<Date>

    var body: some View {
        if breakdown.resolvedEntries == 0 {
            EmptyView()
        } else if breakdown.isLowCoverage {
            UsageCollapsibleCard(
                title: "Dose levels",
                storageKey: "doseLevels",
                defaultExpanded: false,
            ) {
                content
            }
        } else {
            UsageSectionCard(title: "Dose levels") {
                content
            }
        }
    }

    private var content: some View {
        UsageDoseLevelContent(breakdown: breakdown, style: style, weekly: weekly, axis: UsageTimeAxis(domain: timeAxis))
    }
}

// MARK: - Content

/// Split out so its substance-selector state doesn't sit on the parent (and so
/// changing the selection re-evaluates only the chart, not the whole screen).
private struct UsageDoseLevelContent: View {
    let breakdown: UsageDoseLevelBreakdown
    let style: UsageSubstanceStyle
    let weekly: Bool
    let axis: UsageTimeAxis

    /// `nil` = all substances pooled.
    @State private var selectedSubstance: Int?
    @State private var highlightedLevel: Int?

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorScheme) private var colorScheme

    private var buckets: [UsageDoseLevelBucket] {
        guard let selectedSubstance else { return breakdown.overall }
        return breakdown.bySubstance[selectedSubstance] ?? []
    }

    /// Pooled across substances the y-axis has to be a percentage — one
    /// substance's milligrams mean nothing against another's. Narrowed to a
    /// single substance, absolute counts are both meaningful and more useful.
    private var showsPercentages: Bool {
        selectedSubstance == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            substancePicker
            chart
            legend
            footnote
        }
    }

    private var substancePicker: some View {
        UsageChipPicker(chips: style.chips(breakdown.selectableSubstances), allTitle: "All", selection: $selectedSubstance)
    }

    private var chart: some View {
        UsageStackedColumns(
            slices: slices, series: series, weekly: weekly, axis: axis,
            showsPercentages: showsPercentages, highlighted: highlightedLevel,
            summaryLabel: Text("Dose levels over time"), summary: summary,
        )
    }

    private var slices: [UsageStackSlice] {
        buckets.flatMap { bucket -> [UsageStackSlice] in
            let total = max(bucket.total, 1)
            return UsageAxes.doseLevelOrder.compactMap { level in
                guard let count = bucket.counts[level], count > 0 else { return nil }
                return UsageStackSlice(
                    date: bucket.date,
                    series: level,
                    name: levelName(level),
                    value: showsPercentages ? Double(count) / Double(total) : Double(count),
                )
            }
        }
    }

    private func levelName(_ level: Int) -> String {
        String(localized: UsageAxes.doseLevel(level).displayName)
    }

    /// Lightest → heaviest, which is also the order the bands stack in.
    private var series: [UsageStackSeries] {
        UsageAxes.doseLevelOrder.map { UsageStackSeries(id: $0, name: levelName($0), style: fill($0)) }
    }

    /// A level's band fill: its color, textured under Differentiate Without Color.
    private func fill(_ level: Int) -> AnyShapeStyle {
        let color = UsageAxes.doseLevel(level).swiftUIColor
        guard differentiate else { return AnyShapeStyle(color) }
        return DoseLevelTexture.style(level: level, color: color, colorScheme: colorScheme)
    }

    private var legend: some View {
        UsageStackLegend(
            series: series.filter { presentLevels.contains($0.id) },
            figures: Dictionary(uniqueKeysWithValues: presentLevels.map { ($0, "\(count(of: $0))") }),
            spoken: Dictionary(uniqueKeysWithValues: presentLevels.map { ($0, String(localized: "\(count(of: $0)) entries")) }),
            highlighted: $highlightedLevel,
            swatchSize: differentiate ? 13 : 9,
        )
    }

    private var presentLevels: [Int] {
        UsageAxes.doseLevelOrder.filter { count(of: $0) > 0 }
    }

    private func count(of level: Int) -> Int {
        buckets.reduce(0) { $0 + ($1.counts[level] ?? 0) }
    }

    private var footnote: some View {
        Text("Based on \(breakdown.resolvedEntries) of \(breakdown.totalEntries) entries with dose data")
            .font(.caption2)
            .foregroundStyle(Theme.secondaryLabel)
    }

    private var summary: String {
        let total = presentLevels.reduce(0) { $0 + count(of: $1) }
        guard total > 0 else { return String(localized: "No dose levels resolved") }
        let parts = presentLevels.reversed().prefix(3).map { level in
            let percent = Int((Double(count(of: level)) / Double(total) * 100).rounded())
            return String(localized: "\(String(localized: UsageAxes.doseLevel(level).displayName)) \(percent) percent")
        }
        return parts.joined(separator: ", ")
    }
}
