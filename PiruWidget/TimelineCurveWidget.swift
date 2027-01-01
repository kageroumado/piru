import SwiftUI
import WidgetKit

// MARK: - Live Timeline Widget

/// The active session's effect curves with a line at the present, and in the
/// large family each substance's phase and the time its next one begins.
///
/// It reads the session from the file the app keeps for it
/// (``TimelineWidgetCache``) and opens no store.
struct TimelineCurveWidget: Widget {
    let kind = TimelineWidgetCache.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TimelineCurveProvider()) { entry in
            WidgetDetails(hidden: entry.hiddenSummary) {
                TimelineCurveView(entry: entry)
            }
            .widgetURL(entry.states.isEmpty ? nil : Links.currentSession)
            .containerBackground(for: .widget) {
                WidgetBackground()
            }
        }
        .configurationDisplayName("Live Timeline")
        .description("See where you are on your current session's curves.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }

    private enum Links {
        /// The app's "open the current session" link.
        static let currentSession = URL(string: "piru://day")
    }
}

// MARK: - Entry

struct TimelineCurveEntry: TimelineEntry {
    let date: Date
    /// The doses short of their end at ``date``. Empty when nothing is active.
    let states: [ActiveSubstanceState]
    let stackRedoses: Bool

    /// One substance of the session: the phase it is in at the entry's date
    /// and the next one ahead of it.
    struct Row: Identifiable {
        /// The substance's canonical name, lowercased.
        let id: String
        let name: String
        let tint: P3Color
        let phase: DosePhase
        let next: LiveActivitySummary.Transition?
    }

    /// The session's substances in the order they were first taken, each
    /// redose folded into its substance's row.
    var rows: [Row] {
        var order: [String] = []
        var doses: [String: [ActiveSubstanceState]] = [:]
        for state in states.sorted(by: { $0.doseTimestamp < $1.doseTimestamp }) {
            let key = state.canonicalName.lowercased()
            if doses[key] == nil { order.append(key) }
            doses[key, default: []].append(state)
        }
        return order.compactMap { key in
            guard let group = doses[key], let first = group.first,
                  let current = LiveActivitySummary.currentPhase(in: group, asOf: date)
            else { return nil }
            // Doses logged under one title keep it (a brand); mixed titles
            // fall back to the substance they share.
            let titles = Set(group.map(\.substanceName))
            return Row(
                id: key,
                name: titles.count == 1 ? first.substanceName : first.canonicalName,
                tint: current.tint,
                phase: current.phase,
                next: LiveActivitySummary.nextTransition(in: group, asOf: date),
            )
        }
    }
}

// MARK: - Provider

struct TimelineCurveProvider: TimelineProvider {
    func placeholder(in _: Context) -> TimelineCurveEntry {
        Self.sample
    }

    func getSnapshot(in context: Context, completion: @escaping (TimelineCurveEntry) -> Void) {
        let now = Date.now
        guard case let .session(cache) = TimelineWidgetCache.read(), !cache.states(at: now).isEmpty else {
            // The widget gallery shows what the widget is for.
            completion(context.isPreview ? Self.sample : Self.entry(of: nil, at: now))
            return
        }
        completion(Self.entry(of: cache, at: now))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<TimelineCurveEntry>) -> Void) {
        // The app may have switched language since this process started.
        AppLanguageRuntime.applyMirroredChoice()
        let now = Date.now
        switch TimelineWidgetCache.read() {
        case let .session(cache):
            let plan = TimelineWidgetSchedule.plan(for: cache.states, from: now)
            let entries = plan.dates.map { Self.entry(of: cache, at: $0) }
            // A whole plan ends on the empty state, which stands until the app
            // writes the next session and reloads this widget.
            completion(Timeline(entries: entries, policy: plan.isCutShort ? .atEnd : .never))
        case .nothing:
            completion(Timeline(entries: [Self.entry(of: nil, at: now)], policy: .never))
        case .sealed:
            // Nothing tells a widget the phone was unlocked.
            let retry = now.addingTimeInterval(TimelineWidgetSchedule.interval)
            completion(Timeline(entries: [Self.entry(of: nil, at: now)], policy: .after(retry)))
        }
    }

    private static func entry(of cache: TimelineWidgetCache?, at date: Date) -> TimelineCurveEntry {
        TimelineCurveEntry(date: date, states: cache?.states(at: date) ?? [], stackRedoses: cache?.stackRedoses ?? true)
    }

    /// One dose near its peak, for the placeholder and the widget gallery.
    private static var sample: TimelineCurveEntry {
        let state = ActiveSubstanceState(
            substanceName: "Caffeine",
            tint: P3Color(red: 0.898, green: 0.498, blue: 0.485),
            doseTimestamp: Date.now.addingTimeInterval(-Sample.minutesIn * 60),
            amount: 200,
            unit: "mg",
            route: "Oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 45,
            peakEndMinutes: 150,
            offsetEndMinutes: 300,
            afterglowEndMinutes: nil,
            totalMinutes: 300,
            doseIntensity: 0.6,
        )
        return TimelineCurveEntry(date: .now, states: [state], stackRedoses: true)
    }

    private enum Sample {
        static let minutesIn: Double = 70
    }
}

// MARK: - View

struct TimelineCurveView: View {
    let entry: TimelineCurveEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.states.isEmpty {
            NoSessionView()
        } else {
            VStack(alignment: .leading, spacing: Metrics.spacing) {
                // The curve takes the height the lines under it leave.
                SessionCurve(states: entry.states, date: entry.date, stackRedoses: entry.stackRedoses)
                if family == .systemLarge {
                    SubstanceRows(rows: entry.rows)
                } else {
                    SessionPhaseRow(
                        current: LiveActivitySummary.currentPhase(in: entry.states, asOf: entry.date),
                        next: LiveActivitySummary.nextTransition(in: entry.states, asOf: entry.date),
                    )
                }
            }
            .padding(2)
        }
    }

    private enum Metrics {
        static let spacing: CGFloat = 6
    }
}

private struct NoSessionView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "pill")
                .font(.title2)
                .foregroundStyle(WidgetColors.accent)
                .accessibilityHidden(true)
            Text("No active session")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The curves with the now line on them.
private struct SessionCurve: View {
    let states: [ActiveSubstanceState]
    let date: Date
    let stackRedoses: Bool

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let heightLimit = family == .systemLarge ? Metrics.largeLimit : Metrics.mediumLimit
        TimelineGraphView(
            substances: states,
            currentTime: date,
            compact: true,
            stackRedoses: stackRedoses,
            // The moving line is cut out of system progress bars by their
            // color. A tinted or vibrant widget is drawn in one color, so
            // there the canvas marks the present, at the entry's date.
            timeDrivenNow: renderingMode == .fullColor,
            nowLineStyle: NowLineStyle(color: .primary, reach: heightLimit),
            synchronous: true,
        )
        .frame(maxWidth: .infinity, minHeight: Metrics.minimumHeight, maxHeight: heightLimit)
    }

    private enum Metrics {
        static let minimumHeight: CGFloat = 44
        /// Taller than the widget of each family on any device: the height
        /// the now line is drawn to.
        static let mediumLimit: CGFloat = 200
        static let largeLimit: CGFloat = 420
    }
}

/// The medium family's one line under the curve: the session's phase, and the
/// next phase with the time it begins.
private struct SessionPhaseRow: View {
    let current: LiveActivitySummary.CurrentPhase?
    let next: LiveActivitySummary.Transition?

    var body: some View {
        HStack(spacing: 6) {
            if let current {
                Circle()
                    .fill(current.tint.color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(current.phase.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let next {
                NextPhaseMark(transition: next)
            }
        }
    }
}

/// The large family's list: a row for each substance, as many as fit.
private struct SubstanceRows: View {
    let rows: [TimelineCurveEntry.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.prefix(Limits.rows)) { row in
                SubstanceRow(row: row)
            }
            if rows.count > Limits.rows {
                Text("+\(rows.count - Limits.rows) more")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private enum Limits {
        static let rows = 4
    }
}

private struct SubstanceRow: View {
    let row: TimelineCurveEntry.Row

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(row.tint.color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(verbatim: row.name)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(row.phase.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            if let next = row.next {
                NextPhaseMark(transition: next)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// An upcoming phase as its glyph and the clock time it begins, as on the
/// Live Activity. A time holds still; a countdown redraws every second.
private struct NextPhaseMark: View {
    let transition: LiveActivitySummary.Transition

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: transition.phase.symbolName)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(transition.tint.color)
                .accessibilityHidden(true)
            Text(transition.date, style: .time)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .layoutPriority(2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(transition.phase.title))
        .accessibilityValue(Text(transition.date, style: .time))
    }
}
