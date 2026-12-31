import Foundation

/// A journal search query read as dates: a year ("2025"), a month in the app's
/// language or in English, alone or with a year ("December", "dec",
/// "Dec 2025"), or a date written the way the app's locale prints one
/// ("December 25", "12/25/2025", "2025年12月"). The fields it names must match
/// and the rest match any value, so "December" is every December.
///
/// A printed date is taken only when printing what was parsed gives the query
/// back. Foundation's parsing is lenient: it reads "december 2025" as a month
/// and a day and "1/2" as January 2, and half a tablet is not a date.
nonisolated struct JournalDateQuery: Equatable, Sendable {
    let year: Int?
    let month: Int?
    let day: Int?

    init(year: Int? = nil, month: Int? = nil, day: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Reads `text` as dates, or `nil` when it names none. Month names are
    /// looked up in `locale` and in English, printed dates in `locale` alone.
    init?(_ text: String, locale: Locale = AppLanguageRuntime.locale, calendar: Calendar = .current) {
        let query = Self.normalized(text, locale: locale)
        guard !query.isEmpty else { return nil }
        var calendar = calendar
        calendar.locale = locale
        if let named = Self.named(query, locale: locale, calendar: calendar) {
            self = named
        } else if query.contains(where: \.isNumber),
                  let printed = Self.printed(text, as: query, locale: locale, calendar: calendar) {
            self = printed
        } else {
            return nil
        }
    }

    /// Whether the journal day keyed `journalDay` (the start of its calendar
    /// date in `calendar`, as ``Calendar/journalDay(for:loggedIn:boundaryHour:)``
    /// keys it) falls on the dates the query names.
    func contains(journalDay: Date, in calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.year, .month, .day], from: journalDay)
        return (year == nil || parts.year == year) && (month == nil || parts.month == month)
            && (day == nil || parts.day == day)
    }

    // MARK: - Reading

    private enum Limits {
        /// The years a journal can hold; a parsed number outside is no year.
        static let years = 1_000 ... 9_999
        /// The fewest letters of a month's name that stand for it ("dec", "sept").
        static let monthPrefix = 3
    }

    /// `text` folded for comparison: case, accents and width dropped, periods
    /// and commas read as spaces, runs of space collapsed ("Déc. 25, 2025"
    /// reads "dec 25 2025").
    private static func normalized(_ text: String, locale: Locale) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .split { $0.isWhitespace || $0 == "." || $0 == "," }
            .joined(separator: " ")
    }

    /// A year, a month, or the two in either order ("dec 2025", "2025 dec").
    private static func named(_ query: String, locale: Locale, calendar: Calendar) -> JournalDateQuery? {
        let words = query.split(separator: " ").map(String.init)
        switch words.count {
        case 1:
            if let year = year(words[0]) { return JournalDateQuery(year: year) }
            let names = monthNames(locale: locale, calendar: calendar)
            return month(words[0], in: names).map { JournalDateQuery(month: $0) }
        case 2:
            let names = monthNames(locale: locale, calendar: calendar)
            if let month = month(words[0], in: names), let year = year(words[1]) {
                return JournalDateQuery(year: year, month: month)
            }
            if let year = year(words[0]), let month = month(words[1], in: names) {
                return JournalDateQuery(year: year, month: month)
            }
            return nil
        default:
            return nil
        }
    }

    /// Four digits.
    private static func year(_ word: String) -> Int? {
        guard word.count == 4, word.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(word)
    }

    private struct MonthName {
        let month: Int
        let name: String
        /// The whole name rather than its abbreviation: only a whole name is
        /// matched by its first letters.
        let isWhole: Bool
    }

    /// Each month's names in `locale` and in English, folded like a query:
    /// whole and abbreviated, inside a date and standing alone (Russian
    /// "декабря" and "декабрь").
    private static func monthNames(locale: Locale, calendar: Calendar) -> [MonthName] {
        var names: [MonthName] = []
        for nameLocale in [locale, Locale(identifier: "en_US_POSIX")] {
            var named = calendar
            named.locale = nameLocale
            let sets = [
                (named.monthSymbols, true), (named.standaloneMonthSymbols, true),
                (named.shortMonthSymbols, false), (named.shortStandaloneMonthSymbols, false),
            ]
            for (symbols, isWhole) in sets {
                for (index, symbol) in symbols.enumerated() {
                    names.append(MonthName(month: index + 1, name: normalized(symbol, locale: nameLocale), isWhole: isWhole))
                }
            }
        }
        return names
    }

    /// The month `word` names: its name, its abbreviation, or the first three
    /// or more letters of its name. `nil` when it names none or more than one.
    private static func month(_ word: String, in names: [MonthName]) -> Int? {
        let exact = Set(names.filter { $0.name == word }.map(\.month))
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        guard word.count >= Limits.monthPrefix else { return nil }
        let begun = Set(names.filter { $0.isWhole && $0.name.hasPrefix(word) }.map(\.month))
        return begun.count == 1 ? begun.first : nil
    }

    /// A date as `locale` prints one: whole, a month and day, a month and
    /// year, or a year ("2025年").
    private static func printed(_ text: String, as query: String, locale: Locale, calendar: Calendar) -> JournalDateQuery? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let zone = calendar.timeZone
        let plain = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: zone)
        let styles: [Date.FormatStyle] = [
            Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar, timeZone: zone),
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: zone),
            Date.FormatStyle(date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: zone),
            plain.month(.wide).day(),
            plain.month(.abbreviated).day(),
            plain.year().month(.wide),
            plain.year().month(.abbreviated),
            plain.year(),
        ]
        let fields: [Set<Calendar.Component>] = [
            [.year, .month, .day], [.year, .month, .day], [.year, .month, .day],
            [.month, .day], [.month, .day],
            [.year, .month], [.year, .month],
            [.year],
        ]
        for (style, named) in zip(styles, fields) {
            guard let date = try? Date(typed, strategy: style),
                  normalized(date.formatted(style), locale: locale) == query else { continue }
            // Only the fields the style prints: a month and day parses into 1970.
            let parts = calendar.dateComponents(named, from: date)
            if let year = parts.year, !Limits.years.contains(year) { continue }
            return JournalDateQuery(year: parts.year, month: parts.month, day: parts.day)
        }
        return nil
    }
}
