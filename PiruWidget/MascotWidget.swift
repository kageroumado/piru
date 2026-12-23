import ImageIO
import SwiftUI
import WidgetKit

/// Piru on the Home Screen, dressed as they are in the app and asleep at night.
///
/// It shows Piru and nothing else: no count, no reminder, nothing about a
/// journal, so there is nothing for Hide Details to hide.
struct MascotWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MascotWidgetFiles.widgetKind, provider: MascotProvider()) { entry in
            MascotWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
                .widgetURL(URL(string: "piru://diary"))
        }
        .configurationDisplayName(Text(verbatim: "Piru"))
        .description("Piru, dressed as you left them.")
        .supportedFamilies([.systemSmall, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct MascotEntry: TimelineEntry {
    let date: Date
    let isAsleep: Bool
}

struct MascotProvider: TimelineProvider {
    func placeholder(in _: Context) -> MascotEntry {
        MascotEntry(date: .now, isAsleep: false)
    }

    func getSnapshot(in _: Context, completion: @escaping (MascotEntry) -> Void) {
        completion(MascotEntry(date: .now, isAsleep: MascotWidgetFiles.isAsleep(at: .now)))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<MascotEntry>) -> Void) {
        let calendar = Calendar.current, now = Date.now
        // Now, and the next two times Piru falls asleep or wakes. The app
        // reloads the widget whenever Piru changes clothes.
        let turns = [MascotWidgetFiles.sleepHours.from, MascotWidgetFiles.sleepHours.to]
            .compactMap { calendar.nextDate(after: now, matching: DateComponents(hour: $0, minute: 0), matchingPolicy: .nextTime) }
            .sorted()
        completion(Timeline(
            entries: ([now] + turns).map { MascotEntry(date: $0, isAsleep: MascotWidgetFiles.isAsleep(at: $0, calendar: calendar)) },
            policy: .atEnd,
        ))
    }
}

private struct MascotWidgetView: View {
    let entry: MascotEntry
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let url = MascotWidgetFiles.url(asleep: entry.isAsleep, dark: colorScheme == .dark), let picture = Self.picture(at: url) {
            Image(decorative: picture, scale: 1)
                .resizable()
                .scaledToFill()
                .accessibilityLabel(Text(verbatim: "Piru"))
        } else {
            VStack(spacing: 6) {
                Image(systemName: "pill").font(.title2)
                Text("Open Piru once to see them here").font(.caption).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .padding()
        }
    }

    private static func picture(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
