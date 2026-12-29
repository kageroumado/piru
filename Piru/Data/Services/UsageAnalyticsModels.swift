import Foundation

// MARK: - Time range

/// The window the Usage screen aggregates over.
///
/// `nonisolated` (like everything else in this file) because the whole
/// aggregation runs off the main actor — the app target compiles with
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so a bare `enum` here would be
/// main-isolated and unusable from the detached compute task.
nonisolated enum UsageTimeRange: String, CaseIterable, Identifiable, Sendable {
    case sevenDays
    case thirtyDays
    case ninetyDays
    case oneYear
    case all

    var id: String {
        rawValue
    }

    /// Length of the selected window in days; `nil` for "All".
    var days: Int? {
        switch self {
        case .sevenDays: 7
        case .thirtyDays: 30
        case .ninetyDays: 90
        case .oneYear: 365
        case .all: nil
        }
    }

    var displayName: LocalizedStringResource {
        switch self {
        case .sevenDays: "7D"
        case .thirtyDays: "30D"
        case .ninetyDays: "90D"
        case .oneYear: "1Y"
        case .all: "All"
        }
    }

    /// Whether the trend / dose-level buckets are one week wide (else one day).
    var usesWeeklyBuckets: Bool {
        switch self {
        case .sevenDays, .thirtyDays: false
        case .ninetyDays, .oneYear, .all: true
        }
    }

    /// Rolling window, in days, behind each trend point. 7D shows raw daily
    /// buckets — a rolling week over a seven-day range is just the range, so its
    /// window is a single day; 30D smooths over a week; the longer ranges over
    /// four.
    var rollingWindowDays: Int {
        switch self {
        case .sevenDays: 1
        case .thirtyDays: 7
        default: 28
        }
    }

    /// The range the Usage screen opens on, and the window the Insights Usage
    /// card counts over, so the card and the screen show the same numbers.
    static let opening: UsageTimeRange = .thirtyDays

    /// The window's name as a heading: "Last 30 Days", or "All Time".
    var windowName: LocalizedStringResource {
        if let days {
            "Last \(days) Days"
        } else {
            "All Time"
        }
    }

    /// Whether the trend line reads as a per-week rate. 7D reads as raw per-day
    /// buckets instead — a weekly rate across a single week is meaningless.
    var trendPerWeek: Bool {
        self != .sevenDays
    }
}

// MARK: - Inputs

/// One logged dose, reduced to the plain values the aggregation needs.
///
/// Everything that requires a `SubstanceLibrary` lookup (category, dose level)
/// is resolved on the main actor while building these, and carried here as an
/// **index** rather than as the enum itself: `SubstanceCategory`,
/// `RouteOfAdministration`, and `DoseLevel` are all main-actor-isolated types
/// under the target's default isolation, so grouping by them off-main would not
/// compile. Indices are plain `Int`s and make the dictionary keys cheaper too.
nonisolated struct UsageEntrySnapshot: Sendable {
    /// Index into ``UsageAnalyticsResult/substances``.
    let substanceIndex: Int
    /// The molecule behind the row: equal for every row of one substance
    /// ("Concerta", "Ritalin" and "Methylphenidate"), so co-use and the
    /// distinct-substance counts see one drug where the rows show its products.
    let moleculeIndex: Int
    /// Index into `SubstanceCategory.allCases`.
    let categoryIndex: Int
    /// Index into `RouteOfAdministration.allCases`.
    let routeIndex: Int
    /// Index into `DoseLevel.allCases`, or `nil` when the dose could not be
    /// placed on a ladder (substance unknown, no ladder for that route, or the
    /// logged unit is not convertible to the ladder's unit).
    let doseLevelIndex: Int?
    /// This dose expressed as a multiple of the substance's *common* dose —
    /// `amount ÷ midpoint(common)`, so `1.0` is one textbook common dose and
    /// `2.5` is two-and-a-half of them. `nil` on the same footing as
    /// ``doseLevelIndex``: no common tier for this ladder, or a logged unit that
    /// doesn't convert to the ladder's. It is what lets a milligram stimulant and
    /// a gram-dosed botanical be counted in the same currency, instead of ranking
    /// them by how *often* they were logged.
    let commonDoses: Double?
    let timestamp: Date
    /// The amount in ``unitIndex``'s unit; `nil` for a dose of unknown size.
    let amount: Double?
    /// Index into ``UsageJournalLabels/units``.
    let unitIndex: Int?
    /// The session the dose belongs to: equal for every dose of one session.
    let sessionIndex: Int?
    /// A Quiet med's dose. ``categoryIndex`` files it under Supplement; the
    /// session statistics leave it out by this flag.
    let isBackground: Bool
    /// What the dose was logged with: meal, injection site, place and tags.
    let context: UsageEntryContext
    /// The dose this was read from, for a statistic that goes back to the
    /// journal for more than the snapshot holds.
    let entryID: UUID?

    /// `moleculeIndex` defaults to `substanceIndex`: a row that is its own molecule.
    init(
        substanceIndex: Int,
        moleculeIndex: Int? = nil,
        categoryIndex: Int,
        routeIndex: Int,
        doseLevelIndex: Int?,
        commonDoses: Double? = nil,
        timestamp: Date,
        amount: Double? = nil,
        unitIndex: Int? = nil,
        sessionIndex: Int? = nil,
        isBackground: Bool = false,
        context: UsageEntryContext = .none,
        entryID: UUID? = nil,
    ) {
        self.substanceIndex = substanceIndex
        self.moleculeIndex = moleculeIndex ?? substanceIndex
        self.categoryIndex = categoryIndex
        self.routeIndex = routeIndex
        self.doseLevelIndex = doseLevelIndex
        self.commonDoses = commonDoses
        self.timestamp = timestamp
        self.amount = amount
        self.unitIndex = unitIndex
        self.sessionIndex = sessionIndex
        self.isBackground = isBackground
        self.context = context
        self.entryID = entryID
    }
}

/// A distinct substance in the snapshot: index → names + category. A branded
/// product is a row of its own ("Concerta" apart from "Ritalin"), since
/// people on a branded med track the brand.
nonisolated struct UsageSubstanceRef: Sendable, Hashable {
    /// The row's identity and the substance filter's key.
    let name: String
    /// The name to show the user: the dose title (product name or relabel applied).
    let displayName: String
    /// Index into `SubstanceCategory.allCases`.
    let categoryIndex: Int
    /// The substance name as logged, the `colorMap` key (lowercased): a
    /// product row takes its substance's color.
    let colorKey: String
    /// The name to show for the row's molecule, where a figure counts every
    /// product of it as one ("Methylphenidate" for a "Concerta" row).
    let moleculeName: String

    init(name: String, displayName: String, categoryIndex: Int, colorKey: String? = nil, moleculeName: String? = nil) {
        self.name = name
        self.displayName = displayName
        self.categoryIndex = categoryIndex
        self.colorKey = colorKey ?? name
        self.moleculeName = moleculeName ?? displayName
    }
}

// MARK: - Outputs

/// How many entries a window holds, per day and across buckets of it.
/// The Insights Usage card and the Usage screen both read this one count.
nonisolated struct UsageWindowCount: Sendable, Equatable {
    let entryCount: Int
    let averagePerDay: Double
    /// The window in buckets, oldest first (equal slices, or journal days on
    /// the Insights card); they sum to ``entryCount``.
    let buckets: [Int]

    var averagePerDayText: String {
        UsageAnalytics.rateText(averagePerDay)
    }
}

/// Overview figures.
nonisolated struct UsageOverview: Sendable {
    let window: UsageWindowCount
    /// Entry count in the same-length window immediately before the selected
    /// range; `nil` for "All" (there is nothing before it).
    let previousEntryCount: Int?
    /// Signed fractional change vs. the previous period (`0.12` = +12%).
    /// `nil` when there is no previous period, or it was empty.
    let percentChange: Double?
    let uniqueSubstances: Int
    /// Substances whose first-ever logged dose falls inside the selected range.
    let newSubstances: Int
    /// Weekday component (1 = Sunday) that carries the most entries; `nil` when
    /// there are none.
    let busiestWeekday: Int?
    /// Entries whose dose resolved to a ladder level.
    let doseResolvedCount: Int
    /// Of those, how many landed at Common or above.
    let commonOrAboveCount: Int
    /// Of those, how many landed at Heavy.
    let heavyCount: Int

    var entryCount: Int {
        window.entryCount
    }

    var averagePerDay: Double {
        window.averagePerDay
    }

    /// Share of *resolvable* entries at Common or above, `0…1`. `nil` when
    /// nothing resolved, so the card can say so instead of showing a fake 0%.
    var doseIntensity: Double? {
        guard doseResolvedCount > 0 else { return nil }
        return Double(commonOrAboveCount) / Double(doseResolvedCount)
    }
}

/// One day cell in the heatmap.
nonisolated struct UsageHeatmapCell: Sendable, Hashable, Identifiable {
    /// Session-day start (see `Calendar.sessionDayStart`).
    let date: Date
    /// Entries counted on this day; a left-out class is only in ``byCategory``.
    let total: Int
    /// Σ commonDoses of the counted entries (`0` when none carried one).
    let commonTotal: Double
    /// Category index → entry count on this day, the left-out classes included.
    let byCategory: [Int: Int]
    /// Category index → Σ commonDoses on this day, the left-out classes included.
    let byCategoryCommon: [Int: Double]
    /// `false` for the leading/trailing cells that pad the first and last week
    /// columns outside the journal's history — drawn blank, never colored.
    let inRange: Bool
    /// Whether the day falls inside the selected range: the grid spans the
    /// whole history and draws the range's days at full strength.
    let inWindow: Bool

    var id: Date {
        date
    }
}

/// Contribution grid: columns are weeks, rows are weekdays.
nonisolated struct UsageHeatmap: Sendable {
    /// Week-start dates, oldest first — one per column.
    let weekStarts: [Date]
    /// The seven weekday components (1 = Sunday) in the user's display order.
    let rowWeekdays: [Int]
    /// `weekStarts.count * 7` cells in column-major order (column 0's Monday…
    /// Sunday, then column 1's…).
    let cells: [UsageHeatmapCell]
    /// Busiest day's count, the denominator for the entry-count color ramp.
    let maxCount: Int
    /// Busiest day's common-dose total, the denominator for the common-dose ramp.
    let maxCommon: Double
    /// Each left-out class's busiest day by category index, the denominators
    /// under its own pill: All never shows the class, so it cannot pale All.
    let leftOutMaxCount: [Int: Int]
    let leftOutMaxCommon: [Int: Double]
    /// Session-day start → its cell, for an O(1) lookup from any drawn day —
    /// built once here rather than per layout pass in the grid view.
    let cellByDate: [Date: UsageHeatmapCell]
    /// The most recent day inside the selected range — days past it are the
    /// future and stay blank rather than gray.
    let lastInRange: Date

    init(
        weekStarts: [Date], rowWeekdays: [Int], cells: [UsageHeatmapCell], maxCount: Int, maxCommon: Double,
        leftOutMaxCount: [Int: Int] = [:], leftOutMaxCommon: [Int: Double] = [:],
    ) {
        self.weekStarts = weekStarts
        self.rowWeekdays = rowWeekdays
        self.cells = cells
        self.maxCount = maxCount
        self.maxCommon = maxCommon
        self.leftOutMaxCount = leftOutMaxCount
        self.leftOutMaxCommon = leftOutMaxCommon
        cellByDate = Dictionary(cells.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        lastInRange = cells.filter(\.inRange).map(\.date).max() ?? .distantPast
    }

    /// The cell at `(column, row)`, or `nil` if out of bounds.
    func cell(column: Int, row: Int) -> UsageHeatmapCell? {
        let index = column * 7 + row
        guard cells.indices.contains(index) else { return nil }
        return cells[index]
    }
}

/// Twenty-four hour-of-day bins, overall and split by category.
nonisolated struct UsageHourBins: Sendable {
    /// 24 counts of the counted entries, index = clock hour.
    let total: [Int]
    /// Category index → 24 counts, the left-out classes included.
    let byCategory: [Int: [Int]]
    /// 24 common-dose sums of the counted entries, index = clock hour.
    let totalCommon: [Double]
    /// Category index → 24 common-dose sums, the left-out classes included.
    let byCategoryCommon: [Int: [Double]]

    /// The entry-count bins for a category filter (`nil` = the counted entries).
    func bins(category: Int?) -> [Int] {
        guard let category else { return total }
        return byCategory[category] ?? Array(repeating: 0, count: 24)
    }

    /// The common-dose bins for a category filter (`nil` = the counted entries).
    func commonBins(category: Int?) -> [Double] {
        guard let category else { return totalCommon }
        return byCategoryCommon[category] ?? Array(repeating: 0, count: 24)
    }
}

/// Hour-of-day histogram, overall and per selected day.
nonisolated struct UsageHourProfile: Sendable {
    let all: UsageHourBins
    /// Session-day start → that day's bins, for the tap-a-cell drill-down.
    let byDay: [Date: UsageHourBins]
}

/// One point on a rolling-frequency line.
nonisolated struct UsageTrendPoint: Sendable, Hashable, Identifiable {
    let date: Date
    /// Entries per week over the trailing rolling window.
    let value: Double
    /// Common-dose units per week over the same window — the sum of each
    /// entry's ``UsageEntrySnapshot/commonDoses``, normalized per week. Zero when
    /// nothing in the window had a common-dose value.
    let commonValue: Double

    var id: Date {
        date
    }
}

/// One substance's trend line. Zero-filled across every bucket, so a dry spell
/// draws the line at zero instead of breaking it.
nonisolated struct UsageTrendSeries: Sendable, Identifiable {
    let substanceIndex: Int
    let points: [UsageTrendPoint]
    /// Whether any of this substance's entries carried a common-dose value. A
    /// line with none would sit flat on zero in common-dose mode and read as
    /// "unused", so the section drops it there instead of drawing a false floor.
    let hasCommonDoses: Bool

    var id: Int {
        substanceIndex
    }

    /// The point nearest `date`, for the scrub readout; `nil` more than half a
    /// bucket before the first point, where the line has not begun and no
    /// average exists.
    func point(nearest date: Date) -> UsageTrendPoint? {
        guard let first = points.first else { return nil }
        if points.count > 1 {
            let halfBucket = points[1].date.timeIntervalSince(first.date) / 2
            if date < first.date.addingTimeInterval(-halfBucket) { return nil }
        }
        return points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

/// One time bucket's dose-level histogram.
nonisolated struct UsageDoseLevelBucket: Sendable, Hashable, Identifiable {
    let date: Date
    /// `DoseLevel.allCases` index → count.
    let counts: [Int: Int]

    var id: Date {
        date
    }

    var total: Int {
        counts.values.reduce(0, +)
    }
}

/// Dose-level distribution over time, plus the coverage the section is
/// gated on.
nonisolated struct UsageDoseLevelBreakdown: Sendable {
    /// Buckets across every entry that resolved to a level.
    let overall: [UsageDoseLevelBucket]
    /// Substance index → that substance's buckets, for the substance selector.
    /// Only substances with at least one resolved dose appear.
    let bySubstance: [Int: [UsageDoseLevelBucket]]
    /// Substances offered in the selector, most-logged first.
    let selectableSubstances: [Int]
    /// Entries whose dose resolved to a level.
    let resolvedEntries: Int
    /// Entries considered (the whole selected range).
    let totalEntries: Int

    /// `0…1` share of entries with usable dose data.
    var coverage: Double {
        totalEntries > 0 ? Double(resolvedEntries) / Double(totalEntries) : 0
    }

    /// Below 30% coverage the section demotes itself to a
    /// collapsed disclosure rather than presenting a chart built from a
    /// minority of the data.
    var isLowCoverage: Bool {
        coverage < 0.3
    }
}

/// One substance's ranked row: its entry total, its common-dose total, and the
/// route split of each.
nonisolated struct UsageRouteRow: Sendable, Identifiable {
    let substanceIndex: Int
    let total: Int
    /// Σ of this substance's ``UsageEntrySnapshot/commonDoses``; `nil` when none
    /// of its entries had a common-dose value (no common band, or a
    /// non-convertible unit). Distinct from `0`: the substance was logged, it
    /// just can't be placed in common-dose currency.
    let commonTotal: Double?
    /// `RouteOfAdministration.allCases` index → (count, common-dose sum),
    /// most-used first.
    let byRoute: [(routeIndex: Int, count: Int, common: Double)]

    var id: Int {
        substanceIndex
    }
}

/// The two dimensions the ranking can be measured in.
nonisolated enum UsageRankMetric: String, CaseIterable, Sendable, Identifiable {
    /// How *often* a substance was logged.
    case entries
    /// How much was taken, each dose counted as a multiple of its common dose —
    /// comparable across substances a raw count can't compare.
    case commonDoses

    var id: String {
        rawValue
    }
}

/// The substance ranking, colored by route, ranked by either metric.
nonisolated struct UsageRouteBreakdown: Sendable {
    /// Every substance in the range, most-logged first — the view re-sorts and
    /// truncates per the selected metric.
    let rows: [UsageRouteRow]
    /// Route indices present anywhere in the range, most-used first.
    let distinctRoutes: [Int]

    /// Whether route color adds anything: a one-route history draws every bar the
    /// same color, so the ranking falls back to a single substance-colored bar.
    var routesAreMeaningful: Bool {
        distinctRoutes.count >= 2
    }
}

/// One co-use pair.
nonisolated struct UsageCoUsePair: Sendable, Hashable, Identifiable {
    /// The first molecule's row: its most-logged one over the counted days.
    let firstIndex: Int
    /// The second molecule's row, picked the same way.
    let secondIndex: Int
    /// Days on which both appear.
    let days: Int
    /// Days on which *either* appears — the denominator for ``overlap``.
    let unionDays: Int
    /// The first molecule was logged under several rows (Concerta and
    /// Ritalin), so the pair names it by its molecule rather than one row.
    var firstSpansRows = false
    /// The same for the second molecule.
    var secondSpansRows = false

    var id: Int {
        firstIndex &* 1_000_003 &+ secondIndex
    }

    /// Jaccard overlap, `0…1`: of the days either substance was logged, the
    /// share on which both were.
    var overlap: Double {
        unionDays > 0 ? Double(days) / Double(unionDays) : 0
    }
}

/// Everything the Usage screen renders, computed in one detached pass.
nonisolated struct UsageAnalyticsResult: Sendable {
    let range: UsageTimeRange
    let substances: [UsageSubstanceRef]
    let entryCount: Int
    /// Entries in the range that carry a common-dose value: what the
    /// common-dose lens can weigh. Zero means that lens has nothing to draw.
    let commonDoseEntryCount: Int
    /// The span every time-axis chart draws: the range's first bucket through
    /// the end of its last, so a young journal sits at the right of the range
    /// it was asked for.
    let timeAxis: ClosedRange<Date>
    let overview: UsageOverview
    let heatmap: UsageHeatmap
    let hours: UsageHourProfile
    let trends: [UsageTrendSeries]
    let doseLevels: UsageDoseLevelBreakdown
    let routes: UsageRouteBreakdown
    let coUse: [UsageCoUsePair]
    /// Category indices counted in the range, most-logged first — the filter
    /// pills above the heatmap.
    let categories: [(categoryIndex: Int, count: Int)]
    /// The left-out classes present in the range, most-logged first. Counted
    /// nowhere, they are charted only under their own pill above the heatmap.
    let leftOutCategories: [(categoryIndex: Int, count: Int)]

    /// Nothing in the range at all: a range holding only left-out classes
    /// still has their pills to show.
    var isEmpty: Bool {
        categories.isEmpty && leftOutCategories.isEmpty
    }
}
