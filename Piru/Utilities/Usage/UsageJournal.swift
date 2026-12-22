import Foundation

// MARK: - Inputs beside the doses

/// What a dose was logged with, as indices into ``UsageJournalLabels``.
nonisolated struct UsageEntryContext: Sendable, Hashable {
    var meal: Int?
    var site: Int?
    var place: Int?
    var tags: [Int] = []

    static let none = UsageEntryContext()
}

/// A unit doses were logged in.
nonisolated struct UsageUnit: Sendable, Hashable {
    let symbol: String
    /// Milligrams in one of it; `nil` for a unit that is not a mass (mL, puffs, IU).
    let milligrams: Double?
}

/// The strings the snapshot indices stand for, resolved on the main actor.
nonisolated struct UsageJournalLabels: Sendable {
    var units: [UsageUnit] = []
    var meals: [String] = []
    var sites: [String] = []
    var places: [String] = []
    var tags: [String] = []
}

/// One rated check-in, reduced to plain values.
nonisolated struct UsageNoteSnapshot: Sendable {
    let sessionIndex: Int
    let timestamp: Date
    let mood: Int?
    let energy: Int?
    let shulgin: Int?
}

/// Everything the Usage aggregation reads, as `Sendable` values.
nonisolated struct UsageJournalSnapshot: Sendable {
    var entries: [UsageEntrySnapshot] = []
    var substances: [UsageSubstanceRef] = []
    var notes: [UsageNoteSnapshot] = []
    var labels = UsageJournalLabels()
}

// MARK: - The index

/// The selected range of a journal, laid out once for every section to read:
/// each dose with its journal day and its hour on the journal clock, and each
/// substance's doses and days.
///
/// A section's statistic is a reduction over this, so adding one costs a pass
/// over prepared arrays and never another walk of the calendar.
nonisolated struct UsageJournalIndex: Sendable {
    nonisolated struct Entry: Sendable {
        let snapshot: UsageEntrySnapshot
        /// Journal days since ``UsageJournalIndex/firstDay``.
        let day: Int
        /// Hours since the dose's journal day began.
        let clock: Double
        /// Weekday component (1 = Sunday) of the journal day.
        let weekday: Int
    }

    /// The counted doses in the range, oldest first.
    let entries: [Entry]
    /// The range's doses of the left-out classes, oldest first.
    let leftOut: [Entry]
    /// The journal day the range opens on, as the start of its calendar date.
    let firstDay: Date
    /// Journal days from ``firstDay`` through today, at least one.
    let dayCount: Int
    /// The clock hour a journal day begins at.
    let boundaryHour: Int
    let bounds: UsageAnalytics.Bounds
    let calendar: Calendar
    /// Substance index → positions in ``entries``, oldest first.
    let bySubstance: [Int: [Int]]
    /// Substance index → the journal days it was logged on, ascending.
    let daysBySubstance: [Int: [Int]]
    /// Substances by entry count, most first; ties by index.
    let ranking: [(substanceIndex: Int, count: Int)]

    /// The last journal day of the range: today.
    var today: Int {
        dayCount - 1
    }

    /// The calendar date of journal day `day`.
    func date(ofDay day: Int) -> Date {
        calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay.addingTimeInterval(Double(day) * 86_400)
    }

    /// Substances by the number of days they were logged on, most first; ties by index.
    var substancesByDays: [Int] {
        daysBySubstance
            .sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }
            .map(\.key)
    }

    init(
        sorted all: [UsageEntrySnapshot],
        bounds: UsageAnalytics.Bounds,
        leftOut leftOutCategories: Set<Int>,
        calendar: Calendar,
        boundaryHour: Int,
    ) {
        self.bounds = bounds
        self.calendar = calendar
        self.boundaryHour = boundaryHour
        let firstDay = calendar.journalDay(for: bounds.start, boundaryHour: boundaryHour)
        let lastDay = calendar.journalDay(for: bounds.end, boundaryHour: boundaryHour)
        self.firstDay = firstDay
        dayCount = max(1, (calendar.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0) + 1)

        // A journal holds far fewer days than doses: each day's ordinal,
        // start and weekday are worked out once.
        var days: [Date: (ordinal: Int, start: Date, weekday: Int)] = [:]
        var counted: [Entry] = []
        var uncounted: [Entry] = []
        for snapshot in all where snapshot.timestamp >= bounds.start && snapshot.timestamp <= bounds.end {
            let day = calendar.journalDay(for: snapshot.timestamp, boundaryHour: boundaryHour)
            let known: (ordinal: Int, start: Date, weekday: Int)
            if let cached = days[day] {
                known = cached
            } else {
                known = (
                    calendar.dateComponents([.day], from: firstDay, to: day).day ?? 0,
                    calendar.journalDayStart(of: day, boundaryHour: boundaryHour),
                    calendar.component(.weekday, from: day),
                )
                days[day] = known
            }
            let entry = Entry(
                snapshot: snapshot,
                day: min(max(known.ordinal, 0), dayCount - 1),
                clock: max(0, snapshot.timestamp.timeIntervalSince(known.start) / 3_600),
                weekday: known.weekday,
            )
            if leftOutCategories.contains(snapshot.categoryIndex) {
                uncounted.append(entry)
            } else {
                counted.append(entry)
            }
        }
        entries = counted
        leftOut = uncounted

        var bySubstance: [Int: [Int]] = [:]
        var daysBySubstance: [Int: [Int]] = [:]
        for (position, entry) in counted.enumerated() {
            let substance = entry.snapshot.substanceIndex
            bySubstance[substance, default: []].append(position)
            if daysBySubstance[substance]?.last != entry.day {
                daysBySubstance[substance, default: []].append(entry.day)
            }
        }
        self.bySubstance = bySubstance
        self.daysBySubstance = daysBySubstance
        ranking = bySubstance
            .map { (substanceIndex: $0.key, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.substanceIndex < $1.substanceIndex : $0.count > $1.count }
    }
}

// MARK: - Small statistics

nonisolated extension UsageAnalytics {
    /// The median of `values`, or `nil` when there are none.
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The value `fraction` of the way through ascending `sorted`, the nearest rank.
    static func quantile(_ sorted: [Double], _ fraction: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let rank = Int((Double(sorted.count - 1) * fraction).rounded())
        return sorted[min(max(rank, 0), sorted.count - 1)]
    }

    /// A step of 1, 2, 2.5 or 5 times a power of ten that cuts `span` into
    /// about `target` pieces.
    static func niceStep(span: Double, target: Int) -> Double {
        guard span > 0, target > 0 else { return 1 }
        let raw = span / Double(target)
        let magnitude = pow(10, log10(raw).rounded(.down))
        for multiple in [1, 2, 2.5, 5, 10] where multiple * magnitude >= raw {
            return multiple * magnitude
        }
        return 10 * magnitude
    }
}

nonisolated extension Array {
    /// The first index whose element satisfies `predicate`, in an array where
    /// every element that does comes after every one that doesn't; `count`
    /// when none does.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }
}
