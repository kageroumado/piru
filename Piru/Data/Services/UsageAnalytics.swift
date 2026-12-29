import Foundation

// MARK: - The aggregation

/// Every derived value on the Usage screen, computed from `Sendable` snapshots
/// so the whole pass can run off the main actor.
///
/// Each step is a `static` function over explicit inputs, which is what makes
/// bucketing, rolling windows, period-over-period deltas, dose-level resolution,
/// and co-occurrence pairing unit-testable without a `ModelContainer` or a view.
nonisolated enum UsageAnalytics {
    /// The index of `DoseLevel.common` in `DoseLevel.allCases`
    /// (sub · threshold · light · **common** · strong · heavy).
    /// Hard-coded rather than looked up because
    /// `DoseLevel` is main-actor-isolated and this runs off-main; a test pins
    /// the two together.
    static let commonLevelIndex = 3
    static let heavyLevelIndex = 5
    /// A pair must co-occur on at least this many days to be shown.
    static let minimumCoUseDays = 2
    /// Maximum co-use pairs kept, even on "All".
    static let maximumCoUsePairs = 15
    /// Trend lines drawn by default before "Show all".
    static let defaultTrendSubstances = 5
    /// Hard cap on trend lines even with "Show all" on; more than this is an
    /// unreadable tangle, not an insight.
    static let maximumTrendSubstances = 10
    /// Substances listed in the route breakdown.
    static let maximumRouteRows = 10

    // MARK: Entry point

    /// Aggregate everything. `entries` is the **complete** history (so the
    /// previous-period comparison and the "new this period" count have
    /// something to look back at); `range` selects the window. The classes in
    /// `leftOut` (category indices) are counted nowhere: the heatmap and the
    /// hour histogram keep them only under their own category.
    static func compute(
        entries: [UsageEntrySnapshot],
        substances: [UsageSubstanceRef],
        range: UsageTimeRange,
        calendar: Calendar,
        now: Date,
        journalStart: Date? = nil,
        leftOut: Set<Int> = [],
    ) -> UsageAnalyticsResult {
        let all = entries.sorted { $0.timestamp < $1.timestamp }
        let sorted = all.filter { !leftOut.contains($0.categoryIndex) }
        // The journal's first entry: `entries` may be narrowed to a substance
        // filter, and a rate over days counts the days the journal existed.
        let journalStart = journalStart ?? all.first?.timestamp
        let bounds = self.bounds(for: range, entries: all, now: now, journalStart: journalStart)
        let allInRange = all.filter { $0.timestamp >= bounds.start && $0.timestamp <= bounds.end }
        let inRange = allInRange.filter { !leftOut.contains($0.categoryIndex) }

        let dayIndex = groupByDay(inRange, calendar: calendar)
        let overview = self.overview(
            all: sorted, inRange: inRange, bounds: bounds, calendar: calendar,
        )
        // The activity heatmap is a full-history contribution graph: it colors
        // every day the user ever logged, not just the selected range, so a 30-day
        // range still reveals a year of rhythm. The range drives the hour
        // histogram and every other section — but graying out real earlier data
        // here just to match the picker hid history the user actually has.
        let historyBounds = Bounds(
            start: all.first?.timestamp ?? bounds.start,
            end: bounds.end,
            lengthDays: bounds.lengthDays,
            hasPreviousPeriod: false,
        )
        let heatmap = self.heatmap(
            dayIndex: groupByDay(all, calendar: calendar),
            bounds: historyBounds, window: bounds, leftOut: leftOut, calendar: calendar,
        )
        let hours = hourProfile(allInRange, leftOut: leftOut, calendar: calendar)
        let bucketStarts = self.bucketStarts(bounds: bounds, weekly: range.usesWeeklyBuckets, calendar: calendar)
        let ranking = substanceRanking(inRange)
        let bucketDays = range.usesWeeklyBuckets ? 7 : 1
        // The whole history, so a point near the range's start averages the
        // days before it rather than an empty stretch.
        let trends = self.trends(
            sorted.filter { $0.timestamp <= bounds.end }, ranking: ranking, bucketStarts: bucketStarts,
            bucketDays: bucketDays,
            windowDays: range.rollingWindowDays,
            rangeEnd: bounds.end,
            journalStart: journalStart.map { calendar.sessionDayStart(for: $0) },
            ratePerWeek: range.trendPerWeek,
        )
        let axisStart = bucketStarts.first ?? bounds.start
        let axisEnd = max(
            bounds.end,
            (bucketStarts.last ?? bounds.end).addingTimeInterval(Double(bucketDays) * 86_400),
        )
        let doseLevels = self.doseLevels(inRange, ranking: ranking, bucketStarts: bucketStarts, calendar: calendar)
        let routes = routeBreakdown(inRange, ranking: ranking)
        let coUse = coUsePairs(dayIndex: dayIndex)
        let categories = categoryRanking(allInRange)

        return UsageAnalyticsResult(
            range: range,
            substances: substances,
            entryCount: inRange.count,
            commonDoseEntryCount: inRange.count { $0.commonDoses != nil },
            timeAxis: axisStart ... axisEnd,
            overview: overview,
            heatmap: heatmap,
            hours: hours,
            trends: trends,
            doseLevels: doseLevels,
            routes: routes,
            coUse: coUse,
            categories: categories.filter { !leftOut.contains($0.categoryIndex) },
            leftOutCategories: categories.filter { leftOut.contains($0.categoryIndex) },
        )
    }

    // MARK: Windowing

    nonisolated struct Bounds: Sendable {
        let start: Date
        let end: Date
        /// Length of the window in days — the denominator for "per day" and the
        /// offset back to the previous period.
        let lengthDays: Double
        /// `false` for "All", where there is no earlier window to compare to.
        let hasPreviousPeriod: Bool
        /// Where the journal begins inside the window: the journal's first
        /// entry when the window opens before it, else the window's start.
        let loggedStart: Date

        init(start: Date, end: Date, lengthDays: Double, hasPreviousPeriod: Bool, loggedStart: Date? = nil) {
            self.start = start
            self.end = end
            self.lengthDays = lengthDays
            self.hasPreviousPeriod = hasPreviousPeriod
            self.loggedStart = max(start, loggedStart ?? start)
        }

        /// Days of the window the journal covers, at least one — the
        /// denominator for every per-day rate, so a week-old journal read over
        /// "Last 30 Days" is averaged over its week.
        var loggedDays: Double {
            max(1, end.timeIntervalSince(loggedStart) / 86_400)
        }
    }

    /// The selected window. "All" spans the first entry to now; every other
    /// range is a fixed-length window ending now. `journalStart` is the
    /// journal's first entry when `entries` is a narrowed subset of it.
    static func bounds(
        for range: UsageTimeRange,
        entries: [UsageEntrySnapshot],
        now: Date,
        journalStart: Date? = nil,
    ) -> Bounds {
        bounds(for: range, firstTimestamp: entries.first?.timestamp, now: now, journalStart: journalStart)
    }

    /// The selected window, given the earliest entry ("All" starts there) and
    /// the journal's first entry (`firstTimestamp` when not given).
    static func bounds(for range: UsageTimeRange, firstTimestamp: Date?, now: Date, journalStart: Date? = nil) -> Bounds {
        let loggedStart = journalStart ?? firstTimestamp
        guard let days = range.days else {
            let start = firstTimestamp ?? now
            let length = max(1, now.timeIntervalSince(start) / 86_400)
            return Bounds(start: start, end: now, lengthDays: length, hasPreviousPeriod: false, loggedStart: loggedStart)
        }
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        return Bounds(start: start, end: now, lengthDays: Double(days), hasPreviousPeriod: true, loggedStart: loggedStart)
    }

    /// Session-day start → the entries logged that day. Session days (not
    /// calendar days) so a 02:00 dose counts toward the night it belongs to —
    /// the same boundary the journal and every other screen uses.
    static func groupByDay(_ entries: [UsageEntrySnapshot], calendar: Calendar) -> [Date: [UsageEntrySnapshot]] {
        var index: [Date: [UsageEntrySnapshot]] = [:]
        for entry in entries {
            index[calendar.sessionDayStart(for: entry.timestamp), default: []].append(entry)
        }
        return index
    }

    // MARK: Overview

    static func overview(
        all: [UsageEntrySnapshot],
        inRange: [UsageEntrySnapshot],
        bounds: Bounds,
        calendar: Calendar,
    ) -> UsageOverview {
        let previousCount: Int?
        if bounds.hasPreviousPeriod {
            let previousStart = bounds.start.addingTimeInterval(-bounds.lengthDays * 86_400)
            previousCount = all.count { $0.timestamp >= previousStart && $0.timestamp < bounds.start }
        } else {
            previousCount = nil
        }

        let change: Double? = if let previousCount, previousCount > 0 {
            (Double(inRange.count) - Double(previousCount)) / Double(previousCount)
        } else {
            nil
        }

        // Counted by molecule: a branded product and its substance are one.
        var seen = Set<Int>()
        for entry in inRange {
            seen.insert(entry.moleculeIndex)
        }
        // "New" = first-ever dose falls inside the window. `all` is sorted, so
        // the first sighting of a substance, under any of its products, is its debut.
        var debuts: [Int: Date] = [:]
        for entry in all where debuts[entry.moleculeIndex] == nil {
            debuts[entry.moleculeIndex] = entry.timestamp
        }
        let newCount = seen.count { index in
            guard let debut = debuts[index] else { return false }
            return debut >= bounds.start
        }

        var weekdayCounts: [Int: Int] = [:]
        var resolved = 0
        var commonOrAbove = 0
        var heavy = 0
        for entry in inRange {
            weekdayCounts[calendar.component(.weekday, from: entry.timestamp), default: 0] += 1
            guard let level = entry.doseLevelIndex else { continue }
            resolved += 1
            if level >= commonLevelIndex { commonOrAbove += 1 }
            if level >= heavyLevelIndex { heavy += 1 }
        }
        // Ties break toward the earlier weekday so the readout is stable across
        // recomputes rather than flipping with dictionary order.
        let busiest = weekdayCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .first?.key

        return UsageOverview(
            window: windowCount(inRange.map(\.timestamp), bounds: bounds),
            previousEntryCount: previousCount,
            percentChange: change,
            uniqueSubstances: seen.count,
            newSubstances: newCount,
            busiestWeekday: busiest,
            doseResolvedCount: resolved,
            commonOrAboveCount: commonOrAbove,
            heavyCount: heavy,
        )
    }

    /// The count every Usage surface shows: entries inside `bounds` (both ends
    /// included), their average per day the journal covers of the window, and
    /// `buckets` equal-width slices of the whole window, oldest first.
    static func windowCount(_ timestamps: [Date], bounds: Bounds, buckets: Int = 7) -> UsageWindowCount {
        var counts = Array(repeating: 0, count: max(1, buckets))
        let span = bounds.end.timeIntervalSince(bounds.start)
        var total = 0
        for timestamp in timestamps where timestamp >= bounds.start && timestamp <= bounds.end {
            total += 1
            guard span > 0 else {
                counts[counts.count - 1] += 1
                continue
            }
            let offset = timestamp.timeIntervalSince(bounds.start) / span
            counts[min(counts.count - 1, max(0, Int(offset * Double(counts.count))))] += 1
        }
        return UsageWindowCount(
            entryCount: total,
            averagePerDay: Double(total) / bounds.loggedDays,
            buckets: counts,
        )
    }

    /// The count and rate of ``windowCount(_:bounds:buckets:)`` over `range`
    /// ending `now`, with one bucket per journal day the window touches, oldest
    /// first: the Insights card's per-day bars. The first day holds only its
    /// part inside the window, so the buckets still sum to the count.
    /// `journalStart` is the journal's first entry when `timestamps` is a
    /// narrowed subset of it.
    static func windowCount(
        _ timestamps: [Date], range: UsageTimeRange, now: Date,
        calendar: Calendar, boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        journalStart: Date? = nil,
    ) -> UsageWindowCount {
        let bounds = bounds(for: range, firstTimestamp: timestamps.min(), now: now, journalStart: journalStart)
        let firstDay = calendar.journalDay(for: bounds.start, boundaryHour: boundaryHour)
        let lastDay = calendar.journalDay(for: bounds.end, boundaryHour: boundaryHour)
        let dayCount = max(1, (calendar.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0) + 1)
        var counts = Array(repeating: 0, count: dayCount)
        var total = 0
        for timestamp in timestamps where timestamp >= bounds.start && timestamp <= bounds.end {
            total += 1
            let day = calendar.journalDay(for: timestamp, boundaryHour: boundaryHour)
            let offset = calendar.dateComponents([.day], from: firstDay, to: day).day ?? 0
            counts[min(dayCount - 1, max(0, offset))] += 1
        }
        return UsageWindowCount(entryCount: total, averagePerDay: Double(total) / bounds.loggedDays, buckets: counts)
    }

    /// A rate to one decimal. A rate that is above zero and would round to
    /// zero reads "<0.1": a zero beside a count of entries says none were logged.
    static func rateText(_ rate: Double) -> String {
        let floor = 0.1
        if rate > 0, rate < floor / 2 {
            return "<" + floor.formatted(.number.precision(.fractionLength(1)))
        }
        return rate.formatted(.number.precision(.fractionLength(0 ... 1)))
    }

    // MARK: Heatmap + hours

    /// The grid over `bounds` (the history), with each cell marked for whether
    /// it falls in `window`, the selected range (`bounds` itself when not given).
    /// A `leftOut` category is in a cell's per-category split, not its totals.
    static func heatmap(
        dayIndex: [Date: [UsageEntrySnapshot]],
        bounds: Bounds,
        window: Bounds? = nil,
        leftOut: Set<Int> = [],
        calendar: Calendar,
    ) -> UsageHeatmap {
        let rowWeekdays = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        guard let firstWeek = calendar.dateInterval(of: .weekOfYear, for: bounds.start)?.start,
              let lastWeek = calendar.dateInterval(of: .weekOfYear, for: bounds.end)?.start else {
            return UsageHeatmap(weekStarts: [], rowWeekdays: rowWeekdays, cells: [], maxCount: 0, maxCommon: 0)
        }

        var weekStarts: [Date] = []
        var cursor = firstWeek
        // Guard against a pathological range producing an unbounded column list.
        while cursor <= lastWeek, weekStarts.count < 600 {
            weekStarts.append(cursor)
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }

        let startDay = calendar.sessionDayStart(for: bounds.start)
        let endDay = calendar.sessionDayStart(for: bounds.end)
        let windowStartDay = calendar.sessionDayStart(for: max(bounds.start, (window ?? bounds).start))

        var cells: [UsageHeatmapCell] = []
        cells.reserveCapacity(weekStarts.count * 7)
        var maxCount = 0
        var maxCommon = 0.0
        var leftOutMaxCount: [Int: Int] = [:]
        var leftOutMaxCommon: [Int: Double] = [:]
        for weekStart in weekStarts {
            for row in 0 ..< 7 {
                // Noon, so adding days never lands on a DST-skipped hour.
                let noon = calendar.date(byAdding: .day, value: row, to: weekStart)?
                    .addingTimeInterval(12 * 3_600) ?? weekStart
                let day = calendar.sessionDayStart(for: noon)
                let entries = dayIndex[day] ?? []
                var byCategory: [Int: Int] = [:]
                var byCategoryCommon: [Int: Double] = [:]
                var total = 0
                var commonTotal = 0.0
                for entry in entries {
                    byCategory[entry.categoryIndex, default: 0] += 1
                    if let common = entry.commonDoses {
                        byCategoryCommon[entry.categoryIndex, default: 0] += common
                    }
                    guard !leftOut.contains(entry.categoryIndex) else { continue }
                    total += 1
                    commonTotal += entry.commonDoses ?? 0
                }
                maxCount = max(maxCount, total)
                maxCommon = max(maxCommon, commonTotal)
                for (category, count) in byCategory where leftOut.contains(category) {
                    leftOutMaxCount[category] = max(leftOutMaxCount[category] ?? 0, count)
                }
                for (category, common) in byCategoryCommon where leftOut.contains(category) {
                    leftOutMaxCommon[category] = max(leftOutMaxCommon[category] ?? 0, common)
                }
                cells.append(UsageHeatmapCell(
                    date: day,
                    total: total,
                    commonTotal: commonTotal,
                    byCategory: byCategory,
                    byCategoryCommon: byCategoryCommon,
                    inRange: day >= startDay && day <= endDay,
                    inWindow: day >= windowStartDay && day <= endDay,
                ))
            }
        }

        return UsageHeatmap(
            weekStarts: weekStarts, rowWeekdays: rowWeekdays, cells: cells, maxCount: maxCount, maxCommon: maxCommon,
            leftOutMaxCount: leftOutMaxCount, leftOutMaxCommon: leftOutMaxCommon,
        )
    }

    /// 24-bin hour-of-day histograms — overall, per category, and per day. A
    /// `leftOut` category is in its own bins, not the overall ones.
    static func hourProfile(_ entries: [UsageEntrySnapshot], leftOut: Set<Int> = [], calendar: Calendar) -> UsageHourProfile {
        var total = Array(repeating: 0, count: 24)
        var byCategory: [Int: [Int]] = [:]
        var perDayTotal: [Date: [Int]] = [:]
        var perDayCategory: [Date: [Int: [Int]]] = [:]
        var totalCommon = Array(repeating: 0.0, count: 24)
        var byCategoryCommon: [Int: [Double]] = [:]
        var perDayCommon: [Date: [Double]] = [:]
        var perDayCategoryCommon: [Date: [Int: [Double]]] = [:]

        for entry in entries {
            let hour = calendar.component(.hour, from: entry.timestamp)
            let day = calendar.sessionDayStart(for: entry.timestamp)
            byCategory[entry.categoryIndex, default: Array(repeating: 0, count: 24)][hour] += 1
            perDayCategory[day, default: [:]][entry.categoryIndex, default: Array(repeating: 0, count: 24)][hour] += 1
            if let common = entry.commonDoses {
                byCategoryCommon[entry.categoryIndex, default: Array(repeating: 0.0, count: 24)][hour] += common
                perDayCategoryCommon[day, default: [:]][entry.categoryIndex, default: Array(repeating: 0.0, count: 24)][hour] += common
            }
            guard !leftOut.contains(entry.categoryIndex) else { continue }
            total[hour] += 1
            perDayTotal[day, default: Array(repeating: 0, count: 24)][hour] += 1
            guard let common = entry.commonDoses else { continue }
            totalCommon[hour] += common
            perDayCommon[day, default: Array(repeating: 0.0, count: 24)][hour] += common
        }

        // Every logged day, so a tap on one only a left-out class fills finds
        // its bins under that class's pill.
        var byDay: [Date: UsageHourBins] = [:]
        for (day, categories) in perDayCategory {
            byDay[day] = UsageHourBins(
                total: perDayTotal[day] ?? Array(repeating: 0, count: 24), byCategory: categories,
                totalCommon: perDayCommon[day] ?? Array(repeating: 0.0, count: 24),
                byCategoryCommon: perDayCategoryCommon[day] ?? [:],
            )
        }
        return UsageHourProfile(
            all: UsageHourBins(
                total: total, byCategory: byCategory,
                totalCommon: totalCommon, byCategoryCommon: byCategoryCommon,
            ),
            byDay: byDay,
        )
    }

    // MARK: Bucketing

    /// The bucket start dates spanning the window — one per day, or one per
    /// week when `weekly`. Always includes the final partial bucket.
    static func bucketStarts(bounds: Bounds, weekly: Bool, calendar: Calendar) -> [Date] {
        let component: Calendar.Component = weekly ? .weekOfYear : .day
        let first: Date = if weekly {
            calendar.dateInterval(of: .weekOfYear, for: bounds.start)?.start
                ?? calendar.sessionDayStart(for: bounds.start)
        } else {
            calendar.sessionDayStart(for: bounds.start)
        }
        let last: Date = if weekly {
            calendar.dateInterval(of: .weekOfYear, for: bounds.end)?.start ?? first
        } else {
            calendar.sessionDayStart(for: bounds.end)
        }

        var result: [Date] = []
        var cursor = first
        while cursor <= last, result.count < 800 {
            result.append(cursor)
            guard let next = calendar.date(byAdding: component, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    /// The bucket a timestamp falls into, given ascending `bucketStarts`.
    /// Returns the last bucket whose start is `<=` the timestamp.
    static func bucket(for date: Date, in bucketStarts: [Date]) -> Date? {
        guard let firstStart = bucketStarts.first, date >= firstStart else {
            return bucketStarts.first
        }
        var low = 0
        var high = bucketStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if bucketStarts[mid] <= date {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return bucketStarts[low]
    }

    /// Substance indices ranked by entry count, descending; ties by index so the
    /// order is stable.
    static func substanceRanking(_ entries: [UsageEntrySnapshot]) -> [(substanceIndex: Int, count: Int)] {
        var counts: [Int: Int] = [:]
        for entry in entries {
            counts[entry.substanceIndex, default: 0] += 1
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (substanceIndex: $0.key, count: $0.value) }
    }

    static func categoryRanking(_ entries: [UsageEntrySnapshot]) -> [(categoryIndex: Int, count: Int)] {
        var counts: [Int: Int] = [:]
        for entry in entries {
            counts[entry.categoryIndex, default: 0] += 1
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (categoryIndex: $0.key, count: $0.value) }
    }

    // MARK: Trends

    /// Rolling frequency (entries per week) per substance, sampled once per
    /// bucket.
    ///
    /// Each point is plotted at its bucket's start but its window **closes at
    /// the bucket's end** (clamped to `rangeEnd`), so the newest point reflects
    /// everything logged up to now instead of dipping toward zero just because
    /// the current week is young. The window is half-open on the left:
    /// `(close - window, close]`.
    ///
    /// The value is always normalized to entries **per week**, whatever the
    /// window is, so the y-axis means the same thing on 7D and on All.
    ///
    /// `entries` is the history up to `rangeEnd`, reaching back past the first
    /// bucket, so a point at the range's start holds a true average of the days
    /// before it. `journalStart` is the day the journal begins: a bucket whose
    /// window would open before it is left out, since an average over days
    /// with no journal draws a climb from zero that never happened. A journal
    /// younger than the window has no points at all.
    static func trends(
        _ entries: [UsageEntrySnapshot],
        ranking: [(substanceIndex: Int, count: Int)],
        bucketStarts: [Date],
        bucketDays: Int,
        windowDays: Int,
        rangeEnd: Date,
        journalStart: Date? = nil,
        ratePerWeek: Bool = true,
    ) -> [UsageTrendSeries] {
        guard !bucketStarts.isEmpty, windowDays > 0 else { return [] }
        let top = ranking.prefix(maximumTrendSubstances)
        let window = Double(windowDays) * 86_400
        let bucketSpan = Double(bucketDays) * 86_400
        // Per-week rate normalizes the window to a week; raw (7D) leaves each
        // bucket as its own count, which with a one-day window is a per-day bucket.
        let perWeek = ratePerWeek ? 7.0 / Double(windowDays) : 1.0

        // Each entry carried as (timestamp, common-dose value) so a bucket's
        // window can sum both the count and the common-dose total in one pass.
        var eventsBySubstance: [Int: [(date: Date, common: Double?)]] = [:]
        for entry in entries {
            eventsBySubstance[entry.substanceIndex, default: []]
                .append((entry.timestamp, entry.commonDoses))
        }

        // Measured on the bucket's own end rather than the clamped close, so
        // the youngest bucket is judged like the others.
        let drawnStarts = bucketStarts.filter { start in
            guard let journalStart else { return true }
            return start.addingTimeInterval(bucketSpan - window) >= journalStart
        }
        guard let earliest = drawnStarts.first else {
            return top.map { UsageTrendSeries(substanceIndex: $0.substanceIndex, points: [], hasCommonDoses: false) }
        }
        let reach = earliest.addingTimeInterval(bucketSpan - window)

        return top.map { item in
            let events = (eventsBySubstance[item.substanceIndex] ?? [])
                .filter { $0.date > reach }
                .sorted { $0.date < $1.date }
            let hasCommon = events.contains { $0.common != nil }
            let points = drawnStarts.map { start in
                let close = min(start.addingTimeInterval(bucketSpan), rangeEnd)
                let lower = close.addingTimeInterval(-window)
                var count = 0
                var common = 0.0
                for event in events where event.date > lower && event.date <= close {
                    count += 1
                    common += event.common ?? 0
                }
                return UsageTrendPoint(
                    date: start,
                    value: Double(count) * perWeek,
                    commonValue: common * perWeek,
                )
            }
            return UsageTrendSeries(
                substanceIndex: item.substanceIndex,
                points: points,
                hasCommonDoses: hasCommon,
            )
        }
    }

    // MARK: Dose levels

    static func doseLevels(
        _ entries: [UsageEntrySnapshot],
        ranking: [(substanceIndex: Int, count: Int)],
        bucketStarts: [Date],
        calendar _: Calendar,
    ) -> UsageDoseLevelBreakdown {
        var overall: [Date: [Int: Int]] = [:]
        var perSubstance: [Int: [Date: [Int: Int]]] = [:]
        var resolved = 0

        for entry in entries {
            guard let level = entry.doseLevelIndex,
                  let bucketDate = bucket(for: entry.timestamp, in: bucketStarts) else { continue }
            resolved += 1
            overall[bucketDate, default: [:]][level, default: 0] += 1
            perSubstance[entry.substanceIndex, default: [:]][bucketDate, default: [:]][level, default: 0] += 1
        }

        func buckets(from map: [Date: [Int: Int]]) -> [UsageDoseLevelBucket] {
            map.sorted { $0.key < $1.key }
                .map { UsageDoseLevelBucket(date: $0.key, counts: $0.value) }
        }

        let selectable = ranking
            .map(\.substanceIndex)
            .filter { perSubstance[$0] != nil }

        return UsageDoseLevelBreakdown(
            overall: buckets(from: overall),
            bySubstance: perSubstance.mapValues(buckets(from:)),
            selectableSubstances: selectable,
            resolvedEntries: resolved,
            totalEntries: entries.count,
        )
    }

    // MARK: Routes

    /// Every substance's row: entry total, common-dose total, and the per-route
    /// split of each. Emits **all** substances (not a top-N slice) so the view
    /// can rank by entries *or* common-dose units — the two orderings differ, and
    /// truncating to the count leaders here would hide the substances that only
    /// lead once each dose is weighed by its common dose.
    static func routeBreakdown(
        _ entries: [UsageEntrySnapshot],
        ranking: [(substanceIndex: Int, count: Int)],
    ) -> UsageRouteBreakdown {
        var routeTotals: [Int: Int] = [:]
        var perSubstanceCount: [Int: [Int: Int]] = [:]
        var perSubstanceCommon: [Int: [Int: Double]] = [:]
        // Tracked separately from the summed common total so a substance with a
        // real 0-sum (every dose rounds to nothing) stays distinct from one with
        // no common-dose data at all.
        var hasCommon: Set<Int> = []
        for entry in entries {
            routeTotals[entry.routeIndex, default: 0] += 1
            perSubstanceCount[entry.substanceIndex, default: [:]][entry.routeIndex, default: 0] += 1
            if let common = entry.commonDoses {
                perSubstanceCommon[entry.substanceIndex, default: [:]][entry.routeIndex, default: 0] += common
                hasCommon.insert(entry.substanceIndex)
            }
        }

        let rows = ranking.compactMap { item -> UsageRouteRow? in
            guard let split = perSubstanceCount[item.substanceIndex] else { return nil }
            let commonByRoute = perSubstanceCommon[item.substanceIndex] ?? [:]
            let sorted = split
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .map { (routeIndex: $0.key, count: $0.value, common: commonByRoute[$0.key] ?? 0) }
            let commonTotal = hasCommon.contains(item.substanceIndex)
                ? commonByRoute.values.reduce(0, +)
                : nil
            return UsageRouteRow(
                substanceIndex: item.substanceIndex,
                total: item.count,
                commonTotal: commonTotal,
                byRoute: sorted,
            )
        }

        let distinct = routeTotals
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)

        return UsageRouteBreakdown(rows: rows, distinctRoutes: distinct)
    }

    // MARK: Co-use

    /// Molecule pairs logged on the same session day, ranked by how many days
    /// they co-occur. Below ``minimumCoUseDays`` a pair is a coincidence, not a
    /// habit, so it never surfaces. Every row of one molecule counts as that
    /// molecule (``UsageEntrySnapshot/moleculeIndex``): Concerta and a Ritalin
    /// booster are one substance, never a pair, and their days with Adderall
    /// add up to one methylphenidate pair.
    static func coUsePairs(dayIndex: [Date: [UsageEntrySnapshot]]) -> [UsageCoUsePair] {
        var pairDays: [PairKey: Int] = [:]
        var soloDays: [Int: Int] = [:]
        // Per molecule, the days each of its rows was logged on.
        var rowDays: [Int: [Int: Int]] = [:]

        for (_, dayEntries) in dayIndex {
            var present = Set<Int>()
            var rowsPresent = Set<Int>()
            for entry in dayEntries {
                present.insert(entry.moleculeIndex)
                if rowsPresent.insert(entry.substanceIndex).inserted {
                    rowDays[entry.moleculeIndex, default: [:]][entry.substanceIndex, default: 0] += 1
                }
            }
            for molecule in present {
                soloDays[molecule, default: 0] += 1
            }
            let ordered = present.sorted()
            guard ordered.count >= 2 else { continue }
            for i in 0 ..< (ordered.count - 1) {
                for j in (i + 1) ..< ordered.count {
                    pairDays[PairKey(first: ordered[i], second: ordered[j]), default: 0] += 1
                }
            }
        }

        // A molecule's most-logged row, the lower index on a tie.
        func row(of molecule: Int) -> Int {
            let rows = rowDays[molecule] ?? [:]
            return rows.min { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }?.key ?? molecule
        }
        func spansRows(_ molecule: Int) -> Bool {
            (rowDays[molecule]?.count ?? 0) > 1
        }

        let ranked = pairDays
            .filter { $0.value >= minimumCoUseDays }
            .map { key, days in
                let union = (soloDays[key.first] ?? 0) + (soloDays[key.second] ?? 0) - days
                let sides = [
                    (row: row(of: key.first), spans: spansRows(key.first)),
                    (row: row(of: key.second), spans: spansRows(key.second)),
                ].sorted { $0.row < $1.row }
                return UsageCoUsePair(
                    firstIndex: sides[0].row, secondIndex: sides[1].row,
                    days: days, unionDays: max(union, days),
                    firstSpansRows: sides[0].spans, secondSpansRows: sides[1].spans,
                )
            }
            .sorted {
                if $0.days != $1.days { return $0.days > $1.days }
                if $0.firstIndex != $1.firstIndex { return $0.firstIndex < $1.firstIndex }
                return $0.secondIndex < $1.secondIndex
            }
        return Array(ranked.prefix(maximumCoUsePairs))
    }

    nonisolated struct PairKey: Hashable, Sendable {
        let first: Int
        let second: Int
    }

    // MARK: Weekday occurrences

    /// How many times each weekday falls inside the part of the window the
    /// journal covers: the denominator of a per-weekday average, on a partial
    /// range and on a journal younger than the range.
    static func weekdayOccurrences(bounds: Bounds, calendar: Calendar) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        var cursor = calendar.startOfDay(for: bounds.loggedStart)
        let end = bounds.end
        var guardRail = 0
        while cursor <= end, guardRail < 4_000 {
            counts[calendar.component(.weekday, from: cursor), default: 0] += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
            guardRail += 1
        }
        return counts
    }
}
