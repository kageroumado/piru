import Foundation

/// The med-scheduling and dose↔med matching cores, shared between the app's
/// `AdherenceCalculator` (which delegates here) and the Today's Meds widget —
/// so the widget's notion of "due today" and "already taken" can never drift
/// from the app's.
///
/// `nonisolated` throughout: the app target builds with default MainActor
/// isolation and calls these from off-main scans; the widget target calls them
/// from timeline providers and App Intents.
nonisolated enum MedSchedule {
    /// Whether a scheduled item is due on `date`, given its frequency and start
    /// date. See ``DoseFrequency`` for the cadence semantics.
    ///
    /// `intervalDays` is the item's own N for ``DoseFrequency/everyNDays``
    /// (``DailyDoseItem/frequencyIntervalDays``); the fixed-offset cadences
    /// ignore it.
    static func isDue(
        startDate: Date, frequency: DoseFrequency, frequencyDays: [Int], intervalDays: Int, on date: Date,
        calendar: Calendar = .current,
    ) -> Bool {
        let day = calendar.startOfDay(for: date)
        let start = calendar.startOfDay(for: startDate)

        // Not due before the prescription start date
        guard day >= start else { return false }

        switch frequency {
        case .daily:
            return true

        case .everyOtherDay, .weekly, .biweekly, .everyNDays:
            let interval = frequency.intervalDays(custom: intervalDays) ?? 1
            let days = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return days.isMultiple(of: interval)

        case .monthly:
            let startDay = calendar.component(.day, from: start)
            let checkDay = calendar.component(.day, from: day)
            // Match same day-of-month, accounting for shorter months
            if checkDay == startDay { return true }
            // Handle months shorter than the start day (e.g., start=31, Feb=28)
            guard let daysInMonth = calendar.range(of: .day, in: .month, for: day)?.count else { return false }
            return startDay > daysInMonth && checkDay == daysInMonth

        case .specificDays:
            let weekday = calendar.component(.weekday, from: day)
            return frequencyDays.contains(weekday)
        }
    }

    /// The start date a med is saved with. A cadence that counts from a start
    /// date takes `picked`. Any other keeps `stored` (an imported med's is the
    /// distant past, and its history stays due), brought back to `today` at
    /// most so the med is never hidden until a later day; a new med (`stored`
    /// `nil`) starts `today`.
    static func startDateToSave(
        stored: Date?, picked: Date, frequency: DoseFrequency, isAsNeeded: Bool, today: Date,
    ) -> Date {
        if !isAsNeeded, frequency.countsFromStartDate { return picked }
        guard let stored else { return today }
        return min(stored, today)
    }

    /// Whether a logged dose satisfies a scheduled med: the substance identity
    /// AND the route must match (the same substance by another route is
    /// deliberately a plain journal entry, not adherence credit).
    static func matches(
        entryKey: String, entryName: String, entryRoute: RouteOfAdministration,
        itemKey: String, itemName: String, itemRoute: RouteOfAdministration,
    ) -> Bool {
        guard entryRoute == itemRoute else { return false }
        return identityMatches(keyA: entryKey, nameA: entryName, keyB: itemKey, nameB: itemName)
    }

    /// A med saved as a combination product, by the names its doses carry. One
    /// pick logs an entry per component, each with ``DoseEntry/combinationName``
    /// set to `name`, so only the `lead` component's entry counts: taking the
    /// product twice reads as two doses, not two per component.
    struct ProductMed: Sendable, Hashable {
        let name: String
        /// The first component's staged (library-canonical) name.
        let lead: String
    }

    /// The App Group defaults key of the product-med map the app mirrors for
    /// its widgets and off-main scans: JSON of `[lowercased med name: [name,
    /// lead]]`, keyed by the product's name and its label. A JSON string
    /// because Android's `UserDefaults` stores no dictionaries.
    static let productMedMapKey = "piru.productMeds.v1"

    /// The product-med map as the mirror stores it.
    static func encodeProductMeds(_ map: [String: ProductMed]) -> String? {
        guard let data = try? JSONEncoder().encode(map.mapValues { [$0.name, $0.lead] }) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The mirrored product meds, keyed by lowercased name. Read once per
    /// scan or timeline, never per entry.
    static func productMeds(in defaults: UserDefaults? = UserDefaults(suiteName: AppIdentity.appGroup)) -> [String: ProductMed] {
        guard let json = defaults?.string(forKey: productMedMapKey),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: Data(json.utf8))
        else { return [:] }
        return raw.compactMapValues { pair in
            pair.count == 2 ? ProductMed(name: pair[0], lead: pair[1]) : nil
        }
    }

    /// ``matches(entryKey:entryName:entryRoute:itemKey:itemName:itemRoute:)``
    /// for a med that may be a combination product: when `itemName` names one
    /// in `products`, the dose must be that product's lead-component entry,
    /// whatever its route.
    static func matches(
        entryKey: String, entryName: String, entryCombination: String?, entryRoute: RouteOfAdministration,
        itemKey: String, itemName: String, itemRoute: RouteOfAdministration,
        products: [String: ProductMed],
    ) -> Bool {
        if let product = products[itemName.lowercased()] {
            return productMatches(entryName: entryName, entryCombination: entryCombination, product: product)
        }
        return matches(
            entryKey: entryKey, entryName: entryName, entryRoute: entryRoute,
            itemKey: itemKey, itemName: itemName, itemRoute: itemRoute,
        )
    }

    /// Whether an entry is a dose of `product`: its lead-component entry, or
    /// one entry under the product's own name (what the widget's Take button
    /// and the watch log, having no catalog to split it by).
    static func productMatches(entryName: String, entryCombination: String?, product: ProductMed) -> Bool {
        guard let entryCombination else { return entryName.caseInsensitiveCompare(product.name) == .orderedSame }
        guard entryCombination.caseInsensitiveCompare(product.name) == .orderedSame else { return false }
        return product.lead.caseInsensitiveCompare(entryName) == .orderedSame
    }

    /// Whether two substance references name the same drug: their identity
    /// keys agree, or their names do. This is the one identity join every
    /// "already taken today" surface runs — the quick-log chips, the adherence
    /// calendar, the widget, and the My Meds checklist's occurrence records —
    /// so a dose can never read as taken on one screen and missing on another.
    ///
    /// The name arm covers both ends of PSID resolution: it credits a dose
    /// logged before its substance resolved to an id, and a dose
    /// whose PSID family was re-pinned after the med was scheduled, where both
    /// sides carry ids that no longer agree.
    static func identityMatches(keyA: String?, nameA: String, keyB: String?, nameB: String) -> Bool {
        if let keyA, let keyB, !keyA.isEmpty, !keyB.isEmpty, keyA == keyB { return true }
        return nameA.lowercased() == nameB.lowercased()
    }

    /// Which of a day's scheduled `slots` (minutes from midnight) `doses`
    /// satisfy, on the journal-day clock (`boundaryHour`):
    ///
    /// 1. A dose stamped with ``DoseEntry/medSlotMinutes`` claims that exact
    ///    slot while it is open — so ticking an 8:00 slot at 15:00 fills 8:00,
    ///    never the nearer 20:00.
    /// 2. Remaining doses claim the nearest open slot on the journal-day clock
    ///    (wrapping hours before `boundaryHour` past 1440), in time order.
    static func takenSlots(
        _ slots: [Int],
        doses: [(minutes: Int, slot: Int?)],
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Set<Int> {
        var open = Set(slots)
        var taken: Set<Int> = []
        var unplaced: [Int] = []
        let boundaryMinutes = boundaryHour * 60
        func journal(_ minutes: Int) -> Int {
            minutes < boundaryMinutes ? minutes + 1_440 : minutes
        }
        for dose in doses.sorted(by: { journal($0.minutes) < journal($1.minutes) }) {
            if let slot = dose.slot, open.remove(slot) != nil {
                taken.insert(slot)
            } else {
                unplaced.append(journal(dose.minutes))
            }
        }
        for minutes in unplaced {
            guard let nearest = open
                .sorted(by: {
                    Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                        < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
                })
                .min(by: { a, b in
                    abs(Calendar.journalMinutes(ofSlot: a, boundaryHour: boundaryHour) - minutes)
                        < abs(Calendar.journalMinutes(ofSlot: b, boundaryHour: boundaryHour) - minutes)
                })
            else { break }
            open.remove(nearest)
            taken.insert(nearest)
        }
        return taken
    }

    /// The subset of `times` still open after `doses` claim their slots,
    /// ordered along the journal day (`boundaryHour`).
    static func openSlots(
        times: [Int],
        doses: [(minutes: Int, slot: Int?)],
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [Int] {
        let taken = takenSlots(times, doses: doses, boundaryHour: boundaryHour)
        return times
            .filter { !taken.contains($0) }
            .sorted {
                Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                    < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
            }
    }

    // MARK: - Daily time windows

    /// Where `nowMinutes` sits relative to a med's daily administration window
    /// on the journal-day clock.
    enum DailyWindowPhase: Equatable, Sendable {
        /// Before `windowStartMinutes`: the window has not opened yet.
        case upcoming(opensAtMinutes: Int)
        /// Between `windowStartMinutes` (or day start) and `cutoffMinutes` (inclusive): due.
        case open(cutoffMinutes: Int)
        /// Strictly past `cutoffMinutes`: window closed (still 1-tap loggable if taken late).
        case missed(cutoffMinutes: Int)
    }

    /// Evaluates the daily window phase at `nowMinutes` (journal-day clock).
    static func windowPhase(
        windowStartMinutes: Int?,
        cutoffMinutes: Int,
        nowMinutes: Int,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> DailyWindowPhase {
        let cutoffJournal = Calendar.journalMinutes(ofSlot: cutoffMinutes, boundaryHour: boundaryHour)
        if let start = windowStartMinutes {
            let startJournal = Calendar.journalMinutes(ofSlot: start, boundaryHour: boundaryHour)
            if startJournal <= cutoffJournal, nowMinutes < startJournal {
                return .upcoming(opensAtMinutes: start)
            }
        }
        if nowMinutes <= cutoffJournal {
            return .open(cutoffMinutes: cutoffMinutes)
        }
        return .missed(cutoffMinutes: cutoffMinutes)
    }

    /// Whether an optional window start precedes `cutoffMinutes` on the journal-day clock.
    static func isValidWindow(
        startMinutes: Int?,
        cutoffMinutes: Int,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        guard let startMinutes else { return true }
        return Calendar.journalMinutes(ofSlot: startMinutes, boundaryHour: boundaryHour)
            < Calendar.journalMinutes(ofSlot: cutoffMinutes, boundaryHour: boundaryHour)
    }

    /// Wall-clock minute (`0 ..< 1440`) for a conditional pre-cutoff reminder
    /// `leadMinutes` before `cutoffMinutes`, clamped to stay on the same journal
    /// day and never earlier than `windowStartMinutes` (when set).
    static func preCutoffReminderMinutes(
        cutoffMinutes: Int,
        leadMinutes: Int,
        windowStartMinutes: Int? = nil,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Int {
        let cutoffJournal = Calendar.journalMinutes(ofSlot: cutoffMinutes, boundaryHour: boundaryHour)
        let dayStartJournal = boundaryHour * 60
        let raw = cutoffJournal - max(0, leadMinutes)
        let floorJournal: Int
        if let start = windowStartMinutes {
            let startJournal = Calendar.journalMinutes(ofSlot: start, boundaryHour: boundaryHour)
            floorJournal = startJournal <= cutoffJournal ? max(dayStartJournal, startJournal) : dayStartJournal
        } else {
            floorJournal = dayStartJournal
        }
        let clamped = max(floorJournal, raw)
        return ((clamped % 1_440) + 1_440) % 1_440
    }

    // MARK: - Hourly & shifting interval schedules

    /// The most recent matching logged dose used to anchor a shifting interval.
    struct LastDoseAnchor: Sendable, Equatable, Hashable {
        let timestamp: Date
        var timeZoneIdentifier: String?
    }

    /// Fixed sub-day clock slots (`0 ..< 1440`) spaced every `intervalHours`
    /// starting at `anchorMinutes` within a journal day (`boundaryHour`).
    /// For intervals of 24 hours or longer, returns `[anchorMinutes]`.
    static func hourlySlotMinutes(
        intervalHours: Int,
        anchorMinutes: Int,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [Int] {
        guard intervalHours > 0 else { return [] }
        guard intervalHours < 24 else { return [((anchorMinutes % 1_440) + 1_440) % 1_440] }
        let step = intervalHours * 60
        let dayEnd = boundaryHour * 60 + 1_440
        var minute = Calendar.journalMinutes(ofSlot: anchorMinutes, boundaryHour: boundaryHour)
        var result: [Int] = []
        while minute < dayEnd {
            result.append(((minute % 1_440) + 1_440) % 1_440)
            minute += step
        }
        return result
    }

    /// Wall-clock minute (`0 ..< 1440`) of `date` in `calendar`.
    static func clockMinutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Next due timestamp for an interval-based med (hourly `intervalHours` or
    /// day-based interval with `shiftsFromLastDose`).
    ///
    /// - When `shiftsFromLastDose` is `true` and `lastDose` is present:
    ///   - Hourly (`intervalHours`): `lastDose.timestamp + intervalHours * 3600`.
    ///   - Day-based (`intervalDays`): `lastDoseJournalDay + intervalDays` at the
    ///     earliest configured reminder time (or the start of that journal day
    ///     when untimed).
    /// - When `lastDose` is `nil` (no history yet), falls back to the initial
    ///   schedule derived from `startDate` and `reminderTimesMinutes`.
    static func nextIntervalDueDate(
        intervalHours: Int?,
        frequency: DoseFrequency,
        intervalDays: Int,
        shiftsFromLastDose: Bool,
        startDate: Date,
        reminderTimesMinutes: [Int],
        lastDose: LastDoseAnchor?,
        now: Date,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Date? {
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let startDay = startDate == .distantPast ? today : calendar.startOfDay(for: startDate)
        let firstAnchor = reminderTimesMinutes.min {
            Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
        }

        if let hours = intervalHours, hours > 0 {
            let intervalSeconds = TimeInterval(hours) * 3_600
            if shiftsFromLastDose, let lastDose {
                return lastDose.timestamp.addingTimeInterval(intervalSeconds)
            }
            let anchorDay = max(today, startDay)
            if !shiftsFromLastDose, hours < 24, let firstAnchor {
                let todaySlots = hourlySlotMinutes(
                    intervalHours: hours, anchorMinutes: firstAnchor, boundaryHour: boundaryHour,
                ).map { calendar.date(ofSlot: $0, inJournalDay: anchorDay, boundaryHour: boundaryHour) }
                if let lastDose {
                    if let nextToday = todaySlots.first(where: { $0 > lastDose.timestamp }) {
                        return nextToday
                    }
                    let nextDay = calendar.journalDay(after: anchorDay)
                    return calendar.date(ofSlot: firstAnchor, inJournalDay: nextDay, boundaryHour: boundaryHour)
                }
                return todaySlots.first(where: { $0 >= now }) ?? todaySlots.first
            }
            if let firstAnchor {
                let origin = calendar.date(ofSlot: firstAnchor, inJournalDay: startDay, boundaryHour: boundaryHour)
                if !shiftsFromLastDose, let lastDose {
                    if origin > lastDose.timestamp { return origin }
                    let elapsed = lastDose.timestamp.timeIntervalSince(origin)
                    let steps = Int(floor(elapsed / intervalSeconds)) + 1
                    return origin.addingTimeInterval(TimeInterval(steps) * intervalSeconds)
                }
                if lastDose == nil {
                    return calendar.date(ofSlot: firstAnchor, inJournalDay: anchorDay, boundaryHour: boundaryHour)
                }
            }
            if let lastDose {
                return lastDose.timestamp.addingTimeInterval(intervalSeconds)
            }
            return calendar.journalDayStart(of: anchorDay, boundaryHour: boundaryHour)
        }

        guard shiftsFromLastDose, let days = frequency.intervalDays(custom: intervalDays) else {
            return nil
        }

        if let lastDose {
            let lastDay = calendar.journalDay(
                for: lastDose.timestamp, loggedIn: lastDose.timeZoneIdentifier, boundaryHour: boundaryHour,
            )
            let nextDay = calendar.date(byAdding: .day, value: days, to: lastDay)
                ?? lastDay.addingTimeInterval(TimeInterval(days) * 86_400)
            if let firstAnchor {
                return calendar.date(ofSlot: firstAnchor, inJournalDay: nextDay, boundaryHour: boundaryHour)
            }
            return calendar.journalDayStart(of: nextDay, boundaryHour: boundaryHour)
        }

        // No-history initial fallback: first due day >= today from the fixed cadence.
        var day = today
        for _ in 0 ... 2 * DoseFrequency.intervalRange.upperBound {
            if isDue(
                startDate: startDate, frequency: frequency, frequencyDays: [],
                intervalDays: intervalDays, on: day, calendar: calendar,
            ) {
                if let firstAnchor {
                    return calendar.date(ofSlot: firstAnchor, inJournalDay: day, boundaryHour: boundaryHour)
                }
                return calendar.journalDayStart(of: day, boundaryHour: boundaryHour)
            }
            day = calendar.journalDay(after: day)
        }
        return nil
    }

    /// Whether a day-based shifting-interval med is due on `day`, given the most
    /// recent matching dose logged strictly before `day`.
    ///
    /// - `includeOverdue`: `true` for live surfaces (today stays actionable if a
    ///   dose was missed yesterday until the user takes it); `false` for
    ///   historical adherence days so an unlogged stretch does not multiply misses.
    static func isShiftingDayDue(
        frequency: DoseFrequency,
        intervalDays: Int,
        startDate: Date,
        lastDoseBeforeDay: LastDoseAnchor?,
        on day: Date,
        includeOverdue: Bool,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        let targetDay = calendar.startOfDay(for: day)
        let start = calendar.startOfDay(for: startDate)
        guard targetDay >= start else { return false }

        guard let days = frequency.intervalDays(custom: intervalDays) else {
            return isDue(
                startDate: startDate, frequency: frequency, frequencyDays: [],
                intervalDays: intervalDays, on: targetDay, calendar: calendar,
            )
        }
        guard let lastDoseBeforeDay else {
            // No prior dose: fall back to the fixed initial schedule.
            return isDue(
                startDate: startDate, frequency: frequency, frequencyDays: [],
                intervalDays: intervalDays, on: targetDay, calendar: calendar,
            )
        }
        let lastDay = calendar.journalDay(
            for: lastDoseBeforeDay.timestamp,
            loggedIn: lastDoseBeforeDay.timeZoneIdentifier,
            boundaryHour: boundaryHour,
        )
        let expectedDay = calendar.date(byAdding: .day, value: days, to: lastDay)
            ?? lastDay.addingTimeInterval(TimeInterval(days) * 86_400)
        return includeOverdue ? targetDay >= expectedDay : targetDay == expectedDay
    }

    /// Upcoming one-shot reminder fire dates (`> now`) for an hourly-interval
    /// med or a day-based shifting-interval med.
    static func nextIntervalReminderDates(
        intervalHours: Int?,
        frequency: DoseFrequency,
        intervalDays: Int,
        shiftsFromLastDose: Bool,
        startDate: Date,
        reminderTimesMinutes: [Int],
        lastDose: LastDoseAnchor?,
        satisfiedSlots: Set<Int> = [],
        satisfiedToday: Bool = false,
        limit: Int = 2,
        now: Date,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [Date] {
        guard limit > 0 else { return [] }
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)

        if let hours = intervalHours, hours > 0 {
            let intervalSeconds = TimeInterval(hours) * 3_600
            if shiftsFromLastDose {
                guard let firstDue = nextIntervalDueDate(
                    intervalHours: hours, frequency: frequency, intervalDays: intervalDays,
                    shiftsFromLastDose: true, startDate: startDate,
                    reminderTimesMinutes: reminderTimesMinutes, lastDose: lastDose,
                    now: now, calendar: calendar, boundaryHour: boundaryHour,
                ) else { return [] }

                // When already overdue without a new logged dose, wait for the user
                // to take it rather than scheduling a phantom future cycle.
                if firstDue <= now { return [] }

                var cursor = firstDue
                if satisfiedToday, calendar.journalDay(for: cursor, boundaryHour: boundaryHour) == today {
                    cursor = cursor.addingTimeInterval(intervalSeconds)
                }
                return (0 ..< limit).map { cursor.addingTimeInterval(TimeInterval($0) * intervalSeconds) }
            }

            // Fixed every-N-hours schedule.
            let startDay = startDate == .distantPast ? today : calendar.startOfDay(for: startDate)
            let anchor = reminderTimesMinutes.min {
                Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                    < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
            } ?? (8 * 60)
            var firings: [Date] = []
            if hours < 24 {
                let slots = hourlySlotMinutes(intervalHours: hours, anchorMinutes: anchor, boundaryHour: boundaryHour)
                var day = max(today, startDay)
                for _ in 0 ... 7 where firings.count < limit {
                    for slot in slots where firings.count < limit {
                        if day == today, satisfiedToday || satisfiedSlots.contains(slot) { continue }
                        let fire = calendar.date(ofSlot: slot, inJournalDay: day, boundaryHour: boundaryHour)
                        if fire > now {
                            firings.append(fire)
                        }
                    }
                    day = calendar.journalDay(after: day)
                }
            } else {
                var cursor = calendar.date(ofSlot: anchor, inJournalDay: startDay, boundaryHour: boundaryHour)
                if cursor <= now {
                    let elapsed = now.timeIntervalSince(cursor)
                    let steps = Int(floor(elapsed / intervalSeconds)) + 1
                    cursor = cursor.addingTimeInterval(TimeInterval(steps) * intervalSeconds)
                }
                while firings.count < limit {
                    if !(satisfiedToday && calendar.journalDay(for: cursor, boundaryHour: boundaryHour) == today) {
                        firings.append(cursor)
                    }
                    cursor = cursor.addingTimeInterval(intervalSeconds)
                }
            }
            return firings
        }

        guard shiftsFromLastDose, let days = frequency.intervalDays(custom: intervalDays) else {
            return []
        }

        let sortedTimes = reminderTimesMinutes.sorted {
            Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
        }
        guard !sortedTimes.isEmpty else { return [] }

        if let lastDose {
            let lastDay = calendar.journalDay(
                for: lastDose.timestamp, loggedIn: lastDose.timeZoneIdentifier, boundaryHour: boundaryHour,
            )
            var firings: [Date] = []
            var cycle = 1
            while firings.count < limit, cycle <= limit + 2 {
                let dueDay = calendar.date(byAdding: .day, value: days * cycle, to: lastDay)
                    ?? lastDay.addingTimeInterval(TimeInterval(days * cycle) * 86_400)
                cycle += 1
                if satisfiedToday, dueDay == today { continue }
                for time in sortedTimes where firings.count < limit {
                    if dueDay == today, satisfiedSlots.contains(time) { continue }
                    let fire = calendar.date(ofSlot: time, inJournalDay: dueDay, boundaryHour: boundaryHour)
                    if fire > now {
                        firings.append(fire)
                    }
                }
            }
            return firings
        }

        // No-history initial fallback for day-based shifting med.
        var firings: [Date] = []
        var day = today
        for _ in 0 ... 2 * DoseFrequency.intervalRange.upperBound where firings.count < limit {
            defer { day = calendar.journalDay(after: day) }
            guard isDue(
                startDate: startDate, frequency: frequency, frequencyDays: [],
                intervalDays: intervalDays, on: day, calendar: calendar,
            ) else { continue }
            if satisfiedToday, day == today { continue }
            for time in sortedTimes where firings.count < limit {
                if day == today, satisfiedSlots.contains(time) { continue }
                let fire = calendar.date(ofSlot: time, inJournalDay: day, boundaryHour: boundaryHour)
                if fire > now {
                    firings.append(fire)
                }
            }
        }
        return firings
    }
}
