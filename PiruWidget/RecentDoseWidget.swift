import SwiftData
import SwiftUI
import WidgetKit

// MARK: - Recent Dose Widget

struct RecentDoseWidget: Widget {
    let kind = "RecentDoseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecentDoseProvider()) { entry in
            WidgetDetails(hidden: entry.hiddenSummary) {
                RecentDoseView(entry: entry)
            }
            .containerBackground(for: .widget) {
                WidgetBackground()
            }
        }
        .configurationDisplayName("Last Entry")
        .description("See your most recent entry and when it was recorded.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - Entry

struct RecentDoseEntry: TimelineEntry {
    let date: Date
    let substance: String?
    let amount: Double
    let unit: String
    /// A dose logged with no amount — shown as `?`.
    var isUnknownDose = false
    let doseTime: Date?
    let tint: P3Color

    var amountDisplay: String {
        isUnknownDose ? "?" : amount.doseFormatted
    }
}

// MARK: - Provider

struct RecentDoseProvider: TimelineProvider {
    func placeholder(in _: Context) -> RecentDoseEntry {
        RecentDoseEntry(date: .now, substance: "Caffeine", amount: 200, unit: "mg", doseTime: .now.addingTimeInterval(-3_600), tint: P3Color(red: 0.898, green: 0.498, blue: 0.485))
    }

    func getSnapshot(in _: Context, completion: @escaping (RecentDoseEntry) -> Void) {
        completion(fetchEntry())
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<RecentDoseEntry>) -> Void) {
        // The app may have switched language since this process started.
        AppLanguageRuntime.applyMirroredChoice()
        let entry = fetchEntry()
        // Update every 15 minutes so the "ago" text stays fresh
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: .now)!
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func fetchEntry() -> RecentDoseEntry {
        guard let container = WidgetStoreAccess.makeContainer() else {
            return RecentDoseEntry(date: .now, substance: nil, amount: 0, unit: "mg", doseTime: nil, tint: P3Color(red: 0.893, green: 0.421, blue: 0.589))
        }
        let context = ModelContext(container)

        var descriptor = FetchDescriptor<DoseEntry>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        )
        descriptor.fetchLimit = 1

        let colorDescriptor = FetchDescriptor<SubstanceColor>()

        guard let entries = try? context.fetch(descriptor), let entry = entries.first else {
            return RecentDoseEntry(date: .now, substance: nil, amount: 0, unit: "mg", doseTime: nil, tint: P3Color(red: 0.893, green: 0.421, blue: 0.589))
        }

        let colors = (try? context.fetch(colorDescriptor)) ?? []
        let tint = colors.first { $0.substance.lowercased() == entry.substance.lowercased() }?.tint ?? .neutral

        let displayNames = (
            UserDefaults(suiteName: WidgetStoreAccess.appGroupID)?
                .dictionary(forKey: "piru.substanceDisplayNames.v1") as? [String: String],
        ) ?? [:]
        // Titles this dose the way the app would, minus the catalog — a
        // widget can't reach it. In precedence order:
        //
        // 1. the personal display-name override (THC → "joint"), from the
        //    lightweight app-group map the main app maintains;
        // 2. the product the user logged it as ("Concerta") — verbatim,
        //    needs nothing resolved;
        // 3. `displayNameSnapshot`, the locale-stable anchor written at log
        //    time. This is exactly what it exists for. It is canonical and
        //    un-regionalized, so a widget can read "Acetaminophen" where the
        //    app says "Paracetamol" — an accepted asymmetry;
        // 4. the raw logged string, never dropped.
        let shownSubstance = displayNames[entry.substance.lowercased()]
            ?? entry.productName
            ?? entry.displayNameSnapshot
            ?? entry.substance

        return RecentDoseEntry(
            date: .now,
            substance: shownSubstance,
            amount: entry.amount,
            unit: entry.unit,
            isUnknownDose: entry.isUnknownDose,
            doseTime: entry.timestamp,
            tint: tint,
        )
    }
}

// MARK: - View

struct RecentDoseView: View {
    let entry: RecentDoseEntry

    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        default:
            smallView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Last Entry")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Circle()
                    .fill(entry.tint.color)
                    .frame(width: 8, height: 8)
            }

            Spacer(minLength: 0)

            if let substance = entry.substance {
                VStack(alignment: .leading, spacing: 2) {
                    Text(substance)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(entry.amountDisplay) \(entry.unit)")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(WidgetColors.accent)
                    if let doseTime = entry.doseTime {
                        // Self-updating elapsed time — stays fresh between the
                        // provider's 15-minute timeline reloads.
                        Text(doseTime, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            } else {
                Text("No entries yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(2)
    }

    private var circularView: some View {
        VStack(spacing: 2) {
            if let substance = entry.substance {
                Image(systemName: "pill.fill")
                    .font(.caption)
                    .foregroundStyle(WidgetColors.accent)
                    .accessibilityHidden(true)
                // Deliberately static: the self-updating relative/timer styles
                // render too wide ("1 hr, 5 min" / "1:05:32") for a ~50pt
                // circular face. Refreshes with the 15-minute timeline reload.
                Text(shortTimeAgo)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Text(String(substance.prefix(5)))
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "pill")
                    .font(.title3)
                    .accessibilityHidden(true)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var rectangularView: some View {
        HStack(spacing: 8) {
            if let substance = entry.substance {
                VStack(alignment: .leading, spacing: 2) {
                    Text(substance)
                        .font(.headline)
                        .lineLimit(1)
                    // Amount + unit are verbatim numerals — nothing to localize.
                    // The relative component self-updates as time passes.
                    HStack(spacing: 0) {
                        Text(verbatim: "\(entry.amountDisplay) \(entry.unit) · ")
                        if let doseTime = entry.doseTime {
                            Text(doseTime, style: .relative)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
            } else {
                Text("No recent entries")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var shortTimeAgo: String {
        guard let doseTime = entry.doseTime else { return "--" }
        let minutes = Int(Date.now.timeIntervalSince(doseTime) / 60)
        let hours = minutes / 60
        if hours > 0 { return "\(hours)h" }
        return "\(minutes)m"
    }
}
