import Foundation

/// The tray-wide "When" — the *only* time control in the quick-log flow,
/// applied to every staged dose. Offsets resolve at commit time, so a tray
/// left open doesn't drift. A staggered stack is two commits.
enum TrayTime: Equatable {
    case now
    case offset(minutes: Int)
    case custom(Date)

    var isNow: Bool {
        self == .now
    }

    var resolved: Date {
        switch self {
        case .now: .now
        case let .offset(minutes): .now.addingTimeInterval(-Double(minutes) * 60)
        case let .custom(date): date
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

    /// Short label for the When chip.
    var chipLabel: String {
        switch self {
        case .now:
            String(localized: "Now")
        case let .offset(minutes):
            Self.offsetLabel(minutes: minutes)
        case let .custom(date):
            date.formatted(
                Calendar.current.isDateInToday(date)
                    ? .dateTime.hour().minute()
                    : .dateTime.month(.abbreviated).day().hour().minute(),
            )
        }
    }
}
