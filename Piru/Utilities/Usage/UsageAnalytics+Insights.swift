import Foundation

/// The statistics behind the Usage sections that read the journal index. Each
/// is a `static` function over the index, so it is tested without a store and
/// costs nothing when its section is hidden.
nonisolated extension UsageAnalytics {
    /// Days of use before a substance has breaks worth drawing.
    static let minimumGapDays = 4
    /// Days of use before a typical first and last dose mean anything.
    static let minimumSpanDays = 5
    /// Doses in one unit before their amounts make a distribution.
    static let minimumAmounts = 5
    /// Days with a second dose before the wait between doses is a habit.
    static let minimumMultiDoseDays = 3
    /// The longest wait the half-hour bins hold; longer ones share the last bin.
    static let waitCeilingHours = 12
    /// Two substances count as taken together when their first doses of a day
    /// fall within this many hours.
    static let orderWindowHours = 6.0
    static let minimumOrderDays = 5
    /// The share of days one side must come first for the order to be steady.
    static let orderShare = 0.75
    /// A typical lag under this is two taps of one log, not an order.
    static let minimumOrderLagMinutes = 10.0
    static let maximumOrderPairs = 12
    static let minimumSessions = 5
    static let minimumFeltCheckIns = 6
    /// Check-ins are read for this many hours after a substance's first dose.
    static let feltHours = 12
    /// Ratings an hour needs before its mean is drawn.
    static let minimumFeltRatings = 2
    static let minimumRunDays = 3
    /// Days with this many substances or more share the last column.
    static let dayStackCeiling = 8
    static let minimumDayStackDays = 7
    static let minimumLabeledEntries = 5
    static let minimumHeartReadings = 5
    /// Doses further apart than this share no response window and no come-up.
    static let heartClusterGapHours = 12
    /// Heart rate is read over at most this many of the range's latest days.
    static let heartDays = 90
    static let maximumHourRows = 12
    static let minimumHourRowEntries = 5

    // MARK: Entry point

    /// The statistics for `wanted`, over `range` of `journal`. `journalStart`
    /// is the journal's first entry when `journal.entries` is narrowed to a
    /// substance filter; `leftOut` is the category indices counted nowhere.
    static func insights(
        _ wanted: Set<UsageSectionID>,
        journal: UsageJournalSnapshot,
        range: UsageTimeRange,
        calendar: Calendar,
        now: Date,
        journalStart: Date? = nil,
        leftOut: Set<Int> = [],
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> UsageInsights {
        let all = journal.entries.sorted { $0.timestamp < $1.timestamp }
        let journalStart = journalStart ?? all.first?.timestamp
        let bounds = self.bounds(for: range, entries: all, now: now, journalStart: journalStart)
        let index = UsageJournalIndex(
            sorted: all, bounds: bounds, leftOut: leftOut, calendar: calendar, boundaryHour: boundaryHour,
        )

        var insights = UsageInsights()
        insights.labels = journal.labels
        insights.firstDay = index.firstDay
        insights.dayCount = index.dayCount
        insights.calendar = calendar

        if wanted.contains(.weekClock) { insights.weekClock = weekClock(index) }
        if wanted.contains(.hourRows) { insights.hourRows = hourRows(index) }
        if wanted.contains(.daySpan) { insights.daySpans = daySpans(index) }
        if wanted.contains(.timeline) { insights.timeline = timeline(index) }
        if wanted.contains(.gaps) { insights.gaps = gaps(index) }
        if wanted.contains(.runs) { insights.runs = runs(index) }
        if wanted.contains(.firsts) {
            insights.firsts = debuts(all.filter { !leftOut.contains($0.categoryIndex) }, bounds: bounds)
        }
        if wanted.contains(.classMix) {
            let starts = bucketStarts(bounds: bounds, weekly: range.usesWeeklyBuckets, calendar: calendar)
            insights.classMix = classMix(index, bucketStarts: starts)
        }
        if wanted.contains(.amounts) { insights.amounts = amounts(index, units: journal.labels.units) }
        if wanted.contains(.dayDoses) { insights.dayDoses = dayDoses(index) }
        if wanted.contains(.order) { insights.order = orderPairs(index) }
        if wanted.contains(.dayStack) { insights.dayStack = dayStack(index) }
        if wanted.contains(.sessions) { insights.sessions = sessionStats(index) }
        if wanted.contains(.felt) { insights.felt = felt(index, notes: journal.notes) }
        if wanted.contains(.tags) { insights.tags = labelCounts(index) { $0.tags } }
        if wanted.contains(.meals) { insights.meals = labelCounts(index) { $0.meal.map { [$0] } ?? [] } }
        if wanted.contains(.places) { insights.places = labelCounts(index) { $0.place.map { [$0] } ?? [] } }
        if wanted.contains(.sites) { insights.sites = labelCounts(index) { $0.site.map { [$0] } ?? [] } }
        return insights
    }

    // MARK: When

    static func weekClock(_ index: UsageJournalIndex) -> UsageWeekClock {
        let rowWeekdays = (0 ..< 7).map { (index.calendar.firstWeekday - 1 + $0) % 7 + 1 }
        var rowOf = Array(repeating: 0, count: 8)
        for (row, weekday) in rowWeekdays.enumerated() {
            rowOf[weekday] = row
        }
        var total = UsageHourGrid(rows: 7)
        var byCategory: [Int: UsageHourGrid] = [:]
        func add(_ entry: UsageJournalIndex.Entry, counted: Bool) {
            let row = rowOf[min(max(entry.weekday, 1), 7)]
            let hour = Int(entry.clock)
            byCategory[entry.snapshot.categoryIndex, default: UsageHourGrid(rows: 7)]
                .add(row: row, hour: hour, common: entry.snapshot.commonDoses)
            if counted { total.add(row: row, hour: hour, common: entry.snapshot.commonDoses) }
        }
        for entry in index.entries {
            add(entry, counted: true)
        }
        for entry in index.leftOut {
            add(entry, counted: false)
        }
        let occurrences = weekdayOccurrences(bounds: index.bounds, calendar: index.calendar)
        return UsageWeekClock(
            rowWeekdays: rowWeekdays,
            firstHour: index.boundaryHour,
            total: total,
            byCategory: byCategory,
            occurrences: rowWeekdays.map { occurrences[$0] ?? 0 },
        )
    }

    static func hourRows(_ index: UsageJournalIndex) -> UsageHourRows {
        let rows = index.ranking
            .filter { $0.count >= minimumHourRowEntries }
            .prefix(maximumHourRows)
            .map { item in
                var counts = Array(repeating: 0, count: 24)
                for position in index.bySubstance[item.substanceIndex] ?? [] {
                    counts[min(max(Int(index.entries[position].clock), 0), 23)] += 1
                }
                return UsageHourRow(substanceIndex: item.substanceIndex, counts: counts, total: item.count)
            }
        return UsageHourRows(rows: Array(rows), firstHour: index.boundaryHour)
    }

    static func daySpans(_ index: UsageJournalIndex) -> UsageDaySpans {
        var bySubstance: [Int: UsageDaySpan] = [:]
        var selectable: [Int] = []
        for substance in index.substancesByDays {
            guard let positions = index.bySubstance[substance],
                  (index.daysBySubstance[substance]?.count ?? 0) >= minimumSpanDays else { continue }
            var days: [UsageDaySpanDay] = []
            var multiDose = 0
            var cursor = 0
            while cursor < positions.count {
                let first = index.entries[positions[cursor]]
                var end = cursor
                while end + 1 < positions.count, index.entries[positions[end + 1]].day == first.day {
                    end += 1
                }
                if end > cursor { multiDose += 1 }
                days.append(UsageDaySpanDay(day: first.day, first: first.clock, last: index.entries[positions[end]].clock))
                cursor = end + 1
            }
            guard let typicalFirst = median(days.map(\.first)), let typicalLast = median(days.map(\.last)) else { continue }
            let spread = median(days.map { abs($0.first - typicalFirst) }) ?? 0
            bySubstance[substance] = UsageDaySpan(
                substanceIndex: substance, days: days,
                typicalFirst: typicalFirst, typicalLast: typicalLast,
                firstSpreadMinutes: spread * 60, multiDoseDays: multiDose,
            )
            selectable.append(substance)
        }
        return UsageDaySpans(bySubstance: bySubstance, selectable: selectable, firstHour: index.boundaryHour)
    }

    // MARK: How often

    /// Ascending journal days as stretches of consecutive ones.
    static func runs(of days: [Int]) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        for day in days {
            if let last = runs.last, day <= last.upperBound + 1 {
                runs[runs.count - 1] = last.lowerBound ... max(day, last.upperBound)
            } else {
                runs.append(day ... day)
            }
        }
        return runs
    }

    static func timeline(_ index: UsageJournalIndex) -> UsageTimeline {
        UsageTimeline(rows: index.substancesByDays.map { substance in
            let days = index.daysBySubstance[substance] ?? []
            return UsageTimelineRow(substanceIndex: substance, runs: runs(of: days), dayCount: days.count)
        })
    }

    static func gaps(_ index: UsageJournalIndex) -> [UsageGapRow] {
        index.substancesByDays.compactMap { substance in
            guard let days = index.daysBySubstance[substance], days.count >= minimumGapDays,
                  let last = days.last else { return nil }
            let gaps = zip(days, days.dropFirst()).map { $1 - $0 }
            guard let typical = median(gaps.map(Double.init)) else { return nil }
            return UsageGapRow(
                substanceIndex: substance, useDays: days.count, gaps: gaps,
                typicalGap: typical, sinceLast: max(0, index.today - last),
            )
        }
    }

    static func runs(_ index: UsageJournalIndex) -> [UsageRunRow] {
        index.daysBySubstance.compactMap { substance, days -> UsageRunRow? in
            let stretches = runs(of: days)
            // The latest of equally long stretches, so a routine still
            // running is the one named.
            guard let longest = stretches.reversed().max(by: { $0.count < $1.count }),
                  longest.count >= minimumRunDays, let last = stretches.last else { return nil }
            return UsageRunRow(
                substanceIndex: substance,
                longest: longest.count,
                longestEnd: longest.upperBound,
                current: last.upperBound >= index.today - 1 ? last.count : 0,
            )
        }
        .sorted { $0.longest == $1.longest ? $0.substanceIndex < $1.substanceIndex : $0.longest > $1.longest }
    }

    /// The substances whose first entry in `history` (the whole journal, oldest
    /// first) falls inside `bounds`, newest first. A substance's products are
    /// one substance: the row named is the one its first entry was logged as.
    static func debuts(_ history: [UsageEntrySnapshot], bounds: Bounds) -> [UsageDebut] {
        var seen: Set<Int> = []
        var debuts: [UsageDebut] = []
        for entry in history where seen.insert(entry.moleculeIndex).inserted {
            guard entry.timestamp >= bounds.start, entry.timestamp <= bounds.end else { continue }
            debuts.append(UsageDebut(substanceIndex: entry.substanceIndex, date: entry.timestamp))
        }
        return debuts.reversed()
    }

    static func classMix(_ index: UsageJournalIndex, bucketStarts: [Date]) -> UsageClassMix {
        var counts: [Date: [Int: Int]] = [:]
        var common: [Date: [Int: Double]] = [:]
        var totals: [Int: Int] = [:]
        var hasCommon = false
        for entry in index.entries {
            guard let bucket = bucket(for: entry.snapshot.timestamp, in: bucketStarts) else { continue }
            let category = entry.snapshot.categoryIndex
            counts[bucket, default: [:]][category, default: 0] += 1
            totals[category, default: 0] += 1
            if let value = entry.snapshot.commonDoses {
                common[bucket, default: [:]][category, default: 0] += value
                hasCommon = true
            }
        }
        return UsageClassMix(
            buckets: counts.keys.sorted().map {
                UsageStackBucket(date: $0, counts: counts[$0] ?? [:], common: common[$0] ?? [:])
            },
            categories: totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key),
            hasCommonDoses: hasCommon,
        )
    }

    // MARK: How much

    static func amounts(_ index: UsageJournalIndex, units: [UsageUnit]) -> UsageAmounts {
        var bySubstance: [Int: UsageAmountProfile] = [:]
        for (substance, positions) in index.bySubstance {
            // Masses convert into one another and share a family; any other
            // unit is a family of its own.
            let massFamily = -1
            var families: [Int: [(value: Double, unit: Int, level: Int?)]] = [:]
            for position in positions {
                let snapshot = index.entries[position].snapshot
                guard let amount = snapshot.amount, amount > 0, let unit = snapshot.unitIndex,
                      units.indices.contains(unit) else { continue }
                let family = units[unit].milligrams == nil ? unit : massFamily
                families[family, default: []].append((amount, unit, snapshot.doseLevelIndex))
            }
            guard let family = families.max(by: {
                $0.value.count == $1.value.count ? $0.key > $1.key : $0.value.count < $1.value.count
            }), family.value.count >= minimumAmounts else { continue }

            // Masses read in the unit most of them were logged in.
            var unitCounts: [Int: Int] = [:]
            for item in family.value {
                unitCounts[item.unit, default: 0] += 1
            }
            guard let displayUnit = unitCounts.max(by: {
                $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
            })?.key else { continue }
            let displayMilligrams = units[displayUnit].milligrams
            let doses: [(value: Double, level: Int?)] = family.value.map { item in
                guard let displayMilligrams, displayMilligrams > 0, let milligrams = units[item.unit].milligrams else {
                    return (item.value, item.level)
                }
                return (item.value * milligrams / displayMilligrams, item.level)
            }
            bySubstance[substance] = amountProfile(substance: substance, unit: displayUnit, doses: doses)
        }
        return UsageAmounts(
            bySubstance: bySubstance,
            selectable: index.ranking.map(\.substanceIndex).filter { bySubstance[$0] != nil },
        )
    }

    /// The histogram of one substance's `doses` (amount and dose level), in
    /// bins a nice step wide. An amount more than twice the 95th percentile
    /// would flatten the rest into one bin, so the bins stop at that
    /// percentile and the last one holds everything above.
    static func amountProfile(substance: Int, unit: Int, doses: [(value: Double, level: Int?)]) -> UsageAmountProfile {
        let sorted = doses.map(\.value).sorted()
        let lowest = sorted.first ?? 0
        let highest = sorted.last ?? 0
        let ninetyFifth = quantile(sorted, 0.95) ?? highest
        let top = highest > ninetyFifth * 2 && ninetyFifth > lowest ? ninetyFifth : highest
        let step = top > lowest ? niceStep(span: top - lowest, target: 10) : max(lowest, 1)
        let start = top > lowest ? (lowest / step).rounded(.down) * step : lowest
        let binCount = top > lowest ? min(16, Int(((top - start) / step + 1e-9).rounded(.down)) + 1) : 1

        var counts = Array(repeating: 0, count: binCount)
        var levels = Array(repeating: [Int: Int](), count: binCount)
        for dose in doses {
            let bin = min(binCount - 1, max(0, Int((dose.value - start) / step + 1e-9)))
            counts[bin] += 1
            if let level = dose.level {
                levels[bin][level, default: 0] += 1
            }
        }
        let bins = (0 ..< binCount).map { bin in
            UsageAmountBin(
                lower: start + Double(bin) * step,
                upper: start + Double(bin + 1) * step,
                count: counts[bin],
                level: levels[bin].max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key,
            )
        }
        return UsageAmountProfile(
            substanceIndex: substance, unitIndex: unit, bins: bins,
            typical: median(sorted) ?? lowest,
            low: quantile(sorted, 0.1) ?? lowest,
            high: quantile(sorted, 0.9) ?? highest,
            count: sorted.count,
            overflows: top < highest,
        )
    }

    static func dayDoses(_ index: UsageJournalIndex) -> UsageDayDoses {
        let overflowBin = waitCeilingHours * 2
        var bySubstance: [Int: UsageDayDoseProfile] = [:]
        for (substance, positions) in index.bySubstance {
            var split = Array(repeating: 0, count: 4)
            var perDay: [Double] = []
            var waitBins = Array(repeating: 0, count: overflowBin + 1)
            var waits: [Double] = []
            var cursor = 0
            while cursor < positions.count {
                let day = index.entries[positions[cursor]].day
                var end = cursor
                while end + 1 < positions.count, index.entries[positions[end + 1]].day == day {
                    let wait = index.entries[positions[end + 1]].snapshot.timestamp
                        .timeIntervalSince(index.entries[positions[end]].snapshot.timestamp) / 60
                    waits.append(wait)
                    waitBins[min(overflowBin, max(0, Int(wait / 30)))] += 1
                    end += 1
                }
                let doses = end - cursor + 1
                split[min(doses, 4) - 1] += 1
                perDay.append(Double(doses))
                cursor = end + 1
            }
            guard perDay.count >= minimumSpanDays, perDay.count - split[0] >= minimumMultiDoseDays else { continue }
            bySubstance[substance] = UsageDayDoseProfile(
                substanceIndex: substance, daySplit: split,
                typicalPerDay: Int((median(perDay) ?? 1).rounded()),
                waitBins: waitBins, typicalWaitMinutes: median(waits),
            )
        }
        return UsageDayDoses(
            bySubstance: bySubstance,
            selectable: index.ranking.map(\.substanceIndex).filter { bySubstance[$0] != nil },
        )
    }

    // MARK: Together

    /// The pairs whose first doses of a day keep one order. Rows of one
    /// molecule never pair: a second dose of the same substance is a redose,
    /// which Doses in a day reads.
    static func orderPairs(_ index: UsageJournalIndex) -> [UsageOrderPair] {
        var lags: [PairKey: [Double]] = [:]
        var firstDoses: [Int: (molecule: Int, at: Date)] = [:]
        var day = -1
        func flush() {
            let present = firstDoses.sorted { $0.key < $1.key }
            guard present.count >= 2 else { return }
            for i in 0 ..< (present.count - 1) {
                for j in (i + 1) ..< present.count where present[i].value.molecule != present[j].value.molecule {
                    let lag = present[j].value.at.timeIntervalSince(present[i].value.at) / 60
                    guard abs(lag) <= orderWindowHours * 60 else { continue }
                    lags[PairKey(first: present[i].key, second: present[j].key), default: []].append(lag)
                }
            }
        }
        for entry in index.entries {
            if entry.day != day {
                flush()
                firstDoses.removeAll(keepingCapacity: true)
                day = entry.day
            }
            if firstDoses[entry.snapshot.substanceIndex] == nil {
                firstDoses[entry.snapshot.substanceIndex] = (entry.snapshot.moleculeIndex, entry.snapshot.timestamp)
            }
        }
        flush()

        return lags.compactMap { key, lags -> UsageOrderPair? in
            guard lags.count >= minimumOrderDays else { return nil }
            let forward = lags.filter { $0 > 0 }
            let backward = lags.filter { $0 < 0 }.map(abs)
            let (first, second, ordered) = forward.count >= backward.count
                ? (key.first, key.second, forward)
                : (key.second, key.first, backward)
            guard Double(ordered.count) >= Double(lags.count) * orderShare,
                  let typical = median(ordered), typical >= minimumOrderLagMinutes else { return nil }
            return UsageOrderPair(
                firstIndex: first, secondIndex: second,
                days: lags.count, orderedDays: ordered.count, typicalLagMinutes: typical,
            )
        }
        .sorted {
            if $0.orderedDays != $1.orderedDays { return $0.orderedDays > $1.orderedDays }
            if $0.firstIndex != $1.firstIndex { return $0.firstIndex < $1.firstIndex }
            return $0.secondIndex < $1.secondIndex
        }
        .prefix(maximumOrderPairs)
        .map(\.self)
    }

    static func dayStack(_ index: UsageJournalIndex) -> UsageDayStack {
        var counts = Array(repeating: 0, count: dayStackCeiling)
        var perDay: [Double] = []
        var most = 0
        var mostDay = 0
        var molecules: Set<Int> = []
        var day = -1
        func flush() {
            guard !molecules.isEmpty else { return }
            counts[min(molecules.count, dayStackCeiling) - 1] += 1
            perDay.append(Double(molecules.count))
            if molecules.count >= most {
                most = molecules.count
                mostDay = day
            }
        }
        for entry in index.entries {
            if entry.day != day {
                flush()
                molecules.removeAll(keepingCapacity: true)
                day = entry.day
            }
            molecules.insert(entry.snapshot.moleculeIndex)
        }
        flush()
        return UsageDayStack(
            counts: counts, typical: Int((median(perDay) ?? 0).rounded()), most: most, mostDay: mostDay,
        )
    }

    // MARK: Sessions

    /// Session lengths over the range. A session of Quiet meds alone is a
    /// routine and is left out, as the Journal draws it as a maintenance row.
    static func sessionStats(_ index: UsageJournalIndex) -> UsageSessionStats {
        var sessions: [Int: (first: Date, last: Date, doses: Int, allBackground: Bool)] = [:]
        for entry in index.entries {
            guard let session = entry.snapshot.sessionIndex else { continue }
            let at = entry.snapshot.timestamp
            if var known = sessions[session] {
                known.last = max(known.last, at)
                known.first = min(known.first, at)
                known.doses += 1
                known.allBackground = known.allBackground && entry.snapshot.isBackground
                sessions[session] = known
            } else {
                sessions[session] = (at, at, 1, entry.snapshot.isBackground)
            }
        }
        let counted = sessions.values.filter { !$0.allBackground }
        var buckets = Array(repeating: 0, count: 6)
        var lengths: [Double] = []
        var longest = 0.0
        var longestStart: Date?
        for session in counted {
            let minutes = session.last.timeIntervalSince(session.first) / 60
            guard session.doses > 1 else {
                buckets[0] += 1
                continue
            }
            lengths.append(minutes)
            switch minutes {
            case ..<60: buckets[1] += 1
            case ..<180: buckets[2] += 1
            case ..<360: buckets[3] += 1
            case ..<720: buckets[4] += 1
            default: buckets[5] += 1
            }
            if minutes > longest || (minutes == longest && session.first < (longestStart ?? .distantFuture)) {
                longest = minutes
                longestStart = session.first
            }
        }
        return UsageSessionStats(
            count: counted.count,
            typicalMinutes: median(lengths),
            typicalDoses: Int((median(counted.map { Double($0.doses) }) ?? 0).rounded()),
            buckets: buckets,
            longestMinutes: longest,
            longestStart: longestStart,
        )
    }

    /// Check-in mood and energy by whole hours after a substance's first dose
    /// of the session, and each session's highest Shulgin rating. A check-in
    /// is read for every substance of its session that was already taken; a
    /// Quiet med is never the subject of one.
    static func felt(_ index: UsageJournalIndex, notes: [UsageNoteSnapshot]) -> UsageFelt {
        var firstDoses: [Int: [Int: Date]] = [:]
        for entry in index.entries where !entry.snapshot.isBackground {
            guard let session = entry.snapshot.sessionIndex else { continue }
            if firstDoses[session]?[entry.snapshot.substanceIndex] == nil {
                firstDoses[session, default: [:]][entry.snapshot.substanceIndex] = entry.snapshot.timestamp
            }
        }

        var sums: [Int: FeltSums] = [:]
        var rated = 0
        for note in notes where note.timestamp >= index.bounds.start && note.timestamp <= index.bounds.end {
            guard let doses = firstDoses[note.sessionIndex] else { continue }
            let isRated = note.mood != nil || note.energy != nil
            if isRated { rated += 1 }
            for (substance, firstDose) in doses where firstDose <= note.timestamp {
                if let shulgin = note.shulgin {
                    let known = sums[substance, default: FeltSums()].shulginBySession[note.sessionIndex] ?? 0
                    sums[substance, default: FeltSums()].shulginBySession[note.sessionIndex] = max(known, shulgin)
                }
                let hour = Int(note.timestamp.timeIntervalSince(firstDose) / 3_600)
                guard isRated, hour < feltHours else { continue }
                sums[substance, default: FeltSums()].checkIns += 1
                if let mood = note.mood {
                    sums[substance, default: FeltSums()].mood[hour].sum += Double(mood)
                    sums[substance, default: FeltSums()].mood[hour].count += 1
                }
                if let energy = note.energy {
                    sums[substance, default: FeltSums()].energy[hour].sum += Double(energy)
                    sums[substance, default: FeltSums()].energy[hour].count += 1
                }
            }
        }

        func points(_ hours: [(sum: Double, count: Int)]) -> [UsageFeltPoint] {
            hours.enumerated().compactMap { hour, item in
                item.count >= minimumFeltRatings
                    ? UsageFeltPoint(hour: hour, mean: item.sum / Double(item.count), count: item.count)
                    : nil
            }
        }
        var bySubstance: [Int: UsageFeltProfile] = [:]
        for (substance, sum) in sums where sum.checkIns >= minimumFeltCheckIns {
            var shulgin = Array(repeating: 0, count: 5)
            for rating in sum.shulginBySession.values {
                shulgin[min(max(rating, 0), 4)] += 1
            }
            bySubstance[substance] = UsageFeltProfile(
                substanceIndex: substance, mood: points(sum.mood), energy: points(sum.energy),
                shulgin: shulgin, checkIns: sum.checkIns,
            )
        }
        return UsageFelt(
            bySubstance: bySubstance,
            selectable: bySubstance.values
                .sorted { $0.checkIns == $1.checkIns ? $0.substanceIndex < $1.substanceIndex : $0.checkIns > $1.checkIns }
                .map(\.substanceIndex),
            checkIns: rated,
        )
    }

    /// The change in heart rate after each dose that has a clean reading:
    /// samples in its response window, and no other substance still coming up
    /// across it.
    ///
    /// Doses more than ``heartClusterGapHours`` apart can't touch each other's
    /// windows, so each such cluster is read against only the samples around
    /// it. `samples` ascend by date.
    static func heartReadings(
        doses: [(window: HRDoseWindow, substanceIndex: Int)], samples: [HeartRateSample],
    ) -> [(substanceIndex: Int, delta: Int)] {
        guard !samples.isEmpty else { return [] }
        let ordered = doses.sorted { $0.window.at < $1.window.at }
        var readings: [(substanceIndex: Int, delta: Int)] = []
        var start = 0
        while start < ordered.count {
            var end = start + 1
            while end < ordered.count,
                  ordered[end].window.at.timeIntervalSince(ordered[end - 1].window.at) <= Double(heartClusterGapHours) * 3_600 {
                end += 1
            }
            let cluster = ordered[start ..< end]
            start = end
            guard let first = cluster.first, let last = cluster.last else { continue }
            let from = first.window.at.addingTimeInterval(-VitalsAnalysis.baselineLookback)
            let to = last.window.at.addingTimeInterval(VitalsAnalysis.maximumWindow)
            let lower = samples.partitioningIndex { $0.date >= from }
            let upper = samples.partitioningIndex { $0.date > to }
            guard lower < upper else { continue }
            let responses = VitalsAnalysis.doseResponses(for: cluster.map(\.window), in: Array(samples[lower ..< upper]))
            for dose in cluster {
                guard let response = responses[dose.window.id], !response.isConfounded else { continue }
                readings.append((dose.substanceIndex, response.delta))
            }
        }
        return readings
    }

    /// Per-dose heart-rate changes as a row per substance with enough of
    /// them, most readings first.
    static func heartRows(_ readings: [(substanceIndex: Int, delta: Int)]) -> [UsageHeartRow] {
        Dictionary(grouping: readings, by: \.substanceIndex)
            .compactMap { substance, readings -> UsageHeartRow? in
                guard readings.count >= minimumHeartReadings else { return nil }
                let deltas = readings.map(\.delta).sorted()
                return UsageHeartRow(
                    substanceIndex: substance, deltas: deltas,
                    typical: median(deltas.map(Double.init)) ?? 0,
                )
            }
            .sorted {
                $0.deltas.count == $1.deltas.count ? $0.substanceIndex < $1.substanceIndex : $0.deltas.count > $1.deltas.count
            }
    }

    // MARK: Logged with

    /// How many entries carry each label `labels` reads off an entry's context.
    static func labelCounts(
        _ index: UsageJournalIndex, labels: (UsageEntryContext) -> [Int],
    ) -> UsageLabelCounts {
        var counts: [Int: Int] = [:]
        var labeled = 0
        for entry in index.entries {
            let carried = labels(entry.snapshot.context)
            guard !carried.isEmpty else { continue }
            labeled += 1
            for label in Set(carried) {
                counts[label, default: 0] += 1
            }
        }
        return UsageLabelCounts(
            items: counts
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .map { UsageLabelCount(labelIndex: $0.key, count: $0.value) },
            labeled: labeled,
        )
    }
}

/// One substance's running check-in totals while ``UsageAnalytics/felt(_:notes:)`` reads the notes.
private nonisolated struct FeltSums {
    var mood = Array(repeating: (sum: 0.0, count: 0), count: UsageAnalytics.feltHours)
    var energy = Array(repeating: (sum: 0.0, count: 0), count: UsageAnalytics.feltHours)
    var shulginBySession: [Int: Int] = [:]
    var checkIns = 0
}
