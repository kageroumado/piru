import SwiftUI

/// "How long do sessions run?" The range's sessions counted by length, from a
/// single dose to more than half a day. A session of Quiet meds alone is a
/// routine and is left out.
struct UsageSessionsSection: View {
    let stats: UsageSessionStats

    var body: some View {
        let most = max(stats.buckets.max() ?? 1, 1)
        UsageSectionCard(title: "Sessions") {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xl) {
                UsageStat(value: "\(stats.count)", label: "sessions")
                UsageStat(value: stats.typicalMinutes.map(UsageFormat.duration(minutes:)) ?? "—", label: "typical length")
                UsageStat(value: "\(stats.typicalDoses)", label: "doses each")
            }
            UsageBarList(items: zip(stats.buckets.indices, Self.bucketNames).map { index, name in
                UsageBarItem(
                    id: index, label: String(localized: name), value: "\(stats.buckets[index])",
                    fraction: Double(stats.buckets[index]) / Double(most), color: Theme.accent,
                )
            })
            if let start = stats.longestStart, stats.longestMinutes > 0 {
                Text("Longest: \(UsageFormat.duration(minutes: stats.longestMinutes)) · \(UsageFormat.day(start))")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }

    private static let bucketNames: [LocalizedStringResource] = [
        "One dose", "Under 1 hour", "1 to 3 hours", "3 to 6 hours", "6 to 12 hours", "Over 12 hours",
    ]
}
