import Foundation

/// A time of day kept as minutes after midnight, as med reminders store it.
nonisolated enum ClockTime {
    /// Today at `minutes`.
    static func date(_ minutes: Int, calendar: Calendar = .current, now: Date = .now) -> Date {
        calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: now) ?? now
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// "8:00 AM", in the clock the user reads.
    static func text(_ minutes: Int) -> String {
        date(minutes).formatted(date: .omitted, time: .shortened)
    }
}
