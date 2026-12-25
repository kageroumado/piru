import Foundation

/// Scheduled-med snapshots, journal-day slot matching, and projection-outcome
/// rules shared by ``ToleranceStore`` and My Meds staging.
extension ToleranceStore {
    /// A My Meds item reduced to what the projection reads — a `Sendable` snapshot so the forward
    /// replay runs off the main actor. `doseMg` is the item's amount already converted to milligrams
    /// (the view skips an item whose unit does not convert). As-needed items are never snapshotted:
    /// they carry no schedule to project.
    nonisolated struct ScheduledMedSnapshot: Sendable, Hashable {
        let substance: String
        let doseMg: Double
        /// The day the schedule counts from: the item's start date, or, for an item saved without one,
        /// the day its schedule opens (``AdherenceCalculator/scheduleOpens(for:entries:now:calendar:boundaryHour:)``).
        let startDate: Date
        let frequency: DoseFrequency
        let frequencyDays: [Int]
        let intervalDays: Int
        /// Minutes-from-midnight of each scheduled dose; empty means one morning dose a day.
        let reminderTimesMinutes: [Int]
        /// Today's slots that a dose logged today already satisfies; the projection doses them no more.
        var takenTodaySlots: Set<Int> = []
        /// Extended-release profile when this med names an authored ER product.
        var release: ProductRelease? = nil

        /// The minutes-from-midnight a due day is dosed at.
        var slots: [Int] {
            reminderTimesMinutes.isEmpty ? [ToleranceStore.defaultProjectionSlotMinutes] : reminderTimesMinutes.sorted()
        }

        /// Days after which the schedule repeats itself.
        var cycleDays: Int {
            switch frequency {
            case .daily: 1
            case .specificDays: 7
            case .monthly: 31
            case .everyOtherDay, .weekly, .biweekly, .everyNDays: frequency.intervalDays(custom: intervalDays) ?? 1
            }
        }
    }

    /// The projection snapshot for a My Meds item, or `nil` when it must not be projected: an as-needed
    /// item carries no schedule, and an amount whose unit does not convert to milligrams (IU, drops)
    /// cannot drive an occupancy curve. There is no archived flag — a removed item is deleted — so an
    /// item that still exists is active. `startDate` replaces the item's own when given.
    static func scheduledMed(
        from item: DailyDoseItem, startDate: Date? = nil, takenTodaySlots: Set<Int> = [],
    ) -> ScheduledMedSnapshot? {
        guard !item.isAsNeeded, let milligrams = replayMilligrams(DoseQuantity(item.amount, unit: item.unit), for: item.substance) else { return nil }
        let equivalent = SubstanceModelDatabase.defaultFormEquivalent(name: item.substance, isomer: item.isomer)
        return ScheduledMedSnapshot(
            substance: item.substance, doseMg: milligrams * equivalent, startDate: startDate ?? item.startDate,
            frequency: item.frequency, frequencyDays: item.frequencyDays,
            intervalDays: item.frequencyIntervalDays, reminderTimesMinutes: item.reminderTimesMinutes,
            takenTodaySlots: takenTodaySlots,
            release: DoseEntry.productRelease(named: item.productName, releaseForm: item.releaseForm),
        )
    }

    /// The projection snapshots for the My Meds list, read against the journal the way adherence reads
    /// it: an item saved without a start date counts its schedule from the day it opens, and a slot a
    /// dose logged today already satisfies is not dosed again.
    static func scheduledMeds(
        from items: [DailyDoseItem],
        entries: [DoseEntry],
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [ScheduledMedSnapshot] {
        let scheduled = items.filter { !$0.isAsNeeded }
        guard !scheduled.isEmpty else { return [] }
        let opens = AdherenceCalculator.scheduleOpens(
            for: scheduled, entries: entries, now: now, calendar: calendar, boundaryHour: boundaryHour,
        )
        let products = CustomSubstanceStore.shared.productMeds
        let todayStart = calendar.journalDayStart(
            of: calendar.journalDay(for: now, boundaryHour: boundaryHour),
            boundaryHour: boundaryHour,
        )
        let todayEntries = entries.filter { $0.timestamp >= todayStart && $0.timestamp <= now }
        return scheduled.compactMap { item in
            let matcher = AdherenceCalculator.MedMatcher(item, products: products)
            let doses = todayEntries
                .filter { matcher.matches($0) }
                .map { entry in
                    (minutes: entry.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: entry.medSlotMinutes)
                }
            let slots = item.reminderTimesMinutes.isEmpty ? [defaultProjectionSlotMinutes] : item.reminderTimesMinutes
            return scheduledMed(
                from: item, startDate: opens[ObjectIdentifier(item)],
                takenTodaySlots: takenSlots(slots, doses: doses, boundaryHour: boundaryHour),
            )
        }
    }

    /// Which of a day's `slots` the logged `doses` satisfy, by the rule My Meds ticks them off with: a
    /// dose checked off for a slot claims that slot, and every other dose claims the nearest open slot,
    /// in journal-day time order. `slots` are minutes from midnight (`0..<1440`); `doses` may pass
    /// either journal-day minutes (`DoseEntry.journalMinutes`) or raw minutes from midnight, both of
    /// which are mapped onto the same `boundaryHour`-anchored journal-day clock before comparing.
    nonisolated static func takenSlots(
        _ slots: [Int],
        doses: [(minutes: Int, slot: Int?)],
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Set<Int> {
        func journalOrder(_ minutes: Int) -> Int {
            minutes >= 1_440 ? minutes : Calendar.journalMinutes(ofSlot: minutes, boundaryHour: boundaryHour)
        }
        var open = Set(slots)
        var taken: Set<Int> = []
        var unplaced: [Int] = []
        for dose in doses.sorted(by: { journalOrder($0.minutes) < journalOrder($1.minutes) }) {
            if let slot = dose.slot, open.remove(slot) != nil {
                taken.insert(slot)
            } else {
                unplaced.append(journalOrder(dose.minutes))
            }
        }
        for minutes in unplaced {
            let ordered = open.sorted { journalOrder($0) < journalOrder($1) }
            guard let nearest = ordered.min(by: { abs(journalOrder($0) - minutes) < abs(journalOrder($1) - minutes) }) else { break }
            open.remove(nearest)
            taken.insert(nearest)
        }
        return taken
    }

    /// One sampled point of a projected curve: minutes from `now`, and the modeled level (percent,
    /// 0–100) at that point with the schedule's future doses included.
    nonisolated struct ProjectionPoint: Sendable, Hashable {
        let minutesFromNow: Double
        let percent: Double
    }

    /// A class's forward projection under its My Meds schedule.
    nonisolated struct ToleranceProjection: Sendable {
        /// What the projected curve does by the end of the window.
        enum Outcome: Sendable, Equatable {
            /// It holds steady near `percent` from `atMinutes` on, over several schedule cycles.
            case settles(percent: Double, atMinutes: Double)
            /// It has not settled, and climbs at the end of the window.
            case rising
            /// It has not settled, and comes down at the end of the window.
            case falling
        }

        /// The projected curve from `now` across ``projectionHorizonMinutes``, with the scheduled doses
        /// kept coming. The chart clips it to its own window.
        let points: [ProjectionPoint]
        let outcome: Outcome

        /// The level the curve settles near (percent), when it settles inside the window.
        var settlesPercent: Double? {
            if case let .settles(percent, _) = outcome { percent } else { nil }
        }

        /// Minutes from `now` by which the curve has settled, when it does — the chart span reaches this
        /// so the settling is on screen.
        var settleMinutes: Double? {
            if case let .settles(_, minutes) = outcome { minutes } else { nil }
        }
    }

    /// The horizon the projection is computed over (8 weeks) — the longest span a chart frame takes, so
    /// a frame always has points to draw after clipping to its own, shorter window.
    nonisolated static let projectionHorizonMinutes = 56.0 * 1_440

    /// Minute-of-day a scheduled med with no reminder time is projected at (a morning dose) — the
    /// time-of-day barely moves a days-scale tolerance curve, so one stable slot suffices.
    nonisolated static let defaultProjectionSlotMinutes = 9 * 60

    /// When a projected curve counts as settled (``projectionOutcome(levels:stepMinutes:cycleMinutes:)``).
    private nonisolated enum SettleRule {
        /// The steady stretch at the end of the window spans at least this many schedule cycles…
        static let minimumCycles = 3
        /// …and at least this many days.
        static let minimumDays = 7.0
        /// Over it, every cycle's mean level stays within this share of the settled level, or within
        /// `minimumBand` percentage points when that is wider…
        static let relativeBand = 0.05
        static let minimumBand = 1.0
        /// …and the cycle means' trend would move the level by less than that band over this many days.
        static let driftDays = 28.0
    }

    /// Order-independent fingerprint of the scheduled-med set, so a My Meds edit changes the projection
    /// signature and nothing else does. Repeated items count once each.
    nonisolated static func scheduleSignature(_ meds: [ScheduledMedSnapshot]) -> String {
        var hasher = Hasher()
        for value in meds.map(\.hashValue).sorted() {
            hasher.combine(value)
        }
        return "\(meds.count)|\(hasher.finalize())"
    }

    /// Each scheduled substance's cycle in days; two items of one substance repeat together on the least
    /// common multiple of theirs.
    nonisolated static func cycleDays(of meds: [ScheduledMedSnapshot]) -> [String: Int] {
        meds.reduce(into: [:]) { cycles, med in
            cycles[med.substance] = cycles[med.substance].map { leastCommonCycle($0, med.cycleDays) } ?? med.cycleDays
        }
    }

    /// The least common multiple of two cycles, capped at a year so mismatched intervals stay finite.
    nonisolated static func leastCommonCycle(_ a: Int, _ b: Int) -> Int {
        var x = a
        var y = b
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return Swift.min(a / Swift.max(1, x) * b, 366)
    }

    /// Expand scheduled meds into their future dose events across `[now, now + horizon]` — a forward
    /// day scan gated by ``MedSchedule/isDue(startDate:frequency:frequencyDays:intervalDays:on:)``, one
    /// ``SimDose`` per due day × scheduled time (or one morning dose where no time is set). Today's
    /// slots a logged dose already satisfies are left out.
    nonisolated static func futureDoses(
        _ meds: [ScheduledMedSnapshot], from now: Date, horizonMinutes: Double,
    ) -> [SimDose] {
        guard !meds.isEmpty, horizonMinutes > 0 else { return [] }
        let calendar = Calendar.current
        let end = now.addingTimeInterval(horizonMinutes * 60)
        let today = calendar.journalDay(for: now)
        var out: [SimDose] = []
        var day = today
        while calendar.journalDayStart(of: day) <= end {
            for med in meds where MedSchedule.isDue(
                startDate: med.startDate, frequency: med.frequency,
                frequencyDays: med.frequencyDays, intervalDays: med.intervalDays, on: day,
            ) {
                for minutes in med.slots where day != today || !med.takenTodaySlots.contains(minutes) {
                    let timestamp = calendar.date(ofSlot: minutes, inJournalDay: day)
                    if timestamp > now, timestamp <= end {
                        out.append(SimDose(substance: med.substance, amountMg: med.doseMg, timestamp: timestamp, release: med.release))
                    }
                }
            }
            day = calendar.journalDay(after: day)
        }
        return out
    }

    /// What a projected curve does by the end of the window, read from whole schedule cycles counted back
    /// from its end, so the daily (or weekly) ripple averages out at whatever hour the projection starts.
    ///
    /// It settles when the last stretch of at least ``SettleRule`` `minimumCycles` cycles and
    /// `minimumDays` days holds steady: every cycle's mean within the band of the stretch's level, and
    /// the cycle means' trend too flat to leave the band within `driftDays`. It settles at the start of
    /// the earliest cycle from which every later cycle mean stays inside the band. A curve that does not
    /// settle is rising or falling by the trend of its last cycles, or, with under two cycles in the
    /// window, by where it ends against where it starts.
    ///
    /// `levels` are percentages sampled every `stepMinutes`, index 0 at `now`.
    nonisolated static func projectionOutcome(
        levels: [Double], stepMinutes: Double, cycleMinutes: Double,
    ) -> ToleranceProjection.Outcome {
        guard let start = levels.first, let end = levels.last else { return .rising }
        let steps = levels.count - 1
        let cycleSteps = Swift.max(1, Int((cycleMinutes / stepMinutes).rounded()))
        let cycleCount = steps / cycleSteps
        // Level index i is the end of step i; cycle k (oldest first) holds steps firstStep + k·cycleSteps ….
        let firstStep = steps - cycleCount * cycleSteps + 1
        let means = (0 ..< cycleCount).map { cycle in
            let lower = firstStep + cycle * cycleSteps
            return levels[lower ..< lower + cycleSteps].reduce(0, +) / Double(cycleSteps)
        }
        let cycleDays = Double(cycleSteps) * stepMinutes / 1_440
        let holdCycles = Swift.max(SettleRule.minimumCycles, Int((SettleRule.minimumDays / cycleDays).rounded(.up)))
        let tail = Array(means.suffix(holdCycles))
        let trendPerCycle = slope(tail)

        if means.count >= holdCycles {
            let level = tail.reduce(0, +) / Double(tail.count)
            let band = Swift.max(SettleRule.minimumBand, SettleRule.relativeBand * level)
            let drift = abs(trendPerCycle / cycleDays) * SettleRule.driftDays
            if drift <= band, tail.allSatisfy({ abs($0 - level) <= band }) {
                var first = means.count - 1
                while first > 0, abs(means[first - 1] - level) <= band {
                    first -= 1
                }
                let settleMinutes = Double(firstStep - 1 + first * cycleSteps) * stepMinutes
                return .settles(percent: level.rounded(), atMinutes: settleMinutes)
            }
        }
        if tail.count >= 2, trendPerCycle != 0 { return trendPerCycle > 0 ? .rising : .falling }
        return end < start ? .falling : .rising
    }

    /// The least-squares slope of `values` against their index; `0` for fewer than two values.
    private nonisolated static func slope(_ values: [Double]) -> Double {
        guard values.count >= 2 else { return 0 }
        let n = Double(values.count)
        let meanX = (n - 1) / 2
        let meanY = values.reduce(0, +) / n
        var covariance = 0.0
        var variance = 0.0
        for (index, value) in values.enumerated() {
            let dx = Double(index) - meanX
            covariance += dx * (value - meanY)
            variance += dx * dx
        }
        return covariance / variance
    }
}
