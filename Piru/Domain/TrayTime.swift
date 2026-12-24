import Foundation

/// The tray-wide "When" — the *only* time control in the quick-log flow,
/// applied to every staged dose. Relative offsets and durations resolve at
/// commit time, so a tray left open doesn't drift. A staggered stack is two
/// commits.
enum TrayTime: Equatable {
    case now
    case offset(minutes: Int)
    case custom(Date)
    /// Consumed steadily starting now over `minutes` (`[now, now + minutes]`).
    case over(minutes: Int)
    /// Consumed steadily over the last `minutes`, ending now (`[now - minutes, now]`).
    case overLast(minutes: Int)
    /// Consumed steadily across a chosen `[start, end]` window (`end > start`).
    case range(start: Date, end: Date)

    var isNow: Bool {
        self == .now
    }

    var isDuration: Bool {
        switch self {
        case .over, .overLast, .range: true
        case .now, .offset, .custom: false
        }
    }

    /// Resolves both start and optional end from a single clock read so a
    /// duration preset never drifts between `start` and `end`.
    func resolvedSpan(now: Date = .now) -> (start: Date, end: Date?) {
        switch self {
        case .now:
            (now, nil)
        case let .offset(minutes):
            (now.addingTimeInterval(-Double(minutes) * 60), nil)
        case let .custom(date):
            (date, nil)
        case let .over(minutes):
            (now, now.addingTimeInterval(Double(minutes) * 60))
        case let .overLast(minutes):
            (now.addingTimeInterval(-Double(minutes) * 60), now)
        case let .range(start, end):
            (start, end > start ? end : nil)
        }
    }

    var resolved: Date {
        resolvedSpan().start
    }

    var resolvedEnd: Date? {
        resolvedSpan().end
    }

    /// "45 min", "2h", "1h 30m", "1 day".
    static func spanLabel(minutes: Int) -> String {
        let clamped = max(1, minutes)
        let hours = clamped / 60
        let rest = clamped % 60
        return switch (hours, rest) {
        case (24, 0): String(localized: "1 day")
        case (0, _): String(localized: "\(clamped) min")
        case (_, 0): String(localized: "\(hours)h")
        default: String(localized: "\(hours)h \(rest)m")
        }
    }

    /// "45 min ago", "2h ago", "1h 30m ago"; a full day, the longest preset
    /// (``DoseTimeDefaults/range``), reads "1 day ago".
    static func offsetLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return switch (hours, rest) {
        case (24, 0): String(localized: "1 day ago")
        case (0, _): String(localized: "\(minutes) min ago")
        case (_, 0): String(localized: "\(hours)h ago")
        default: String(localized: "\(hours)h \(rest)m ago")
        }
    }

    /// "Next 30 min", "Next 1h", "Next 1h 30m", "Next 1 day" — explicit forward
    /// direction for duration shortcuts starting now.
    static func nextLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return switch (hours, rest) {
        case (24, 0): String(localized: "Next 1 day")
        case (0, _): String(localized: "Next \(minutes) min")
        case (_, 0): String(localized: "Next \(hours)h")
        default: String(localized: "Next \(hours)h \(rest)m")
        }
    }

    /// "Over 30 min", "Over 1h", "Over 1h 30m", "Over 1 day".
    static func overLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return switch (hours, rest) {
        case (24, 0): String(localized: "Over 1 day")
        case (0, _): String(localized: "Over \(minutes) min")
        case (_, 0): String(localized: "Over \(hours)h")
        default: String(localized: "Over \(hours)h \(rest)m")
        }
    }

    /// "Last 30 min", "Last 1h", "Last 1h 30m", "Last 1 day".
    static func overLastLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return switch (hours, rest) {
        case (24, 0): String(localized: "Last 1 day")
        case (0, _): String(localized: "Last \(minutes) min")
        case (_, 0): String(localized: "Last \(hours)h")
        default: String(localized: "Last \(hours)h \(rest)m")
        }
    }

    /// Compact inline phrase for rows and cards ("over 30m", "over 1h 30m").
    static func overCompact(duration: TimeInterval) -> String {
        String(localized: "over \(duration.durationHM)")
    }

    /// Short label for the When chip.
    var chipLabel: String {
        switch self {
        case .now:
            return String(localized: "Now")
        case let .offset(minutes):
            return Self.offsetLabel(minutes: minutes)
        case let .custom(date):
            return date.formatted(
                Calendar.current.isDateInToday(date)
                    ? .dateTime.hour().minute()
                    : .dateTime.month(.abbreviated).day().hour().minute(),
            )
        case let .over(minutes):
            return Self.nextLabel(minutes: minutes)
        case let .overLast(minutes):
            return Self.overLastLabel(minutes: minutes)
        case let .range(start, end):
            let calendar = Calendar.current
            let clock = Date.FormatStyle.dateTime.hour().minute()
            let dayClock = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
            let startText = calendar.isDateInToday(start) ? start.formatted(clock) : start.formatted(dayClock)
            let endText = calendar.isDate(start, inSameDayAs: end) ? end.formatted(clock) : end.formatted(dayClock)
            return "\(startText) – \(endText)"
        }
    }
}
