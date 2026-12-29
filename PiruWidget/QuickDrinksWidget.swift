import AppIntents
import SwiftData
import SwiftUI
import WidgetKit

enum DrinkWidgetAppearance: String, AppEnum {
    case piru
    case plum

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Appearance"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .piru: "Piru",
        .plum: "Plum",
    ]
}

struct DrinkWidgetConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Quick Drinks"

    @Parameter(title: "Appearance", default: .piru)
    var appearance: DrinkWidgetAppearance
}

struct QuickDrinksWidget: Widget {
    static let kind = "QuickDrinks"
    private static let quickLogURL = URL(string: "piru://quicklog?substance=Alcohol&route=oral")!

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: DrinkWidgetConfiguration.self, provider: DrinkTimeline()) { entry in
            WidgetDetails(hidden: HiddenWidgetSummary(headline: Text("Details hidden"))) {
                QuickDrinksView(entry: entry)
            }
            .containerBackground(for: .widget) {
                if entry.appearance == .plum {
                    Color(red: 0.09, green: 0.06, blue: 0.13)
                } else {
                    WidgetBackground()
                }
            }
            .transformEnvironment(\.colorScheme) { scheme in
                if entry.appearance == .plum { scheme = .dark }
            }
            .widgetURL(Self.quickLogURL)
        }
        .configurationDisplayName("Quick Drinks")
        .description("Log your drink presets with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }

    fileprivate static var otherURL: URL { quickLogURL }
}

private struct DrinkServing: Codable, Equatable, Sendable {
    let name: String
    let icon: String
    let volume: Double
    let abv: Double

    var grams: Double { ByVolumeDosing.grams(volumeML: volume, abv: abv) }

    var accent: Color {
        switch icon {
        case "🍷", "🥂": Color(red: 1, green: 0.48, blue: 0.63)
        case "🍸", "🍹": Color(red: 0.32, green: 0.85, blue: 0.75)
        case "🥃": Color(red: 0.75, green: 0.56, blue: 1)
        default: Color(red: 1, green: 0.72, blue: 0.36)
        }
    }

    static func fetch(from context: ModelContext) throws -> [Self] {
        let descriptor = FetchDescriptor<CustomDrinkPreset>(
            predicate: #Predicate { $0.substanceName == "alcohol" },
            sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt), SortDescriptor(\.name)],
        )
        return try context.fetch(descriptor).compactMap { preset in
            guard let volume = preset.volumeML, preset.strengthABV <= 100 else { return nil }
            let serving = Self(name: preset.name, icon: preset.emoji, volume: volume, abv: preset.strengthABV)
            guard serving.grams.isFinite, serving.grams > 0 else { return nil }
            return serving
        }
    }
}

private struct DrinkFeedback: Codable {
    let date: Date
    let succeeded: Bool

    private static let key = "widget.quickDrinks.feedback"

    static func read(store: String) -> Self? {
        let defaults = UserDefaults(suiteName: WidgetStoreAccess.appGroupID)
        guard let data = defaults?.data(forKey: "\(key).\(store)"),
              let feedback = try? JSONDecoder().decode(Self.self, from: data),
              Date.now.timeIntervalSince(feedback.date) < 60
        else { return nil }
        return feedback
    }

    static func record(store: String, succeeded: Bool) {
        let defaults = UserDefaults(suiteName: WidgetStoreAccess.appGroupID)
        let feedback = Self(date: .now, succeeded: succeeded)
        defaults?.set(try? JSONEncoder().encode(feedback), forKey: "\(key).\(store)")
    }
}

struct LogWidgetDrinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Drink"
    static let isDiscoverable = false

    @Parameter(title: "Serving")
    var serving: String

    @Parameter(title: "Journal")
    var store: String

    init() {}

    fileprivate init(serving: DrinkServing, store: String) {
        self.serving = (try? JSONEncoder().encode(serving)).flatMap {
            String(data: $0, encoding: .utf8)
        } ?? ""
        self.store = store
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard !PrivacySettings.hidesDetails(), !PrivacySettings.appLockEnabled(),
              WidgetStoreAccess.activeStoreName() == store else { return .result() }

        do {
            try log()
            DrinkFeedback.record(store: store, succeeded: true)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            DrinkFeedback.record(store: store, succeeded: false)
            WidgetCenter.shared.reloadTimelines(ofKind: QuickDrinksWidget.kind)
        }
        return .result()
    }

    @MainActor
    private func log() throws {
        guard let container = WidgetStoreAccess.makeWritableContainer(expectedStore: store),
              let selection = try? JSONDecoder().decode(DrinkServing.self, from: Data(serving.utf8))
        else { throw DrinkLogError.unavailable }

        let context = ModelContext(container)
        guard try DrinkServing.fetch(from: context).contains(selection),
              WidgetStoreAccess.activeStoreName() == store,
              !PrivacySettings.hidesDetails(), !PrivacySettings.appLockEnabled()
        else { throw DrinkLogError.unavailable }

        context.insert(DoseEntry(
            substance: "Alcohol",
            amount: selection.grams,
            unit: "g",
            route: .oral,
            volumeML: selection.volume,
            abv: selection.abv,
            drinkName: selection.name,
        ))
        try context.save()
        OutsideDoseWrites.record(in: UserDefaults(suiteName: WidgetStoreAccess.appGroupID))
    }

    private enum DrinkLogError: Error {
        case unavailable
    }
}

private struct DrinkWidgetEntry: TimelineEntry {
    var date: Date = .now
    var store: String?
    var servings: [DrinkServing] = []
    var feedback: DrinkFeedback?
    var appearance: DrinkWidgetAppearance = .piru
}

private struct DrinkTimeline: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> DrinkWidgetEntry {
        DrinkWidgetEntry(servings: [
            DrinkServing(name: String(localized: "Beer"), icon: "🍺", volume: 330, abv: 5),
            DrinkServing(name: String(localized: "Wine"), icon: "🍷", volume: 120, abv: 13),
            DrinkServing(name: String(localized: "Cocktail"), icon: "🍸", volume: 150, abv: 10),
        ])
    }

    func snapshot(for configuration: DrinkWidgetConfiguration, in context: Context) async -> DrinkWidgetEntry {
        var entry = context.isPreview ? placeholder(in: context) : currentEntry()
        entry.appearance = configuration.appearance
        return entry
    }

    func timeline(for configuration: DrinkWidgetConfiguration, in _: Context) async -> Timeline<DrinkWidgetEntry> {
        var entry = currentEntry()
        entry.appearance = configuration.appearance
        var entries = [entry]
        if let feedback = entry.feedback {
            var cleared = entry
            cleared.date = feedback.date.addingTimeInterval(60)
            cleared.feedback = nil
            entries.append(cleared)
        }
        return Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(900)))
    }

    private func currentEntry() -> DrinkWidgetEntry {
        guard !PrivacySettings.hidesDetails(), !PrivacySettings.appLockEnabled(),
              let store = WidgetStoreAccess.activeStoreName(),
              let container = WidgetStoreAccess.makeContainer(expectedStore: store)
        else { return DrinkWidgetEntry() }

        let servings = (try? DrinkServing.fetch(from: ModelContext(container))) ?? []
        return DrinkWidgetEntry(store: store, servings: servings, feedback: DrinkFeedback.read(store: store))
    }
}

private struct QuickDrinksView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DrinkWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("My Drinks")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Link(destination: QuickDrinksWidget.otherURL) {
                    Text("Other")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
                .accessibilityLabel(Text("Choose another drink"))
            }
            if entry.servings.isEmpty {
                Link(destination: QuickDrinksWidget.otherURL) {
                    Label(
                        entry.store == nil ? "Open Piru" : "Choose a drink in Piru",
                        systemImage: "plus.circle",
                    )
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 7) {
                    ForEach(Array(entry.servings.prefix(family == .systemSmall ? 1 : 3).enumerated()), id: \.offset) { _, serving in
                        if let store = entry.store {
                            Button(intent: LogWidgetDrinkIntent(serving: serving, store: store)) {
                                card(serving)
                            }
                            .buttonStyle(.plain)
                        } else {
                            card(serving)
                        }
                    }
                }
            }
            if let feedback = entry.feedback {
                if feedback.succeeded {
                    Label("Added at \(feedback.date, format: .dateTime.hour().minute())", systemImage: "checkmark")
                        .foregroundStyle(entry.appearance == .plum ? Color(red: 0.40, green: 0.88, blue: 0.66) : WidgetColors.accent)
                        .font(.caption2.weight(.medium))
                } else {
                    Text("Couldn't add drink")
                        .foregroundStyle(.orange)
                        .font(.caption2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ serving: DrinkServing) -> some View {
        let accent = entry.appearance == .plum ? serving.accent : WidgetColors.accent
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: serving.icon)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Image(systemName: "plus")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(accent)
            Text(serving.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text("\(serving.volume, format: .number.precision(.fractionLength(0 ... 1))) mL")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(accent.opacity(entry.appearance == .plum ? 0.12 : 0.09), in: RoundedRectangle(cornerRadius: 13))
        .contentShape(RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Add \(serving.name), \(serving.volume, format: .number) milliliters"))
    }
}
