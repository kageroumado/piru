import Foundation
import SwiftData

extension DueNowSlot {
    /// The due-now derivation, shared by the My Meds pills and the tab-bar
    /// accessory badge: for each non-PRN med due today, the earliest uncovered
    /// slot whose time is within ``dueSoonLeadMinutes`` (or already past).
    /// Coverage follows ``MedSchedule/openSlots(times:doses:boundaryHour:)``
    /// (stamped ``DoseEntry/medSlotMinutes`` claims its exact slot first, then
    /// untagged doses claim the nearest open slot on the journal-day clock),
    /// mirroring MyMedsCard. Anytime meds (no set times) are due all day until
    /// taken and sort behind timed slots so an overdue 8:00 pill outranks the
    /// anytime vitamin.
    ///
    /// "Taken" is counted with ``AdherenceCalculator/entryMatches(entry:item:)``
    /// — the SAME matcher MyMedsCard uses (identity *or* name, same route), so
    /// the accessory and My Meds never disagree about what counts as taken.
    ///
    /// Today is the journal day, and times are read on its clock
    /// (``Foundation/Calendar/journalMinutes(for:loggedIn:boundaryHour:)``).
    static func derive(
        items: [DailyDoseItem], todayEntries: [DoseEntry],
        historyEntries: [DoseEntry]? = nil,
        skippedSlotKeys: Set<String>? = nil,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [DueNowSlot] {
        guard !items.isEmpty else { return [] }
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
        let history = historyEntries ?? todayEntries
        let skippedKeys = skippedSlotKeys ?? resolveSkippedSlotKeys(items: items, on: today)

        func isSkipped(_ item: DailyDoseItem, slotMinutes: Int?) -> Bool {
            guard !skippedKeys.isEmpty else { return false }
            let key = RoutineOccurrenceService.slotKey(
                substance: item.substance,
                substanceUID: item.substanceUID,
                route: item.route,
                slotMinutes: slotMinutes,
            )
            return skippedKeys.contains(key)
        }

        var slots: [DueNowSlot] = []
        for item in items where !item.isAsNeeded {
            if let hours = item.intervalHours, hours > 0 {
                let matched = history.filter {
                    $0.timestamp <= now && AdherenceCalculator.entryMatches(entry: $0, item: item)
                }
                if item.shiftsFromLastDose {
                    let last = matched.max { $0.timestamp < $1.timestamp }.map {
                        MedSchedule.LastDoseAnchor(timestamp: $0.timestamp, timeZoneIdentifier: $0.timeZoneIdentifier)
                    }
                    guard let nextDue = MedSchedule.nextIntervalDueDate(
                        intervalHours: hours,
                        frequency: item.frequency,
                        intervalDays: item.frequencyIntervalDays,
                        shiftsFromLastDose: true,
                        startDate: item.startDate,
                        reminderTimesMinutes: item.reminderTimesMinutes,
                        lastDose: last,
                        now: now,
                        calendar: calendar,
                        boundaryHour: boundaryHour,
                    ) else { continue }
                    let leadMinutes = min(dueSoonLeadMinutes, max(15, hours * 60 / 4))
                    guard nextDue <= now.addingTimeInterval(TimeInterval(leadMinutes * 60)) else { continue }
                    let clock = MedSchedule.clockMinutes(of: nextDue, calendar: calendar)
                    guard !isSkipped(item, slotMinutes: clock) else { continue }
                    slots.append(DueNowSlot(
                        id: "\(item.identityKey)|interval|\(Int(nextDue.timeIntervalSince1970))",
                        item: DailyMedSnapshot(item),
                        slotMinutes: clock,
                        dueDate: nextDue,
                    ))
                } else if hours < 24 {
                    guard today >= calendar.startOfDay(for: item.startDate) else { continue }
                    let anchor = item.reminderTimesMinutes.min {
                        Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                            < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
                    } ?? (8 * 60)
                    let fixedTimes = MedSchedule.hourlySlotMinutes(
                        intervalHours: hours, anchorMinutes: anchor, boundaryHour: boundaryHour,
                    )
                    let doses = todayEntries
                        .filter { AdherenceCalculator.entryMatches(entry: $0, item: item) }
                        .map { (minutes: $0.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: $0.medSlotMinutes) }
                    let open = MedSchedule.openSlots(times: fixedTimes, doses: doses, boundaryHour: boundaryHour)
                        .filter { !isSkipped(item, slotMinutes: $0) }
                    guard let slot = open.first else { continue }
                    guard Calendar.journalMinutes(ofSlot: slot, boundaryHour: boundaryHour) <= nowMinutes + dueSoonLeadMinutes else { continue }
                    slots.append(DueNowSlot(id: "\(item.identityKey)|\(slot)", item: DailyMedSnapshot(item), slotMinutes: slot))
                } else {
                    let last = matched.max { $0.timestamp < $1.timestamp }.map {
                        MedSchedule.LastDoseAnchor(timestamp: $0.timestamp, timeZoneIdentifier: $0.timeZoneIdentifier)
                    }
                    guard let nextDue = MedSchedule.nextIntervalDueDate(
                        intervalHours: hours,
                        frequency: item.frequency,
                        intervalDays: item.frequencyIntervalDays,
                        shiftsFromLastDose: false,
                        startDate: item.startDate,
                        reminderTimesMinutes: item.reminderTimesMinutes,
                        lastDose: last,
                        now: now,
                        calendar: calendar,
                        boundaryHour: boundaryHour,
                    ) else { continue }
                    guard nextDue <= now.addingTimeInterval(TimeInterval(dueSoonLeadMinutes * 60)) else { continue }
                    let clock = MedSchedule.clockMinutes(of: nextDue, calendar: calendar)
                    guard !isSkipped(item, slotMinutes: clock) else { continue }
                    slots.append(DueNowSlot(
                        id: "\(item.identityKey)|interval|\(Int(nextDue.timeIntervalSince1970))",
                        item: DailyMedSnapshot(item),
                        slotMinutes: clock,
                        dueDate: nextDue,
                    ))
                }
                continue
            }

            if item.usesShiftingInterval {
                let prior = history
                    .filter {
                        $0.journalDay(in: calendar, boundaryHour: boundaryHour) < today
                            && AdherenceCalculator.entryMatches(entry: $0, item: item)
                    }
                    .max { $0.timestamp < $1.timestamp }
                    .map { MedSchedule.LastDoseAnchor(timestamp: $0.timestamp, timeZoneIdentifier: $0.timeZoneIdentifier) }
                guard MedSchedule.isShiftingDayDue(
                    frequency: item.frequency,
                    intervalDays: item.frequencyIntervalDays,
                    startDate: item.startDate,
                    lastDoseBeforeDay: prior,
                    on: today,
                    includeOverdue: true,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ) else { continue }
            } else {
                guard AdherenceCalculator.isDue(item, on: today, calendar: calendar) else { continue }
            }

            let status = openSlots(
                of: item, todayEntries: todayEntries, skippedSlotKeys: skippedKeys,
                calendar: calendar, boundaryHour: boundaryHour,
            )
            if let cutoff = item.cutoffMinutes {
                guard !status.hasDose, !isSkipped(item, slotMinutes: nil) else { continue }
                let phase = MedSchedule.windowPhase(
                    windowStartMinutes: item.windowStartMinutes,
                    cutoffMinutes: cutoff,
                    nowMinutes: nowMinutes,
                    boundaryHour: boundaryHour,
                )
                if case .open = phase {
                    slots.append(DueNowSlot(
                        id: "\(item.identityKey)|window|\(cutoff)",
                        item: DailyMedSnapshot(item),
                        slotMinutes: cutoff,
                        windowStartMinutes: item.windowStartMinutes,
                        cutoffMinutes: cutoff,
                    ))
                }
                continue
            }
            if status.times.isEmpty {
                guard !status.hasDose, !isSkipped(item, slotMinutes: nil) else { continue }
                slots.append(DueNowSlot(id: "\(item.identityKey)|any", item: DailyMedSnapshot(item), slotMinutes: nil))
                continue
            }
            // The earliest uncovered, unskipped slot, and only if its window has opened.
            guard let slot = status.open.first else { continue }
            guard Calendar.journalMinutes(ofSlot: slot, boundaryHour: boundaryHour) <= nowMinutes + dueSoonLeadMinutes else { continue }
            slots.append(DueNowSlot(id: "\(item.identityKey)|\(slot)", item: DailyMedSnapshot(item), slotMinutes: slot))
        }
        func order(_ slot: DueNowSlot) -> Int {
            slot.slotMinutes.map { Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) } ?? .max
        }
        return slots.sorted { (order($0), $0.item.sortOrder) < (order($1), $1.item.sortOrder) }
    }

    /// `item`'s set times and still-open (unlogged and unskipped) slots in
    /// journal-day order, plus whether any of `todayEntries` matched `item`.
    /// Uses each dose's own logged clock and explicit ``DoseEntry/medSlotMinutes``
    /// via ``MedSchedule/openSlots(times:doses:boundaryHour:)``. Shared by
    /// ``derive(items:todayEntries:historyEntries:skippedSlotKeys:now:calendar:boundaryHour:)``
    /// and the dock label's next-med lookup.
    static func openSlots(
        of item: DailyDoseItem,
        todayEntries: [DoseEntry],
        skippedSlotKeys: Set<String>? = nil,
        calendar: Calendar = .current,
        boundaryHour: Int,
    ) -> (hasDose: Bool, open: [Int], times: [Int]) {
        let doses = todayEntries
            .filter { AdherenceCalculator.entryMatches(entry: $0, item: item) }
            .map { (minutes: $0.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: $0.medSlotMinutes) }
        let times = item.reminderTimesMinutes.sorted {
            Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
        }
        let skipped = skippedSlotKeys ?? resolveSkippedSlotKeys(
            items: [item],
            on: calendar.journalDay(for: .now, boundaryHour: boundaryHour),
        )
        let open = MedSchedule.openSlots(times: times, doses: doses, boundaryHour: boundaryHour).filter { slot in
            guard !skipped.isEmpty else { return true }
            let key = RoutineOccurrenceService.slotKey(
                substance: item.substance,
                substanceUID: item.substanceUID,
                route: item.route,
                slotMinutes: slot,
            )
            return !skipped.contains(key)
        }
        return (!doses.isEmpty, open, times)
    }

    /// Reads today's skipped occurrence slot keys from the persistent context
    /// backing `items`, so callers without an explicit `RoutineOccurrence` query
    /// (such as the bottom accessory bar) stay in sync with Skip Today.
    private static func resolveSkippedSlotKeys(items: [DailyDoseItem], on today: Date) -> Set<String> {
        guard let context = items.first(where: { !$0.isDeleted && $0.modelContext != nil })?.modelContext else {
            return []
        }
        let skippedRaw = RoutineOccurrence.State.skipped.rawValue
        let predicate = #Predicate<RoutineOccurrence> {
            $0.dueDay == today && $0.stateRaw == skippedRaw
        }
        let rows = (try? context.fetch(FetchDescriptor(predicate: predicate))) ?? []
        return Set(rows.map(RoutineOccurrenceService.slotKey(for:)))
    }
}
