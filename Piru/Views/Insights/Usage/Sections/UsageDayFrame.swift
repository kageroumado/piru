import Foundation

/// The journal days a range spans: what a chart drawn across them needs to
/// place a day and name it.
struct UsageDayFrame {
    let firstDay: Date
    let dayCount: Int
    let calendar: Calendar
    let ticks: [UsageDayTick]

    init(_ insights: UsageInsights) {
        firstDay = insights.firstDay
        dayCount = insights.dayCount
        calendar = insights.calendar
        ticks = UsageDayTick.ticks(firstDay: insights.firstDay, dayCount: insights.dayCount, calendar: insights.calendar)
    }

    /// The calendar date of journal day `day`.
    func date(ofDay day: Int) -> Date {
        calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay.addingTimeInterval(Double(day) * 86_400)
    }
}
