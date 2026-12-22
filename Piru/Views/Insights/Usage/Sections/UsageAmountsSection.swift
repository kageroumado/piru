import SwiftUI

/// "How much do I actually take?" One substance's amounts as a histogram, each
/// column colored by the dose level most of its doses resolved to.
struct UsageAmountsSection: View {
    let amounts: UsageAmounts
    let units: [UsageUnit]
    let style: UsageSubstanceStyle

    @State private var selected: Int?

    var body: some View {
        let substance = selected.flatMap { amounts.bySubstance[$0] == nil ? nil : $0 } ?? amounts.selectable.first
        UsageSectionCard(title: "Amounts") {
            UsageChipPicker(chips: style.chips(amounts.selectable), selection: Binding(
                get: { substance },
                set: { selected = $0 },
            ))
            if let substance, let profile = amounts.bySubstance[substance], units.indices.contains(profile.unitIndex) {
                let unit = units[profile.unitIndex].symbol
                let levels = Set(profile.bins.compactMap(\.level)).sorted()
                UsageLead(lead: String(localized: "Usually \(UsageFormat.amount(profile.typical, unit: unit))"), readout: readout(profile, unit: unit))
                UsageHistogram(
                    bars: profile.bins.map { bin in
                        UsageHistogramBar(value: Double(bin.count), color: color(bin, substance: substance, hasLevels: !levels.isEmpty))
                    },
                    ticks: ticks(profile, unit: unit),
                )
                .accessibilityHidden(true)
                if !levels.isEmpty {
                    UsageLegendRow(items: levels.map { level in
                        (String(localized: UsageAxes.doseLevel(level).displayName), UsageAxes.doseLevel(level).swiftUIColor)
                    })
                }
                Text("Based on \(profile.count) doses logged in \(unit)")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }

    private func readout(_ profile: UsageAmountProfile, unit: String) -> String {
        guard profile.low < profile.high else { return String(localized: "4 in 5 doses were this amount") }
        return String(localized: "4 in 5 doses between \(profile.low.doseFormatted) and \(UsageFormat.amount(profile.high, unit: unit))")
    }

    /// A column takes its level's color. With no ladder for the substance the
    /// columns take the substance's own; a column the ladder can't place
    /// among ones it can is gray.
    private func color(_ bin: UsageAmountBin, substance: Int, hasLevels: Bool) -> Color {
        if let level = bin.level { return UsageAxes.doseLevel(level).swiftUIColor }
        return hasLevels ? Color.platformQuaternaryLabel : style.color(substance)
    }

    private func ticks(_ profile: UsageAmountProfile, unit: String) -> [UsageHistogramTick] {
        guard let first = profile.bins.first, let last = profile.bins.last else { return [] }
        var ticks = [UsageHistogramTick(position: 0, label: first.lower.doseFormatted)]
        if profile.bins.count >= 4 {
            let middle = profile.bins.count / 2
            ticks.append(UsageHistogramTick(position: Double(middle), label: profile.bins[middle].lower.doseFormatted))
        }
        if profile.overflows {
            ticks.append(UsageHistogramTick(
                position: Double(profile.bins.count),
                label: String(localized: "\(UsageFormat.amount(last.lower, unit: unit)) or more"),
            ))
        } else if profile.bins.count > 1 {
            ticks.append(UsageHistogramTick(position: Double(profile.bins.count), label: UsageFormat.amount(last.upper, unit: unit)))
        }
        return ticks
    }
}
