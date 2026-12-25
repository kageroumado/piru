import Foundation

// MARK: - When

/// Entry counts and common-dose sums over a grid of rows by the 24 hours of
/// the journal clock, row-major.
nonisolated struct UsageHourGrid: Sendable {
    let rows: Int
    private(set) var counts: [Int]
    private(set) var common: [Double]

    init(rows: Int) {
        self.rows = rows
        counts = Array(repeating: 0, count: rows * 24)
        common = Array(repeating: 0, count: rows * 24)
    }

    mutating func add(row: Int, hour: Int, common value: Double?) {
        let index = row * 24 + min(max(hour, 0), 23)
        counts[index] += 1
        common[index] += value ?? 0
    }

    func count(row: Int, hour: Int) -> Int {
        counts[row * 24 + hour]
    }

    func common(row: Int, hour: Int) -> Double {
        common[row * 24 + hour]
    }

    func rowCount(_ row: Int) -> Int {
        counts[(row * 24) ..< (row * 24 + 24)].reduce(0, +)
    }

    func rowCommon(_ row: Int) -> Double {
        common[(row * 24) ..< (row * 24 + 24)].reduce(0, +)
    }
}

/// Hour by weekday: seven rows of journal days, each running from the hour
/// the journal day begins.
nonisolated struct UsageWeekClock: Sendable {
    /// The seven weekday components (1 = Sunday) in display order.
    let rowWeekdays: [Int]
    /// The clock hour of the first column.
    let firstHour: Int
    /// The counted entries.
    let total: UsageHourGrid
    /// Category index → its entries, the left-out classes included.
    let byCategory: [Int: UsageHourGrid]
    /// How many of each row's weekday the logged part of the range holds.
    let occurrences: [Int]

    func grid(category: Int?) -> UsageHourGrid {
        guard let category else { return total }
        return byCategory[category] ?? UsageHourGrid(rows: 7)
    }
}

/// One substance's hours on the journal clock.
nonisolated struct UsageHourRow: Sendable, Identifiable {
    let substanceIndex: Int
    /// 24 entry counts; index 0 is the hour the journal day begins.
    let counts: [Int]
    let total: Int

    var id: Int {
        substanceIndex
    }

    /// The fullest hour's column.
    var peakHour: Int {
        counts.indices.max { counts[$0] < counts[$1] } ?? 0
    }
}

/// Hours by substance.
nonisolated struct UsageHourRows: Sendable {
    let rows: [UsageHourRow]
    let firstHour: Int
}

/// One day a substance was logged on: its first and last dose on the journal clock.
nonisolated struct UsageDaySpanDay: Sendable, Hashable {
    let day: Int
    /// Hours since the journal day began.
    let first: Double
    let last: Double
}

/// First and last dose, for one substance.
nonisolated struct UsageDaySpan: Sendable {
    let substanceIndex: Int
    let days: [UsageDaySpanDay]
    let typicalFirst: Double
    let typicalLast: Double
    /// Half the days begin within this many minutes of ``typicalFirst``.
    let firstSpreadMinutes: Double
    /// Days with more than one dose.
    let multiDoseDays: Int

    /// Whether a typical day holds a span and not a single moment: most days
    /// carry several doses, an hour or more apart.
    var hasSpan: Bool {
        multiDoseDays * 2 >= days.count && typicalLast - typicalFirst >= 1
    }
}

nonisolated struct UsageDaySpans: Sendable {
    let bySubstance: [Int: UsageDaySpan]
    /// Substances offered in the picker, most days first.
    let selectable: [Int]
    let firstHour: Int
}

// MARK: - How often

/// One substance's row on the timeline.
nonisolated struct UsageTimelineRow: Sendable, Identifiable {
    let substanceIndex: Int
    /// Stretches of consecutive journal days it was logged on.
    let runs: [ClosedRange<Int>]
    let dayCount: Int

    var id: Int {
        substanceIndex
    }
}

/// Substance timeline: a row per substance across the range.
nonisolated struct UsageTimeline: Sendable {
    /// Most days first.
    let rows: [UsageTimelineRow]
}

/// Time between: one substance's breaks.
nonisolated struct UsageGapRow: Sendable, Identifiable {
    let substanceIndex: Int
    let useDays: Int
    /// Days from one day of use to the next, oldest first.
    let gaps: [Int]
    /// The median gap.
    let typicalGap: Double
    /// Days since the last day of use; zero when it was logged today.
    let sinceLast: Int

    var id: Int {
        substanceIndex
    }

    var longestGap: Int {
        gaps.max() ?? 0
    }

    /// The longest break each column of the card holds, in days. One more
    /// column holds every longer break.
    static let binCeilings = [1, 2, 3, 7, 14, 30, 90]

    /// The breaks counted by length, one count per column.
    var binCounts: [Int] {
        var counts = Array(repeating: 0, count: Self.binCeilings.count + 1)
        for gap in gaps {
            counts[Self.binCeilings.firstIndex { gap <= $0 } ?? Self.binCeilings.count] += 1
        }
        return counts
    }
}

/// Days in a row: one substance's longest and running stretch.
nonisolated struct UsageRunRow: Sendable, Identifiable {
    let substanceIndex: Int
    let longest: Int
    /// The last journal day of the longest stretch.
    let longestEnd: Int
    /// The stretch that reaches today or yesterday; zero when none does.
    let current: Int

    var id: Int {
        substanceIndex
    }

    /// The longest stretch is the one still running.
    var isRunning: Bool {
        current > 0 && current == longest
    }
}

/// One time bucket of a stacked chart: a value per series key.
nonisolated struct UsageStackBucket: Sendable, Identifiable {
    let date: Date
    /// Series key → entry count.
    let counts: [Int: Int]
    /// Series key → common-dose sum.
    let common: [Int: Double]

    var id: Date {
        date
    }
}

/// Classes over time.
nonisolated struct UsageClassMix: Sendable {
    let buckets: [UsageStackBucket]
    /// Category indices present, most entries first.
    let categories: [Int]
    let hasCommonDoses: Bool
}

// MARK: - How much

nonisolated struct UsageAmountBin: Sendable, Identifiable {
    let lower: Double
    let upper: Double
    let count: Int
    /// The dose level most of the bin's doses resolved to, when any did.
    let level: Int?

    var id: Double {
        lower
    }
}

/// Amounts, for one substance.
nonisolated struct UsageAmountProfile: Sendable {
    let substanceIndex: Int
    /// Index into ``UsageJournalLabels/units``: the unit every figure here is in.
    let unitIndex: Int
    let bins: [UsageAmountBin]
    let typical: Double
    /// Four in five doses fall from ``low`` through ``high``.
    let low: Double
    let high: Double
    let count: Int
    /// The last bin holds every amount from its lower edge up.
    let overflows: Bool
}

nonisolated struct UsageAmounts: Sendable {
    let bySubstance: [Int: UsageAmountProfile]
    let selectable: [Int]
}

/// Doses in a day, for one substance.
nonisolated struct UsageDayDoseProfile: Sendable {
    let substanceIndex: Int
    /// Days with one, two, three, and four or more doses.
    let daySplit: [Int]
    let typicalPerDay: Int
    /// Waits between a day's consecutive doses in half-hour bins up to
    /// ``UsageAnalytics/waitCeilingHours``; the last bin holds the longer ones.
    let waitBins: [Int]
    let typicalWaitMinutes: Double?

    var days: Int {
        daySplit.reduce(0, +)
    }
}

nonisolated struct UsageDayDoses: Sendable {
    let bySubstance: [Int: UsageDayDoseProfile]
    let selectable: [Int]
}

// MARK: - Together

/// What comes first: a pair logged in a steady order.
nonisolated struct UsageOrderPair: Sendable, Identifiable {
    let firstIndex: Int
    let secondIndex: Int
    /// Days both were logged within ``UsageAnalytics/orderWindowHours`` of each other.
    let days: Int
    /// Of those, the days ``firstIndex`` came first.
    let orderedDays: Int
    let typicalLagMinutes: Double

    var id: Int {
        firstIndex &* 1_000_003 &+ secondIndex
    }
}

/// Substances in a day.
nonisolated struct UsageDayStack: Sendable {
    /// Days by the number of substances logged on them: index 0 is one
    /// substance, the last index ``UsageAnalytics/dayStackCeiling`` or more.
    let counts: [Int]
    let typical: Int
    let most: Int
    /// The journal day that held the most.
    let mostDay: Int

    var days: Int {
        counts.reduce(0, +)
    }
}

// MARK: - Sessions

nonisolated struct UsageSessionStats: Sendable {
    let count: Int
    /// The median length of sessions with more than one dose.
    let typicalMinutes: Double?
    let typicalDoses: Int
    /// One dose, under 1 h, 1 to 3 h, 3 to 6 h, 6 to 12 h, over 12 h.
    let buckets: [Int]
    let longestMinutes: Double
    let longestStart: Date?
}

nonisolated struct UsageFeltPoint: Sendable, Identifiable {
    /// Whole hours after the substance's first dose of the session.
    let hour: Int
    let mean: Double
    let count: Int

    var id: Int {
        hour
    }
}

/// How sessions felt, for one substance.
nonisolated struct UsageFeltProfile: Sendable {
    let substanceIndex: Int
    let mood: [UsageFeltPoint]
    let energy: [UsageFeltPoint]
    /// Sessions by their highest Shulgin rating, ± through ++++.
    let shulgin: [Int]
    let checkIns: Int
}

nonisolated struct UsageFelt: Sendable {
    let bySubstance: [Int: UsageFeltProfile]
    let selectable: [Int]
    /// Rated check-ins in the range.
    let checkIns: Int
}

/// Heart rate after a dose: one substance's readings.
nonisolated struct UsageHeartRow: Sendable, Identifiable {
    let substanceIndex: Int
    /// Change in beats per minute per dose, ascending.
    let deltas: [Int]
    let typical: Double

    var id: Int {
        substanceIndex
    }
}

// MARK: - Logged with

nonisolated struct UsageLabelCount: Sendable, Identifiable {
    /// Index into the matching ``UsageJournalLabels`` table.
    let labelIndex: Int
    let count: Int

    var id: Int {
        labelIndex
    }
}

/// How many entries carry each label of one kind.
nonisolated struct UsageLabelCounts: Sendable {
    /// Most entries first.
    let items: [UsageLabelCount]
    /// Entries that carry a label of this kind.
    let labeled: Int
}

// MARK: - The result

/// The statistics behind the sections ``UsageAnalytics/insights`` was asked
/// for. A section that was not asked for is `nil`.
nonisolated struct UsageInsights: Sendable {
    var labels = UsageJournalLabels()
    /// The journal day the range opens on.
    var firstDay = Date.distantPast
    /// Journal days in the range, through today.
    var dayCount = 1
    var calendar = Calendar.current

    var weekClock: UsageWeekClock?
    var hourRows: UsageHourRows?
    var daySpans: UsageDaySpans?
    var timeline: UsageTimeline?
    var gaps: [UsageGapRow]?
    var runs: [UsageRunRow]?
    var classMix: UsageClassMix?
    var amounts: UsageAmounts?
    var dayDoses: UsageDayDoses?
    var order: [UsageOrderPair]?
    var dayStack: UsageDayStack?
    var sessions: UsageSessionStats?
    var felt: UsageFelt?
    var tags: UsageLabelCounts?
    var meals: UsageLabelCounts?
    var places: UsageLabelCounts?
    var sites: UsageLabelCounts?

    /// The calendar date of journal day `day`.
    func date(ofDay day: Int) -> Date {
        calendar.date(byAdding: .day, value: day, to: firstDay) ?? firstDay.addingTimeInterval(Double(day) * 86_400)
    }

    /// Whether the range holds enough for `section` to say something. The
    /// sections ``UsageAnalyticsResult`` feeds answer for themselves.
    func fills(_ section: UsageSectionID) -> Bool {
        switch section {
        case .weekClock: weekClock.map { $0.total.counts.contains { $0 > 0 } || !$0.byCategory.isEmpty } ?? false
        case .hourRows: hourRows.map { $0.rows.count >= 2 } ?? false
        case .daySpan: daySpans.map { !$0.selectable.isEmpty } ?? false
        case .timeline: timeline.map { $0.rows.count >= 2 && dayCount >= 7 } ?? false
        case .gaps: gaps.map { !$0.isEmpty } ?? false
        case .runs: runs.map { !$0.isEmpty } ?? false
        case .classMix: classMix.map { $0.categories.count >= 2 && $0.buckets.count >= 2 } ?? false
        case .amounts: amounts.map { !$0.selectable.isEmpty } ?? false
        case .dayDoses: dayDoses.map { !$0.selectable.isEmpty } ?? false
        case .order: order.map { !$0.isEmpty } ?? false
        case .dayStack: dayStack.map { $0.days >= UsageAnalytics.minimumDayStackDays && $0.most >= 2 } ?? false
        case .sessions: sessions.map { $0.count >= UsageAnalytics.minimumSessions } ?? false
        case .felt: felt.map { !$0.selectable.isEmpty } ?? false
        case .tags: tags.map { $0.labeled >= UsageAnalytics.minimumLabeledEntries } ?? false
        case .meals: meals.map { $0.labeled >= UsageAnalytics.minimumLabeledEntries } ?? false
        case .places: places.map { $0.labeled >= UsageAnalytics.minimumLabeledEntries } ?? false
        case .sites: sites.map { $0.labeled >= UsageAnalytics.minimumLabeledEntries } ?? false
        case .overview, .activity, .trends, .doseLevels, .routes, .coUse, .heart: true
        }
    }
}
