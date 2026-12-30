import SwiftUI
import WidgetKit

/// What a widget shows with Hide Details on: a count and a time, never a name
/// or an amount.
struct HiddenWidgetSummary {
    let headline: Text
    var detail: Text?
}

/// A widget's content, or its hidden form while Settings ▸ Privacy ▸ Hide
/// Details is on. The app reloads every timeline when the choice changes.
struct WidgetDetails<Content: View>: View {
    let hidden: HiddenWidgetSummary
    @ViewBuilder var content: Content

    var body: some View {
        if PrivacySettings.hidesDetails() {
            HiddenWidgetView(summary: hidden)
        } else {
            content
        }
    }
}

private struct HiddenWidgetView: View {
    let summary: HiddenWidgetSummary

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "pill")
                    .font(.title3)
                    .accessibilityLabel(Text(verbatim: "Piru"))
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Piru")
                    .font(.headline)
                summary.headline
                    .font(.caption)
                summary.detail?
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Piru")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                summary.headline
                    .font(.title3.weight(.bold))
                    .minimumScaleFactor(0.8)
                summary.detail?
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Each widget's hidden form

extension TodaySummaryEntry {
    var hiddenSummary: HiddenWidgetSummary {
        guard let since = doses.map(\.lastTime).min() else {
            return HiddenWidgetSummary(headline: Text("Nothing active"))
        }
        return HiddenWidgetSummary(
            headline: Text("\(doses.count) active"),
            detail: Text("Since \(since, format: .dateTime.hour().minute())"),
        )
    }
}

extension TimelineCurveEntry {
    var hiddenSummary: HiddenWidgetSummary {
        guard let since = states.map(\.doseTimestamp).min() else {
            return HiddenWidgetSummary(headline: Text("Nothing active"))
        }
        let substances = Set(states.map { $0.canonicalName.lowercased() }).count
        return HiddenWidgetSummary(
            headline: Text("\(substances) active"),
            detail: Text("Since \(since, format: .dateTime.hour().minute())"),
        )
    }
}

extension RecentDoseEntry {
    var hiddenSummary: HiddenWidgetSummary {
        guard substance != nil, let doseTime else {
            return HiddenWidgetSummary(headline: Text("No entries yet"))
        }
        return HiddenWidgetSummary(
            headline: Text("Last entry"),
            detail: Text(doseTime, format: .dateTime.hour().minute()),
        )
    }
}

extension NextDoseEntry {
    var hiddenSummary: HiddenWidgetSummary {
        guard let nextSlot else {
            return HiddenWidgetSummary(headline: Text("Nothing due"))
        }
        if nextSlot.isDueNow || nextSlot.dueDate <= date {
            return HiddenWidgetSummary(headline: Text("Due now"))
        }
        return HiddenWidgetSummary(
            headline: Text("Next reminder"),
            detail: Text(nextSlot.dueDate, format: .dateTime.hour().minute()),
        )
    }
}

extension TodayMedsEntry {
    var hiddenSummary: HiddenWidgetSummary {
        guard !slots.isEmpty else {
            return HiddenWidgetSummary(headline: Text("Nothing due"))
        }
        return HiddenWidgetSummary(headline: Text("\(takenCount) of \(slots.count) today"))
    }
}

extension InventoryEntry {
    var hiddenSummary: HiddenWidgetSummary {
        HiddenWidgetSummary(headline: Text("\(items.count) items"))
    }
}
