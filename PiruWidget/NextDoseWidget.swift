import SwiftData
import SwiftUI
import WidgetKit

// MARK: - Next Dose Countdown Widget

struct NextDoseWidget: Widget {
    let kind = "NextDoseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextDoseProvider()) { entry in
            WidgetDetails(hidden: entry.hiddenSummary) {
                NextDoseView(entry: entry)
            }
            .containerBackground(for: .widget) {
                NextDoseBackground()
            }
        }
        .configurationDisplayName("Next Dose")
        .description("Countdown to your next scheduled med.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

private struct NextDoseBackground: View {
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            WidgetBackground()
        default:
            Color.clear
        }
    }
}

// MARK: - Entry

struct NextDoseEntry: TimelineEntry {
    let date: Date
    let nextSlot: NextSlotSnapshot?
    let totalCount: Int
}

struct NextSlotSnapshot {
    let name: String
    let doseText: String
    let dueDate: Date
    let isDueNow: Bool
}

// MARK: - Provider

struct NextDoseProvider: TimelineProvider {
    func placeholder(in _: Context) -> NextDoseEntry {
        let due = Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: .now) ?? .now
        return NextDoseEntry(
            date: .now,
            nextSlot: NextSlotSnapshot(name: "Sertraline", doseText: "50 mg", dueDate: due, isDueNow: false),
            totalCount: 3,
        )
    }

    func getSnapshot(in _: Context, completion: @escaping (NextDoseEntry) -> Void) {
        let now = Date.now
        completion(StoreSnapshot.load().map { $0.makeEntry(at: now) } ?? .empty(at: now))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<NextDoseEntry>) -> Void) {
        // The app may have switched language since this process started.
        AppLanguageRuntime.applyMirroredChoice()
        let now = Date.now
        let calendar = Calendar.current
        // One container and one item fetch per timeline; each entry only
        // fetches its own day's doses.
        guard let store = StoreSnapshot.load() else {
            completion(Timeline(entries: [.empty(at: now)], policy: .atEnd))
            return
        }

        let first = store.makeEntry(at: now)
        var entries = [first]
        if let dueDate = first.nextSlot?.dueDate, dueDate > now {
            entries.append(store.makeEntry(at: dueDate))
        }
        // The next journal day's start, when tomorrow's list begins.
        let today = calendar.journalDay(for: now)
        entries.append(store.makeEntry(at: calendar.journalDayStart(of: calendar.journalDay(after: today))))

        completion(Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .atEnd))
    }
}

private extension NextDoseEntry {
    static func empty(at date: Date) -> NextDoseEntry {
        NextDoseEntry(date: date, nextSlot: nil, totalCount: 0)
    }
}

/// The store state a timeline reads, opened once: the scheduled items, the
/// display-name overrides, and a context for each entry's day of doses. It
/// holds the container because a context does not keep it alive.
private struct StoreSnapshot {
    let container: ModelContainer
    let context: ModelContext
    let items: [DailyDoseItem]
    let displayNames: [String: String]

    static func load() -> StoreSnapshot? {
        guard let container = WidgetStoreAccess.makeContainer() else { return nil }
        let context = ModelContext(container)
        let items = (try? context.fetch(
            FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]),
        )) ?? []
        let displayNames = (
            UserDefaults(suiteName: WidgetStoreAccess.appGroupID)?
                .dictionary(forKey: "piru.substanceDisplayNames.v1") as? [String: String],
        ) ?? [:]
        return StoreSnapshot(container: container, context: context, items: items, displayNames: displayNames)
    }

    /// The entry for the journal day `date` falls in, its doses each placed
    /// by the clock of the zone they were logged in.
    func makeEntry(at date: Date) -> NextDoseEntry {
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let day = calendar.journalDay(for: date, boundaryHour: boundaryHour)
        let window = calendar.doseFetchWindow(forJournalDay: day, boundaryHour: boundaryHour)
        let windowStart = window.start, windowEnd = window.end
        let todayEntries = ((try? context.fetch(
            FetchDescriptor<DoseEntry>(
                predicate: #Predicate { $0.timestamp >= windowStart && $0.timestamp < windowEnd },
                sortBy: [SortDescriptor(\.timestamp)],
            ),
        )) ?? []).filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == day }
        func journal(_ minutes: Int) -> Int {
            Calendar.journalMinutes(ofSlot: minutes, boundaryHour: boundaryHour)
        }

        var slots: [(name: String, doseText: String, timeMinutes: Int?, taken: Bool)] = []
        let products = MedSchedule.productMeds()
        for item in items where !item.isAsNeeded {
            guard MedSchedule.isDue(
                startDate: item.startDate, frequency: item.frequency,
                frequencyDays: item.frequencyDays, intervalDays: item.frequencyIntervalDays, on: day,
            ) else { continue }

            let times = item.reminderTimesMinutes.sorted { journal($0) < journal($1) }
            let matchedDoses = todayEntries
                .filter { entry in
                    MedSchedule.matches(
                        entryKey: entry.identityKey, entryName: entry.substance, entryCombination: entry.combinationName,
                        entryRoute: entry.route,
                        itemKey: item.identityKey, itemName: item.substance, itemRoute: item.route, products: products,
                    )
                }
                .map { (minutes: $0.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: $0.medSlotMinutes) }
            let takenSet = MedSchedule.takenSlots(times, doses: matchedDoses, boundaryHour: boundaryHour)
            let expected = max(1, times.count)
            let name = item.productName
                ?? displayNames[item.substance.lowercased()]
                ?? item.substance
            for index in 0 ..< expected {
                let timeMinutes = times.indices.contains(index) ? times[index] : nil
                let isTaken = timeMinutes.map { takenSet.contains($0) } ?? !matchedDoses.isEmpty
                slots.append((
                    name: name,
                    doseText: "\(item.amount.doseFormatted) \(item.unit)",
                    timeMinutes: timeMinutes,
                    taken: isTaken,
                ))
            }
        }

        let nowMinutes = TodayMedsEntry.minutesOfDay(date)

        let nextUntaken = slots
            .filter { !$0.taken && $0.timeMinutes != nil }
            .sorted { journal($0.timeMinutes ?? 0) < journal($1.timeMinutes ?? 0) }
            .first { journal($0.timeMinutes ?? 0) >= nowMinutes }
            ?? slots.first { !$0.taken && $0.timeMinutes != nil }

        let snapshot: NextSlotSnapshot? = nextUntaken.flatMap { slot in
            guard let minutes = slot.timeMinutes else { return nil }
            return NextSlotSnapshot(
                name: slot.name,
                doseText: slot.doseText,
                dueDate: calendar.date(ofSlot: minutes, inJournalDay: day, boundaryHour: boundaryHour),
                isDueNow: journal(minutes) <= nowMinutes,
            )
        }

        return NextDoseEntry(
            date: date,
            nextSlot: snapshot,
            totalCount: slots.count,
        )
    }
}

// MARK: - Views

private struct NextDoseView: View {
    let entry: NextDoseEntry
    @Environment(\.widgetFamily) var family

    /// Whether to lead with "Due now" instead of a live countdown. The countdown
    /// range `entry.date ... slot.dueDate` traps when `dueDate` has already
    /// passed — a clock/timezone edge the provider's minute-granular `isDueNow`
    /// can miss — so an elapsed `dueDate` also reads as due, and the range the
    /// views build is never reversed.
    private var slotIsDue: Bool {
        guard let slot = entry.nextSlot else { return false }
        return slot.isDueNow || slot.dueDate <= entry.date
    }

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
                Image(systemName: "timer")
                    .foregroundStyle(WidgetColors.accent)
                    .accessibilityHidden(true)
                Text("Next Dose")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if let slot = entry.nextSlot {
                Text(slot.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(slot.doseText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if slotIsDue {
                    Text("Due now")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WidgetColors.accent)
                } else {
                    Text(timerInterval: entry.date ... slot.dueDate, countsDown: true)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(WidgetColors.accent)
                }
            } else if entry.totalCount > 0 {
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("All taken")
                    .font(.subheadline.weight(.medium))
                Spacer()
            } else {
                Spacer()
                Text("No meds today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var circularView: some View {
        if let slot = entry.nextSlot {
            if slotIsDue {
                VStack(spacing: 2) {
                    Image(systemName: "pill")
                        .accessibilityHidden(true)
                    Text("Due")
                        .font(.caption.weight(.semibold))
                }
            } else {
                VStack(spacing: 2) {
                    Text(timerInterval: entry.date ... slot.dueDate, countsDown: true)
                        .font(.headline.monospacedDigit())
                        .minimumScaleFactor(0.6)
                    Image(systemName: "pill")
                        .font(.caption2)
                        .accessibilityHidden(true)
                }
            }
        } else if entry.totalCount > 0 {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "pill")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var rectangularView: some View {
        if let slot = entry.nextSlot {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(slot.doseText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if slotIsDue {
                    Text("Due now")
                        .font(.caption.weight(.bold))
                } else {
                    Text(timerInterval: entry.date ... slot.dueDate, countsDown: true)
                        .font(.headline.monospacedDigit())
                        .minimumScaleFactor(0.6)
                }
            }
        } else if entry.totalCount > 0 {
            Label("All taken", systemImage: "checkmark.circle")
                .font(.headline)
        } else {
            Label("No meds today", systemImage: "pill")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
    }
}
