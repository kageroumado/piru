import Charts
import SwiftUI

/// "How did sessions with this substance feel, hour by hour?" Check-in mood
/// and energy averaged by whole hours after the substance's first dose of the
/// session, and each session's highest Shulgin rating.
///
/// A check-in belongs to its whole session: in a session of several
/// substances it is read for each of them, and the card says so.
struct UsageFeltSection: View {
    let felt: UsageFelt
    let style: UsageSubstanceStyle

    @State private var selected: Int?

    var body: some View {
        let substance = selected.flatMap { felt.bySubstance[$0] == nil ? nil : $0 } ?? felt.selectable.first
        UsageSectionCard(title: "How sessions felt") {
            UsageChipPicker(chips: style.chips(felt.selectable), selection: Binding(
                get: { substance },
                set: { selected = $0 },
            ))
            if let substance, let profile = felt.bySubstance[substance] {
                Text("\(profile.checkIns) check-ins, by hours after the first dose")
                    .captionSecondary()
                UsageFeltChart(profile: profile)
                UsageLegendRow(items: [
                    (String(localized: "Mood"), Theme.accent),
                    (String(localized: "Energy"), UsageFeltChart.energyColor),
                ])
                if profile.shulgin.contains(where: { $0 > 0 }) {
                    let most = max(profile.shulgin.max() ?? 1, 1)
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        UsageCaption(text: "Sessions by their highest Shulgin rating")
                        UsageBarList(items: profile.shulgin.indices.map { rating in
                            UsageBarItem(
                                id: rating, label: ShulginScale.glyph(rating) ?? "\(rating)", value: "\(profile.shulgin[rating])",
                                fraction: Double(profile.shulgin[rating]) / Double(most), color: style.color(substance),
                            )
                        })
                    }
                }
                UsageCaption(text: "A check-in counts for every substance already taken in its session.")
            }
        }
    }
}

private struct UsageFeltChart: View {
    let profile: UsageFeltProfile

    static let energyColor = Color.primary.opacity(0.55)

    private struct Point: Identifiable {
        let series: String
        let hour: Int
        let mean: Double
        var id: String {
            "\(series)-\(hour)"
        }
    }

    var body: some View {
        let mood = String(localized: "Mood")
        let energy = String(localized: "Energy")
        let points = profile.mood.map { Point(series: mood, hour: $0.hour, mean: $0.mean) }
            + profile.energy.map { Point(series: energy, hour: $0.hour, mean: $0.mean) }

        Chart(points) { point in
            LineMark(x: .value("Hours", point.hour), y: .value("Rating", point.mean))
                .foregroundStyle(by: .value("Series", point.series))
                .symbol(by: .value("Series", point.series))
                .interpolationMethod(.monotone)
            PointMark(x: .value("Hours", point.hour), y: .value("Rating", point.mean))
                .foregroundStyle(by: .value("Series", point.series))
                .symbol(by: .value("Series", point.series))
        }
        .chartForegroundStyleScale(domain: [mood, energy], range: [Theme.accent, Self.energyColor])
        .chartXScale(domain: 0 ... (UsageAnalytics.feltHours - 1))
        .chartYScale(domain: -3 ... 3)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, to: UsageAnalytics.feltHours, by: 2))) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel {
                    if let hour = value.as(Int.self) {
                        Text(UsageFormat.hours(hour))
                            .font(.caption2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [-3, 0, 3]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: value.as(Int.self) == 0 ? 1 : 0.5, dash: value.as(Int.self) == 0 ? [] : [3, 3]))
                    .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                AxisValueLabel {
                    if let rating = value.as(Int.self) {
                        Text(verbatim: rating > 0 ? "+\(rating)" : "\(rating)")
                            .font(.caption2)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .frame(height: 150)
        .chartSummaryAccessibility(label: Text("How sessions felt"), value: Text(summary))
    }

    private var summary: String {
        func peak(_ points: [UsageFeltPoint]) -> String? {
            points.max { $0.mean < $1.mean }.map { UsageFormat.duration(minutes: Double($0.hour * 60)) }
        }
        return [
            peak(profile.mood).map { String(localized: "Mood highest \($0) after the first dose") },
            peak(profile.energy).map { String(localized: "Energy highest \($0) after the first dose") },
        ]
        .compactMap(\.self)
        .joined(separator: ". ")
    }
}
