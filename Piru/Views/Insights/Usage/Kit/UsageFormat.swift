import Foundation

/// The words the Usage sections share for times, spans and amounts, so "4h 7m"
/// and "131 days" read the same on every card.
enum UsageFormat {
    /// A day with no daylight-saving change in any zone, to hang clock times on.
    private static let referenceDay: Date = {
        let calendar = Calendar.current
        return calendar.date(from: DateComponents(year: 2_001, month: 1, day: 10)) ?? Date(timeIntervalSince1970: 0)
    }()

    /// The time of day `hours` after the journal day begins at `firstHour`: "1:23 PM".
    static func clock(_ hours: Double, firstHour: Int) -> String {
        referenceDay
            .addingTimeInterval((Double(firstHour) + hours) * 3_600)
            .formatted(date: .omitted, time: .shortened)
    }

    /// The hour that column `column` of a journal-clock grid stands for: "4 PM".
    static func hour(column: Int, firstHour: Int) -> String {
        referenceDay
            .addingTimeInterval(Double((firstHour + column) % 24) * 3_600)
            .formatted(.dateTime.hour())
    }

    /// The hour `column` covers, start to end: "4 PM to 5 PM".
    static func hourSpan(column: Int, firstHour: Int) -> String {
        String(localized: "\(hour(column: column, firstHour: firstHour)) to \(hour(column: column + 1, firstHour: firstHour))")
    }

    /// A length of time in its two largest units: "4h 7m", "1d 2h".
    static func duration(minutes: Double) -> String {
        Duration.seconds((max(minutes, 0) * 60).rounded())
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    /// Whole hours on an axis: "0h", "2h".
    static func hours(_ count: Int) -> String {
        Duration.seconds(Double(count) * 3_600)
            .formatted(.units(allowed: [.hours], width: .narrow))
    }

    /// A count of days in the language's own plural: "1 day", "131 days".
    static func days(_ count: Int) -> String {
        Duration.seconds(Double(count) * 86_400)
            .formatted(.units(allowed: [.days], width: .wide))
    }

    /// An amount with its unit: "2 g".
    static func amount(_ value: Double, unit: String) -> String {
        "\(value.doseFormatted) \(unit)"
    }

    /// A weekday's short name ("Fri") from its component (1 = Sunday).
    static func weekday(_ component: Int, wide: Bool = false) -> String {
        let symbols = wide ? Calendar.current.standaloneWeekdaySymbols : Calendar.current.shortStandaloneWeekdaySymbols
        return symbols.indices.contains(component - 1) ? symbols[component - 1] : "?"
    }

    /// A journal day as "Sat, Jul 19".
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// A signed change in beats per minute: "+14 bpm".
    static func bpm(_ delta: Double) -> String {
        let rounded = Int(delta.rounded())
        let signed = rounded > 0 ? "+\(rounded)" : "\(rounded)"
        return String(localized: "\(signed) bpm")
    }
}

/// Where the month or week labels of a day axis sit.
nonisolated struct UsageDayTick: Hashable, Sendable {
    /// Journal days from the axis start.
    let day: Int
    let label: String

    /// At most six ticks across `dayCount` days from `firstDay`: week starts
    /// on a range of a few weeks, month starts beyond.
    static func ticks(firstDay: Date, dayCount: Int, calendar: Calendar) -> [UsageDayTick] {
        guard dayCount > 1 else { return [] }
        var ticks: [UsageDayTick] = []
        if dayCount <= 45 {
            let stride = dayCount <= 10 ? 2 : 7
            for day in Swift.stride(from: 0, to: dayCount, by: stride) {
                let date = calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay
                ticks.append(UsageDayTick(day: day, label: date.formatted(.dateTime.month(.abbreviated).day())))
            }
        } else {
            var cursor = calendar.dateInterval(of: .month, for: firstDay)?.start ?? firstDay
            let last = calendar.date(byAdding: .day, value: dayCount - 1, to: firstDay) ?? firstDay
            var months: [Date] = []
            while cursor <= last, months.count < 600 {
                if cursor >= firstDay { months.append(cursor) }
                guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
                cursor = next
            }
            let step = max(1, Int((Double(months.count) / 6).rounded(.up)))
            let spansYears = months.count > 12
            for (position, month) in months.enumerated() where position % step == 0 {
                let day = calendar.dateComponents([.day], from: firstDay, to: month).day ?? 0
                let label = spansYears
                    ? month.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
                    : month.formatted(.dateTime.month(.abbreviated))
                ticks.append(UsageDayTick(day: day, label: label))
            }
        }
        return ticks
    }
}
