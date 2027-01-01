import Foundation

/// Which doses a tool works on: one substance or all of them, optionally one of its units, and
/// optionally a range of days, both ends included.
nonisolated struct JournalSelection: Equatable, Sendable {
    /// ``JournalSubstance/id``; `nil` is every substance.
    var substanceKey: String?
    /// One unit spelling of the substance; `nil` is any.
    var unit: String?
    /// The first and last day, both included; `nil` is the whole journal.
    var days: ClosedRange<Date>?

    /// Whether `dose` is selected, the days read in `calendar`.
    func matches(_ dose: JournalDose, calendar: Calendar) -> Bool {
        matches(dose, within: interval(in: calendar))
    }

    /// The doses of `doses` it selects, in their order.
    func filter(_ doses: [JournalDose], calendar: Calendar = .current) -> [JournalDose] {
        let window = interval(in: calendar)
        return doses.filter { matches($0, within: window) }
    }

    private func matches(_ dose: JournalDose, within interval: DateInterval?) -> Bool {
        if let substanceKey, dose.substanceKey != substanceKey { return false }
        if let unit, dose.unit != unit { return false }
        if let interval, dose.timestamp < interval.start || dose.timestamp >= interval.end { return false }
        return true
    }

    /// From the start of the first day to the start of the day after the last.
    func interval(in calendar: Calendar) -> DateInterval? {
        guard let days else { return nil }
        let start = calendar.startOfDay(for: days.lowerBound)
        let lastDay = calendar.startOfDay(for: days.upperBound)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay.addingTimeInterval(24 * 60 * 60)
        return DateInterval(start: start, end: max(start, end))
    }
}
