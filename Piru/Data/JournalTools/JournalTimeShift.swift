import Foundation

/// Shift Times: a new time for each selected dose.
///
/// Shifting by an amount moves every dose by the same number of seconds. Moving to a date moves
/// every dose by the same number of calendar days, counted from the earliest selected dose's day
/// to the chosen day, so each keeps its time on the clock across a daylight-saving change. A dose
/// with an end time keeps its length.
nonisolated enum JournalTimeShift {
    enum Constants {
        /// The earliest time a dose may be moved to: 1 January 1970, UTC.
        static let earliest = Date(timeIntervalSince1970: 0)
        /// The latest: 1 January 2100, UTC.
        static let latest = Date(timeIntervalSince1970: 4_102_444_800)
        /// A result further than this past now is warned about.
        static let futureMargin: TimeInterval = 60 * 60
    }

    enum Mode: Equatable, Sendable {
        /// Later by `seconds`, or earlier when negative.
        case by(seconds: TimeInterval)
        /// To the day of `date`.
        case toDay(Date)
    }

    struct Change: Identifiable, Sendable {
        let dose: JournalDose
        let timestamp: Date
        let endTime: Date?

        var id: UUID {
            dose.id
        }
    }

    struct Plan: Sendable {
        var changes: [Change] = []
        /// The calendar days a ``Mode/toDay(_:)`` moves by.
        var dayOffset = 0
        /// Results before 1970 or after 2100: the plan can't be applied while there are any.
        var outOfRange = 0
        /// Results more than an hour past now.
        var intoFuture = 0
        var notEditable = 0
        /// Sessions every dose of which moves: their notes can move with them.
        var wholeSessions: Set<UUID> = []

        var canApply: Bool {
            !changes.isEmpty && outOfRange == 0
        }
    }

    static func plan(
        _ doses: [JournalDose], mode: Mode, sessionSizes: [UUID: Int], calendar: Calendar = .current, now: Date = .now,
    ) -> Plan {
        var plan = Plan()
        let editable = doses.filter(\.isEditable)
        plan.notEditable = doses.count - editable.count
        if case let .toDay(day) = mode, let earliest = editable.map(\.timestamp).min() {
            plan.dayOffset = dayOffset(from: earliest, to: day, calendar: calendar)
        }
        for dose in editable {
            guard let timestamp = shifted(dose.timestamp, mode: mode, dayOffset: plan.dayOffset, calendar: calendar) else {
                plan.outOfRange += 1
                continue
            }
            if timestamp == dose.timestamp { continue }
            let endTime = dose.endTime.map { timestamp.addingTimeInterval($0.timeIntervalSince(dose.timestamp)) }
            if timestamp < Constants.earliest || timestamp > Constants.latest || (endTime ?? timestamp) > Constants.latest {
                plan.outOfRange += 1
                continue
            }
            if timestamp > now.addingTimeInterval(Constants.futureMargin) { plan.intoFuture += 1 }
            plan.changes.append(Change(dose: dose, timestamp: timestamp, endTime: endTime))
        }
        plan.wholeSessions = wholeSessions(of: plan.changes, sessionSizes: sessionSizes)
        return plan
    }

    /// The sessions every dose of which `changes` moves, `sessionSizes` holding each session's
    /// dose count.
    static func wholeSessions(of changes: [Change], sessionSizes: [UUID: Int]) -> Set<UUID> {
        var moving: [UUID: Int] = [:]
        for change in changes {
            if let sessionID = change.dose.sessionID { moving[sessionID, default: 0] += 1 }
        }
        return Set(moving.filter { sessionSizes[$0.key] == $0.value }.keys)
    }

    /// `date` moved as `mode` asks, `dayOffset` being the plan's for a ``Mode/toDay(_:)``.
    static func shifted(_ date: Date, mode: Mode, dayOffset: Int, calendar: Calendar) -> Date? {
        switch mode {
        case let .by(seconds): date.addingTimeInterval(seconds)
        case .toDay: calendar.date(byAdding: .day, value: dayOffset, to: date)
        }
    }

    /// Whole calendar days from the day of `start` to the day of `day`.
    static func dayOffset(from start: Date, to day: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: day)).day ?? 0
    }
}
