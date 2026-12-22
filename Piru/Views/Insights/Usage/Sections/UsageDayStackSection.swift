import SwiftUI

/// "How many substances share a day?" The range's days counted by how many
/// distinct substances were logged on each.
struct UsageDayStackSection: View {
    let stack: UsageDayStack
    let frame: UsageDayFrame

    var body: some View {
        UsageCollapsibleCard(title: "Substances in a day", storageKey: "dayStack") {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                UsageLead(lead: lead, readout: readout)
                UsageHistogram(
                    bars: stack.counts.map { UsageHistogramBar(value: Double($0), color: Theme.accent) },
                    ticks: stack.counts.indices.map { index in
                        UsageHistogramTick(
                            position: Double(index) + 0.5,
                            label: index == stack.counts.count - 1 ? "\(index + 1)+" : "\(index + 1)",
                        )
                    },
                    height: 90,
                )
            }
            .chartSummaryAccessibility(label: Text("Substances in a day"), value: Text(verbatim: "\(lead). \(readout)"))
        }
    }

    private var lead: String {
        stack.typical == 1
            ? String(localized: "1 substance on a typical day")
            : String(localized: "\(stack.typical) substances on a typical day")
    }

    private var readout: String {
        String(localized: "Most in one day: \(stack.most) · \(UsageFormat.day(frame.date(ofDay: stack.mostDay)))")
    }
}
