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
        items: [DailyDoseItem], todayEntries: [DoseEntry], now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [DueNowSlot] {
        guard !items.isEmpty else { return [] }
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)

        var slots: [DueNowSlot] = []
        for item in items where !item.isAsNeeded && AdherenceCalculator.isDue(item, on: today, calendar: calendar) {
            let status = openSlots(of: item, todayEntries: todayEntries, calendar: calendar, boundaryHour: boundaryHour)
            if let cutoff = item.cutoffMinutes {
                guard !status.hasDose else { continue }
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
                guard !status.hasDose else { continue }
                slots.append(DueNowSlot(id: "\(item.identityKey)|any", item: DailyMedSnapshot(item), slotMinutes: nil))
                continue
            }
            // The earliest uncovered slot, and only if its window has opened.
            guard let slot = status.open.first else { continue }
            guard Calendar.journalMinutes(ofSlot: slot, boundaryHour: boundaryHour) <= nowMinutes + dueSoonLeadMinutes else { continue }
            slots.append(DueNowSlot(id: "\(item.identityKey)|\(slot)", item: DailyMedSnapshot(item), slotMinutes: slot))
        }
        func order(_ slot: DueNowSlot) -> Int {
            slot.slotMinutes.map { Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) } ?? .max
        }
        return slots.sorted { (order($0), $0.item.sortOrder) < (order($1), $1.item.sortOrder) }
    }

    /// `item`'s set times and still-open slots in journal-day order, plus
    /// whether any of `todayEntries` matched `item`. Uses each dose's own
    /// logged clock and explicit ``DoseEntry/medSlotMinutes`` via
    /// ``MedSchedule/openSlots(times:doses:boundaryHour:)``. Shared by
    /// ``derive(items:todayEntries:now:calendar:boundaryHour:)`` and the dock
    /// label's next-med lookup.
    static func openSlots(
        of item: DailyDoseItem,
        todayEntries: [DoseEntry],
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
        let open = MedSchedule.openSlots(times: times, doses: doses, boundaryHour: boundaryHour)
        return (!doses.isEmpty, open, times)
    }
}
