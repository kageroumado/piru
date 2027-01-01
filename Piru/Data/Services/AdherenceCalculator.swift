import Foundation
import SwiftData

nonisolated enum AdherenceStatus {
    case complete
    case partial
    case missed
    case noData
}

struct ItemAdherence: Identifiable {
    let item: DailyDoseItem
    /// Dose slots satisfied vs expected today — a multi-time med expects one
    /// slot per reminder time, so "1 of 2" is representable per item.
    let takenCount: Int
    let totalCount: Int
    var taken: Bool {
        takenCount >= totalCount
    }

    var id: String {
        item.substance + String(item.sortOrder)
    }
}

struct DayAdherence: Identifiable {
    /// A day whose scheduled doses fall on both sides of noon, counted per
    /// half. A single circle can say "you missed one"; two halves say *which
    /// end of the day* went missing, which is the fact a two-a-day routine
    /// actually turns on.
    struct Halves: Equatable, Hashable {
        let morningTaken: Int
        let morningTotal: Int
        let eveningTaken: Int
        let eveningTotal: Int

        var morning: AdherenceStatus {
            Self.status(taken: morningTaken, total: morningTotal)
        }

        var evening: AdherenceStatus {
            Self.status(taken: eveningTaken, total: eveningTotal)
        }

        /// What a day reads as when its halves differ — which end of the day
        /// went unlogged, and whether the other end was logged in part — or
        /// `nil` when both halves stand the same, and the day's own status
        /// says it.
        var mismatchDescription: LocalizedStringResource? {
            switch (morning, evening) {
            case (.complete, .partial), (.complete, .missed): "Evening dose not logged"
            case (.partial, .complete), (.missed, .complete): "Morning dose not logged"
            case (.partial, .missed): "Morning partly logged, evening not logged"
            case (.missed, .partial): "Morning not logged, evening partly logged"
            default: nil
            }
        }

        private static func status(taken: Int, total: Int) -> AdherenceStatus {
            if total == 0 { return .noData }
            if taken >= total { return .complete }
            return taken > 0 ? .partial : .missed
        }
    }

    let date: Date
    let status: AdherenceStatus
    let takenCount: Int
    let totalCount: Int
    let items: [ItemAdherence]
    /// The day split at noon, or `nil` when the split would say nothing: a
    /// routine that lives entirely in one half of the day, or one whose meds
    /// carry no reminder times to place them by.
    var halves: Halves?
    var id: Date {
        date
    }
}

enum AdherenceCalculator {
    /// A dose satisfies a med when the substance identity AND the route match —
    /// the same
    /// substance by another route is deliberately a plain journal entry, not
    /// adherence credit. Identity joins by ``DoseEntry/identityKey`` with a
    /// lowercased-name fallback, so a PSID-resolved item still credits a
    /// name-only dose, and vice versa.
    ///
    /// A med saved as a combination product is satisfied by the product: one
    /// pick logs an entry per component, all carrying its name, so only the
    /// lead component's entry counts, and taking the product twice reads as
    /// two doses rather than two per component.
    ///
    /// `products` is ``CustomSubstanceStore/productMeds``; a loop over many
    /// entries reads it once and passes it in.
    static func entryMatches(
        entry: DoseEntry, item: DailyDoseItem,
        products: [String: MedSchedule.ProductMed] = CustomSubstanceStore.shared.productMeds,
    ) -> Bool {
        MedSchedule.matches(
            entryKey: entry.identityKey, entryName: entry.substance, entryCombination: entry.combinationName,
            entryRoute: entry.route,
            itemKey: item.identityKey, itemName: item.substance, itemRoute: item.route, products: products,
        )
    }

    /// Whether `item` is due on `date`, accounting for hourly and shifting-interval
    /// schedules when `entries` provides dose history.
    static func isDue(
        _ item: DailyDoseItem,
        on date: Date,
        entries: [DoseEntry],
        includeOverdue: Bool = true,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        let history = MedHistory.readsHistory(item)
            ? MedHistory(items: [item], entries: entries, calendar: calendar, boundaryHour: boundaryHour)
            : MedHistory()
        return isDue(
            item, on: date, history: history,
            includeOverdue: includeOverdue, calendar: calendar, boundaryHour: boundaryHour,
        )
    }

    /// ``isDue(_:on:entries:includeOverdue:calendar:boundaryHour:)`` over a
    /// ``MedHistory`` read once for a pass that asks about many days.
    static func isDue(
        _ item: DailyDoseItem,
        on date: Date,
        history: MedHistory,
        includeOverdue: Bool = true,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        let day = calendar.startOfDay(for: date)
        let start = calendar.startOfDay(for: item.startDate)
        guard day >= start else { return false }

        if let hours = item.intervalHours, hours > 0 {
            if hours < 24 { return true }
            let prior = history.newest(of: item) { $0.journalDay < day }?.anchor
            guard let nextDue = MedSchedule.nextIntervalDueDate(
                intervalHours: hours,
                frequency: item.frequency,
                intervalDays: item.frequencyIntervalDays,
                shiftsFromLastDose: item.shiftsFromLastDose,
                startDate: item.startDate,
                reminderTimesMinutes: item.reminderTimesMinutes,
                lastDose: prior,
                now: calendar.journalDayStart(of: day, boundaryHour: boundaryHour),
                calendar: calendar,
                boundaryHour: boundaryHour,
            ) else { return false }
            let dueDay = calendar.journalDay(for: nextDue, boundaryHour: boundaryHour)
            return includeOverdue ? day >= dueDay : day == dueDay
        }

        if item.usesShiftingInterval {
            let prior = history.newest(of: item) { $0.journalDay < day }?.anchor
            return MedSchedule.isShiftingDayDue(
                frequency: item.frequency,
                intervalDays: item.frequencyIntervalDays,
                startDate: item.startDate,
                lastDoseBeforeDay: prior,
                on: day,
                includeOverdue: includeOverdue,
                calendar: calendar,
                boundaryHour: boundaryHour,
            )
        }

        return isDue(item, on: day, calendar: calendar)
    }

    /// Whether a prescription item is due on a given date, based on its frequency and start date.
    static func isDue(_ item: DailyDoseItem, on date: Date, calendar: Calendar = .current) -> Bool {
        isDue(
            startDate: item.startDate, frequency: item.frequency, frequencyDays: item.frequencyDays,
            intervalDays: item.frequencyIntervalDays, on: date, calendar: calendar,
        )
    }

    /// The scheduling core over plain values, shared by the `@Model` `isDue`
    /// above and ``RoutineOccurrenceService``. Delegates to ``MedSchedule``
    /// (Shared/) so the Today's Meds widget computes "due today" with the same rule.
    nonisolated static func isDue(
        startDate: Date, frequency: DoseFrequency, frequencyDays: [Int], intervalDays: Int, on date: Date,
        calendar: Calendar = .current,
    ) -> Bool {
        MedSchedule.isDue(
            startDate: startDate, frequency: frequency, frequencyDays: frequencyDays,
            intervalDays: intervalDays, on: date, calendar: calendar,
        )
    }

    /// The journal day each undated med's schedule opens on, for
    /// ``adherence(for:entries:dailyItems:calendar:boundaryHour:scheduleOpens:)``.
    ///
    /// A med saved in the app carries the day it was added as its start date.
    /// An imported one, or one saved before meds had a start date, carries
    /// ``Foundation/Date/distantPast``, and read literally that makes every day
    /// before its first dose a missed one. Such a med opens on the day of the
    /// first dose that satisfies it, or today when none has been logged: the
    /// days before that hold no record either way.
    ///
    /// `entries` is the whole journal. Meds with a start date are left out;
    /// their schedule opens where ``isDue(_:on:)`` already says.
    static func scheduleOpens(
        for dailyItems: [DailyDoseItem],
        entries: [DoseEntry],
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [ObjectIdentifier: Date] {
        let undated = dailyItems.filter { $0.startDate == .distantPast && !$0.isAsNeeded }
        guard !undated.isEmpty else { return [:] }
        let products = CustomSubstanceStore.shared.productMeds
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let matchers = undated.map { MedMatcher($0, products: products) }
        // One pass over the journal for every med, oldest end first: the
        // journal arrives newest first, so a med meets its first dose early
        // and every later dose is passed over on its timestamp alone. Among
        // doses at one instant, the one nearest the front of `entries` wins.
        var first: [(entry: DoseEntry, timestamp: Date)?] = Array(repeating: nil, count: matchers.count)
        for entry in entries.reversed() {
            let timestamp = entry.timestamp
            var dose = MedMatcher.Dose(entry)
            for index in matchers.indices {
                if let current = first[index], current.timestamp < timestamp { continue }
                if matchers[index].matches(&dose) {
                    first[index] = (entry, timestamp)
                }
            }
        }
        var opens: [ObjectIdentifier: Date] = [:]
        for (item, found) in zip(undated, first) {
            let firstDay = found?.entry.journalDay(in: calendar, boundaryHour: boundaryHour)
            opens[ObjectIdentifier(item)] = min(firstDay ?? today, today)
        }
        return opens
    }

    /// A med's side of ``entryMatches(entry:item:products:)``, read off the
    /// `@Model` once for a scan over a whole journal: every `DailyDoseItem`
    /// property is a SwiftData getter, and reading them per dose costs more
    /// than the comparison itself. Matches exactly as ``MedSchedule/matches(entryKey:entryName:entryCombination:entryRoute:itemKey:itemName:itemRoute:products:)``.
    nonisolated struct MedMatcher {
        private let product: MedSchedule.ProductMed?
        private let key: String
        private let name: String
        private let route: RouteOfAdministration

        init(_ item: DailyDoseItem, products: [String: MedSchedule.ProductMed]) {
            name = item.substance
            product = products[name.lowercased()]
            key = item.identityKey
            route = item.route
        }

        /// A dose's side, each field read from the `@Model` the first time a
        /// med asks for it.
        struct Dose {
            let entry: DoseEntry
            private var routeValue: RouteOfAdministration?
            private var nameValue: String?
            private var keyValue: String?

            init(_ entry: DoseEntry) {
                self.entry = entry
            }

            mutating func route() -> RouteOfAdministration {
                if let routeValue { return routeValue }
                let value = entry.route
                routeValue = value
                return value
            }

            mutating func name() -> String {
                if let nameValue { return nameValue }
                let value = entry.substance
                nameValue = value
                return value
            }

            mutating func key() -> String {
                if let keyValue { return keyValue }
                let value = entry.identityKey
                keyValue = value
                return value
            }
        }

        func matches(_ dose: inout Dose) -> Bool {
            if let product {
                return MedSchedule.productMatches(
                    entryName: dose.name(), entryCombination: dose.entry.combinationName, product: product,
                )
            }
            guard dose.route() == route else { return false }
            return MedSchedule.identityMatches(keyA: dose.key(), nameA: dose.name(), keyB: key, nameB: name)
        }

        func matches(_ entry: DoseEntry) -> Bool {
            var dose = Dose(entry)
            return matches(&dose)
        }
    }

    /// The doses of each med whose schedule counts from its last dose (every N
    /// hours, or a shifting interval), read off the journal once for a pass that
    /// asks about many days. A day's question is then a walk down that med's
    /// doses, newest first, rather than a pass over the whole journal.
    struct MedHistory {
        /// One matching dose, with its own journal day.
        struct Dose {
            let timestamp: Date
            /// The journal day the dose falls in on the clock of the zone it was logged in.
            let journalDay: Date
            let timeZoneIdentifier: String?

            var anchor: MedSchedule.LastDoseAnchor {
                MedSchedule.LastDoseAnchor(timestamp: timestamp, timeZoneIdentifier: timeZoneIdentifier)
            }
        }

        /// Each med's doses, latest first; doses at one instant keep their order in the journal.
        private var doses: [ObjectIdentifier: [Dose]] = [:]

        /// A history holding no dose.
        init() {}

        /// Whether a med's schedule reads its dose history: a shifting interval,
        /// or every N hours with N of a day or more. A fixed every-N-hours schedule
        /// under a day repeats the same slots each day.
        nonisolated static func readsHistory(_ item: DailyDoseItem) -> Bool {
            item.usesShiftingInterval || (item.intervalHours ?? 0) >= 24
        }

        /// `entries` is the journal, in any order; each med that ``readsHistory(_:)``
        /// keeps the doses that satisfy it.
        init(
            items: [DailyDoseItem],
            entries: [DoseEntry],
            products: [String: MedSchedule.ProductMed] = CustomSubstanceStore.shared.productMeds,
            calendar: Calendar = .current,
            boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        ) {
            let tracked = items.filter(Self.readsHistory)
            guard !tracked.isEmpty else { return }
            let matchers = tracked.map { MedMatcher($0, products: products) }
            var found: [[(dose: Dose, order: Int)]] = Array(repeating: [], count: tracked.count)
            for (order, entry) in entries.enumerated() {
                var candidate = MedMatcher.Dose(entry)
                var day: Date?
                for index in matchers.indices where matchers[index].matches(&candidate) {
                    let journalDay = day ?? entry.journalDay(in: calendar, boundaryHour: boundaryHour)
                    day = journalDay
                    found[index].append((
                        Dose(timestamp: entry.timestamp, journalDay: journalDay, timeZoneIdentifier: entry.timeZoneIdentifier),
                        order,
                    ))
                }
            }
            for (item, matched) in zip(tracked, found) {
                let sorted = matched.sorted {
                    $0.dose.timestamp != $1.dose.timestamp ? $0.dose.timestamp > $1.dose.timestamp : $0.order < $1.order
                }
                doses[ObjectIdentifier(item)] = sorted.map(\.dose)
            }
        }

        /// The latest dose of `item` that `accepts` takes: the one a scan of the
        /// journal keeping the latest timestamp finds, the first in journal order
        /// among doses logged at one instant. `nil` for a med the history was not
        /// read for, or when no dose qualifies.
        func newest(of item: DailyDoseItem, where accepts: (Dose) -> Bool) -> Dose? {
            doses[ObjectIdentifier(item)]?.first(where: accepts)
        }
    }

    /// The newest dose in `context` each of `wanted` accepts, `nil` where none
    /// does, read latest first a page at a time until every one is answered:
    /// a med taken this week is settled by the first page, where reading the
    /// whole journal would cost a row per dose ever logged. `end`, when given,
    /// leaves out doses after it.
    nonisolated static func newestDoses(
        in context: ModelContext,
        through end: Date? = nil,
        pageSize: Int = historyPageSize,
        accepting wanted: [(DoseEntry) -> Bool],
    ) -> [DoseEntry?] {
        var found: [DoseEntry?] = Array(repeating: nil, count: wanted.count)
        guard !wanted.isEmpty else { return found }
        var open = Set(wanted.indices)
        var descriptor = if let end {
            FetchDescriptor<DoseEntry>(
                predicate: #Predicate { $0.timestamp <= end },
                sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
            )
        } else {
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        }
        descriptor.fetchLimit = pageSize
        while !open.isEmpty, let page = try? context.fetch(descriptor), !page.isEmpty {
            for entry in page {
                for index in open where wanted[index](entry) {
                    found[index] = entry
                    open.remove(index)
                }
                if open.isEmpty { break }
            }
            guard page.count == pageSize else { break }
            descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
        }
        return found
    }

    /// Doses per page of ``newestDoses(in:through:pageSize:accepting:)``: about
    /// a month of a busy journal.
    nonisolated static let historyPageSize = 256

    /// One journal day's adherence. `date` names the day (any instant on its
    /// calendar date; pass ``Foundation/Calendar/journalDay(for:boundaryHour:)``
    /// of an instant to ask about the day that instant falls in), and a dose
    /// counts toward it when its own journal day, read on the clock of the zone
    /// it was logged in, is that day.
    ///
    /// `scheduleOpens` is ``scheduleOpens(for:entries:now:calendar:boundaryHour:)``:
    /// a med listed there is due only from its day on.
    ///
    /// `allEntries` is the journal the interval schedules read their last dose
    /// from (`entries` when `nil`). A pass over many days reads it once as
    /// `medHistory` instead, which then stands in for it.
    static func adherence(
        for date: Date,
        entries: [DoseEntry],
        dailyItems: [DailyDoseItem],
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        scheduleOpens: [ObjectIdentifier: Date] = [:],
        allEntries: [DoseEntry]? = nil,
        medHistory: MedHistory? = nil,
        now: Date = .now,
    ) -> DayAdherence {
        let day = calendar.startOfDay(for: date)
        let dayEntries = entries.filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == day }
        let products = CustomSubstanceStore.shared.productMeds
        let history = medHistory ?? MedHistory(
            items: dailyItems, entries: allEntries ?? entries, products: products,
            calendar: calendar, boundaryHour: boundaryHour,
        )

        // Filter to items due on this date, plus any scheduled med with a
        // matching dose logged before its start date (so a past custom-time
        // dose shows on Insights without turning unlogged earlier days into
        // misses). As-needed (PRN) meds carry no expectation and are never
        // counted.
        var dueEntries: [(item: DailyDoseItem, doses: [DoseEntry])] = []
        for item in dailyItems where !item.isAsNeeded {
            let matcher = MedMatcher(item, products: products)
            let itemDoses = dayEntries.filter { matcher.matches($0) }
            let opensOk = scheduleOpens[ObjectIdentifier(item)].map { day >= $0 } ?? true
            let scheduled: Bool
            var loggedLate = false
            if item.isHourlyInterval || item.usesShiftingInterval {
                scheduled = isDue(item, on: day, history: history, includeOverdue: false, calendar: calendar, boundaryHour: boundaryHour)
                    && opensOk
                if !scheduled, !itemDoses.isEmpty, opensOk {
                    loggedLate = isDue(item, on: day, history: history, includeOverdue: true, calendar: calendar, boundaryHour: boundaryHour)
                }
            } else {
                scheduled = isDue(item, on: day, calendar: calendar) && opensOk
            }
            let loggedBeforeStart = !itemDoses.isEmpty && day < calendar.startOfDay(for: item.startDate)
            if scheduled || loggedBeforeStart || loggedLate {
                dueEntries.append((item, itemDoses))
            }
        }

        guard !dueEntries.isEmpty else {
            return DayAdherence(date: date, status: .noData, takenCount: 0, totalCount: 0, items: [])
        }

        var itemResults: [ItemAdherence] = []
        var matched = 0
        var expected = 0
        // The same counting again, split at noon. It stays a separate tally
        // rather than a sum of halves: an item with no reminder times has a
        // slot but no hour to file it under, and one such item takes the whole
        // day's split away (see `splittable` below) without disturbing the
        // headline count.
        var morningTaken = 0, morningTotal = 0, eveningTaken = 0, eveningTotal = 0
        var splittable = true
        for (item, itemDoses) in dueEntries {
            // A daily-window med expects one dose on the day; an hourly med
            // shares one slot plan with My Meds and Adherence's day checklist;
            // a multi-time med expects one slot per reminder time.
            let itemExpected: Int = if let hours = item.intervalHours, hours > 0 {
                hourlyDaySlotPlan(
                    for: item,
                    hours: hours,
                    on: day,
                    dayDoses: itemDoses,
                    medHistory: history,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ).expectedCount
            } else if item.hasDailyWindow {
                1
            } else {
                max(1, item.reminderTimesMinutes.count)
            }
            let hits = itemDoses.count
            let itemTaken = min(hits, itemExpected)
            itemResults.append(ItemAdherence(item: item, takenCount: itemTaken, totalCount: itemExpected))
            matched += itemTaken
            expected += itemExpected

            // Both sides are read on the journal-day scale, so with a 4 AM
            // start a 01:00 dose or slot is the end of the evening, and each
            // dose by the clock of the zone it was logged in. A dose counts by
            // when it was taken even when it was checked off for a slot
            // (``DoseEntry/medSlotMinutes``): an 8:00 dose taken at 15:00 is
            // not an on-time morning dose.
            guard !item.hasDailyWindow, !item.isHourlyInterval else { splittable = false; continue }
            let times = item.reminderTimesMinutes
            guard !times.isEmpty else { splittable = false; continue }
            let morningSlots = times.count { Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) < noonMinutes }
            let eveningSlots = times.count - morningSlots
            let morningHits = itemDoses.count { $0.journalMinutes(in: calendar, boundaryHour: boundaryHour) < noonMinutes }
            morningTotal += morningSlots
            eveningTotal += eveningSlots
            morningTaken += min(morningHits, morningSlots)
            eveningTaken += min(itemDoses.count - morningHits, eveningSlots)
        }

        let status: AdherenceStatus = if matched == expected {
            .complete
        } else if matched > 0 {
            .partial
        } else {
            .missed
        }

        let halves: DayAdherence.Halves? = splittable && morningTotal > 0 && eveningTotal > 0
            ? DayAdherence.Halves(
                morningTaken: morningTaken, morningTotal: morningTotal,
                eveningTaken: eveningTaken, eveningTotal: eveningTotal,
            )
            : nil

        return DayAdherence(
            date: date, status: status, takenCount: matched, totalCount: expected,
            items: itemResults, halves: halves,
        )
    }

    /// Noon of the journal day, as minutes from the midnight that opens it —
    /// the seam the day's halves are cut at. A local clock hour, not a claim
    /// about anyone's morning.
    static let noonMinutes = 12 * 60

    /// The moment a reminder slot (minutes from midnight) falls at in the
    /// journal day named `day` — what a dose logged "at its slot time" is
    /// stamped with, so a morning dose recorded in the afternoon still lands in
    /// the morning half. Set by wall-clock hour rather than added as seconds
    /// from midnight, which is an hour off on a daylight-saving day.
    static func slotDate(
        minutes: Int, on day: Date, calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Date {
        calendar.date(ofSlot: minutes, inJournalDay: day, boundaryHour: boundaryHour)
    }

    /// Unified hourly-interval slot plan for a single journal day, shared by
    /// Journal's My Meds card, Adherence's day checklist, and Adherence's daily
    /// and monthly denominators so all three agree on Every-N-hours schedules.
    enum HourlyDaySlotPlan {
        /// Fixed non-shifting sub-day slots (`hours < 24`).
        case fixed([Int])
        /// Shifting hourly or ≥24-hour slots: doses taken on `day`, plus the
        /// next due occurrence when it falls on (or overdue onto) `day`.
        case dynamic(taken: [DoseEntry], nextDue: (minutes: Int, dueDate: Date)?)

        var expectedCount: Int {
            switch self {
            case let .fixed(times):
                max(1, times.count)
            case let .dynamic(taken, nextDue):
                max(1, taken.count + (nextDue != nil ? 1 : 0))
            }
        }
    }

    /// Derives the day's hourly slots for `item` on journal day `day`.
    static func hourlyDaySlotPlan(
        for item: DailyDoseItem,
        hours: Int,
        on day: Date,
        dayDoses: [DoseEntry],
        history: [DoseEntry],
        products: [String: MedSchedule.ProductMed] = CustomSubstanceStore.shared.productMeds,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> HourlyDaySlotPlan {
        let medHistory = MedHistory.readsHistory(item)
            ? MedHistory(items: [item], entries: history, products: products, calendar: calendar, boundaryHour: boundaryHour)
            : MedHistory()
        return hourlyDaySlotPlan(
            for: item, hours: hours, on: day, dayDoses: dayDoses, medHistory: medHistory,
            now: now, calendar: calendar, boundaryHour: boundaryHour,
        )
    }

    /// ``hourlyDaySlotPlan(for:hours:on:dayDoses:history:products:now:calendar:boundaryHour:)``
    /// over a ``MedHistory`` read once for a pass that asks about many days.
    static func hourlyDaySlotPlan(
        for item: DailyDoseItem,
        hours: Int,
        on day: Date,
        dayDoses: [DoseEntry],
        medHistory: MedHistory,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> HourlyDaySlotPlan {
        if !item.shiftsFromLastDose, hours < 24 {
            let anchor = item.reminderTimesMinutes.min {
                Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                    < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
            } ?? (8 * 60)
            return .fixed(MedSchedule.hourlySlotMinutes(
                intervalHours: hours, anchorMinutes: anchor, boundaryHour: boundaryHour,
            ))
        }

        let normalizedDay = calendar.startOfDay(for: day)
        let isToday = calendar.isJournalDayToday(normalizedDay, now: now, boundaryHour: boundaryHour)
        let referenceNow = isToday ? now : calendar.journalDayStart(of: normalizedDay, boundaryHour: boundaryHour)
        let sortedDayDoses = dayDoses
            .filter { !isToday || $0.timestamp <= now }
            .sorted { $0.timestamp < $1.timestamp }
        let matchedUpToDay = medHistory.newest(of: item) { dose in
            dose.journalDay <= normalizedDay && !(isToday && dose.timestamp > now)
        }?.anchor

        let nextDue: (minutes: Int, dueDate: Date)? = if let candidate = MedSchedule.nextIntervalDueDate(
            intervalHours: hours,
            frequency: item.frequency,
            intervalDays: item.frequencyIntervalDays,
            shiftsFromLastDose: item.shiftsFromLastDose,
            startDate: item.startDate,
            reminderTimesMinutes: item.reminderTimesMinutes,
            lastDose: matchedUpToDay,
            now: referenceNow,
            calendar: calendar,
            boundaryHour: boundaryHour,
        ), calendar.journalDay(for: candidate, boundaryHour: boundaryHour) <= normalizedDay {
            (MedSchedule.clockMinutes(of: candidate, calendar: calendar), candidate)
        } else {
            nil
        }

        return .dynamic(taken: sortedDayDoses, nextDue: nextDue)
    }

    /// Whether a daily-window med's window on `day` has closed without a logged
    /// dose as of `now`. Always `false` when the med has no daily window, is not
    /// due on `day`, or already has a matching dose logged on `day`.
    static func isWindowMissed(
        _ item: DailyDoseItem,
        entries: [DoseEntry],
        on day: Date,
        at now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        guard let cutoff = item.cutoffMinutes, !item.isAsNeeded else { return false }
        let normalizedDay = calendar.startOfDay(for: day)
        guard isDue(item, on: normalizedDay, calendar: calendar) else { return false }
        let products = CustomSubstanceStore.shared.productMeds
        let matcher = MedMatcher(item, products: products)
        let loggedOnDay = entries.contains {
            $0.journalDay(in: calendar, boundaryHour: boundaryHour) == normalizedDay && matcher.matches($0)
        }
        guard !loggedOnDay else { return false }
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        if normalizedDay < today { return true }
        if normalizedDay > today { return false }
        let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
        if case .missed = MedSchedule.windowPhase(
            windowStartMinutes: item.windowStartMinutes,
            cutoffMinutes: cutoff,
            nowMinutes: nowMinutes,
            boundaryHour: boundaryHour,
        ) {
            return true
        }
        return false
    }
}
