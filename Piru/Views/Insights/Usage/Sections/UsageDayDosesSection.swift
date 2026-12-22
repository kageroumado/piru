import SwiftUI

/// "How many doses in a day, and how long before the next?" One substance's
/// days split by how many doses they held, and the waits between a day's
/// consecutive doses.
struct UsageDayDosesSection: View {
    let doses: UsageDayDoses
    let style: UsageSubstanceStyle

    @State private var selected: Int?

    var body: some View {
        let substance = selected.flatMap { doses.bySubstance[$0] == nil ? nil : $0 } ?? doses.selectable.first
        UsageSectionCard(title: "Doses in a day") {
            UsageChipPicker(chips: style.chips(doses.selectable), selection: Binding(
                get: { substance },
                set: { selected = $0 },
            ))
            if let substance, let profile = doses.bySubstance[substance] {
                let color = style.color(substance)
                UsageLead(lead: lead(profile), readout: readout(profile))
                VStack(alignment: .leading, spacing: Spacing.md) {
                    UsageCaption(text: "Days by number of doses")
                    UsageSplitBar(parts: [
                        UsageSplitPart(id: 1, label: String(localized: "1 dose"), count: profile.daySplit[0], color: color.opacity(0.35)),
                        UsageSplitPart(id: 2, label: String(localized: "2 doses"), count: profile.daySplit[1], color: color.opacity(0.55)),
                        UsageSplitPart(id: 3, label: String(localized: "3 doses"), count: profile.daySplit[2], color: color.opacity(0.78)),
                        UsageSplitPart(id: 4, label: String(localized: "4 or more"), count: profile.daySplit[3], color: color),
                    ])
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    UsageCaption(text: "Wait before the next dose")
                    UsageHistogram(
                        bars: profile.waitBins.map { UsageHistogramBar(value: Double($0), color: color) },
                        ticks: waitTicks(profile.waitBins.count),
                        height: 80,
                    )
                }
            }
        }
    }

    private func lead(_ profile: UsageDayDoseProfile) -> String {
        profile.typicalPerDay == 1
            ? String(localized: "1 dose on a typical day")
            : String(localized: "\(profile.typicalPerDay) doses on a typical day")
    }

    private func readout(_ profile: UsageDayDoseProfile) -> String? {
        profile.typicalWaitMinutes.map {
            String(localized: "The next one usually \(UsageFormat.duration(minutes: $0)) later")
        }
    }

    /// A label every three hours; the last column, which holds every longer
    /// wait, is named for what it holds.
    private func waitTicks(_ bins: Int) -> [UsageHistogramTick] {
        let ceiling = UsageAnalytics.waitCeilingHours
        var ticks = stride(from: 3, to: ceiling, by: 3).map { hours in
            UsageHistogramTick(position: Double(hours * 2), label: UsageFormat.duration(minutes: Double(hours * 60)))
        }
        ticks.append(UsageHistogramTick(
            position: Double(bins),
            label: String(localized: "\(UsageFormat.duration(minutes: Double(ceiling * 60))) or more"),
        ))
        return ticks
    }
}
