import Foundation

/// The active session as the Live Timeline widget draws it, in one file in the
/// App Group container: the effect-curve state of every tracked dose and the
/// Combine Repeated Entries choice.
///
/// The app writes the file whenever the active session changes and deletes it
/// when no session is active (`TimelineWidgetCacheWriter`); the widget reads it
/// through ``read(for:in:)``.
///
/// The file holds journal content, so it follows the journal's rules:
/// - It names the profile it was written for, and a read for any other profile
///   finds nothing. While the decoy journal shows, the profile that shows is
///   the decoy's, so the widget reads the decoy's session or none.
/// - It has one name whichever journal shows, in the folder device backups
///   leave out (``ProfileRegistry/deviceOnlyFolderName``).
/// - With Seal When iPhone Locks on it is sealed with the store
///   (`StoreSeal.journalFiles(container:caches:)`), and on a locked phone it
///   reads as ``Reading/sealed``.
nonisolated struct TimelineWidgetCache: Codable, Equatable {
    /// The widget's kind, the name `WidgetCenter` reloads it by.
    static let widgetKind = "TimelineCurveWidget"
    static let fileName = "timeline-widget.json"
    /// The shape of the file. A file of any other version reads as no session.
    static let formatVersion = 1

    var version = formatVersion
    /// The journal the session belongs to.
    let profileID: UUID
    /// When the app wrote the file.
    let generatedAt: Date
    /// Every tracked dose that draws a curve, one logged for later included.
    let states: [ActiveSubstanceState]
    /// Settings ▸ Journal ▸ Combine Repeated Entries, as the app's graphs read it.
    let stackRedoses: Bool

    /// Whether `other` draws the same widget: everything but the time of writing.
    func showsSame(as other: TimelineWidgetCache) -> Bool {
        version == other.version && profileID == other.profileID
            && states == other.states && stackRedoses == other.stackRedoses
    }

    /// The doses the session holds at `date`: each one short of its end, one
    /// logged for later included, as the app tracks them.
    func states(at date: Date) -> [ActiveSubstanceState] {
        states.filter { date < $0.endDate }
    }

    // MARK: - Reading

    /// What a read of the file found.
    enum Reading: Equatable {
        /// The active session of the profile asked for.
        case session(TimelineWidgetCache)
        /// No session to show: no file, a file that does not decode as this
        /// version, or one written for another profile.
        case nothing
        /// The file exists and iOS refuses to open it: the journal is sealed
        /// and the phone locked, or the phone has yet to be unlocked since it
        /// started.
        case sealed
    }

    static func file(in container: URL = ProfileRegistry.containerURL) -> URL {
        ProfileRegistry.deviceOnlyFolder(in: container).appendingPathComponent(fileName)
    }

    /// The active session of `profileID`, by default the profile that shows.
    static func read(
        for profileID: UUID = ProfileRegistry.activeProfileID(),
        in container: URL = ProfileRegistry.containerURL,
    ) -> Reading {
        let url = file(in: container)
        guard let data = try? Data(contentsOf: url) else {
            return FileManager.default.fileExists(atPath: url.path) ? .sealed : .nothing
        }
        guard let cache = try? JSONDecoder().decode(TimelineWidgetCache.self, from: data),
              cache.version == formatVersion, cache.profileID == profileID
        else { return .nothing }
        return .session(cache)
    }
}

/// When the Live Timeline widget draws itself again.
nonisolated enum TimelineWidgetSchedule {
    /// How often the widget is drawn while a dose is running, between phase changes.
    static let interval: TimeInterval = 15 * 60
    /// The most entries one timeline holds. A session with more ahead of it is
    /// cut there (``Plan/isCutShort``).
    static let entryLimit = 64

    /// The dates one timeline draws the widget at.
    struct Plan: Equatable {
        /// Ascending, the first the present. In a whole plan the last is the
        /// end of the session, where the widget shows nothing active.
        let dates: [Date]
        /// Whether the session runs on past the last date, so the timeline is
        /// asked for again when it reaches it. A whole plan needs no reload
        /// until the app writes a change.
        let isCutShort: Bool
    }

    /// The plan for `states` from `now`: the present, each dose logged for
    /// later starting, each phase change ahead, every ``interval`` while a dose
    /// is running, and the end of the last dose. With nothing ahead it is the
    /// present alone.
    static func plan(for states: [ActiveSubstanceState], from now: Date) -> Plan {
        let live = states.filter { $0.endDate > now }
        guard let end = live.map(\.endDate).max() else { return Plan(dates: [now], isCutShort: false) }

        var changes: Set<Date> = []
        for state in live {
            if state.doseTimestamp > now { changes.insert(state.doseTimestamp) }
            for change in state.phaseChangeDates where change > now && change < end {
                changes.insert(change)
            }
        }
        var dates = changes
        dates.insert(now)
        for tick in ticks(from: now, while: live) {
            // A tick beside a change would draw the same picture twice.
            let besideChange = changes.contains { abs($0.timeIntervalSince(tick)) < Limits.minimumGap }
            if !besideChange { dates.insert(tick) }
        }

        let ordered = dates.sorted()
        // Fewer dates than the limit means the ticks ran to the end of the session.
        guard ordered.count < entryLimit else {
            return Plan(dates: Array(ordered.prefix(entryLimit)), isCutShort: true)
        }
        return Plan(dates: ordered + [end], isCutShort: false)
    }

    /// The marks every ``interval`` after `now` that fall while a dose of
    /// `live` is running, earliest first, at most ``entryLimit`` of them.
    private static func ticks(from now: Date, while live: [ActiveSubstanceState]) -> [Date] {
        var ticks: [Date] = []
        // The number of the next mark, counted in doubles: a date far enough
        // ahead has a count no integer holds.
        var step = 1.0
        for state in live.sorted(by: { $0.doseTimestamp < $1.doseTimestamp }) {
            step = max(step, (state.doseTimestamp.timeIntervalSince(now) / interval).rounded(.up))
            while ticks.count < entryLimit {
                let tick = now.addingTimeInterval(step * interval)
                guard tick < state.endDate else { break }
                ticks.append(tick)
                step += 1
            }
        }
        return ticks
    }

    private enum Limits {
        /// A tick closer than this to a phase change is left to the change.
        static let minimumGap: TimeInterval = 60
    }
}
