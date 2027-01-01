import Foundation
import SwiftData
import SwiftUI

/// One checkable dose slot on a single journal day in ``AdherenceView``.
///
/// Mirrors ``MyMedsCard/MedSlot`` for any date — today, yesterday, earlier this
/// month, or a pre-start backfill day — while holding a value snapshot
/// (``DailyMedSnapshot``) instead of the live `@Model`.
struct AdherenceDaySlot: Identifiable, Equatable {
    let med: DailyMedSnapshot
    let itemID: PersistentIdentifier
    /// Reminder time in minutes from midnight, or `nil` for an anytime med.
    let slotMinutes: Int?
    /// Zero-based position among this med's slots on this day.
    let slotIndex: Int
    /// Total expected slots for this med on this day (`max(1, reminderTimesMinutes.count)`).
    let slotCount: Int
    let state: MyMedsCard.SlotState
    /// The `DoseEntry.id` satisfying this slot when ``state`` is `.taken`.
    let satisfyingEntryID: UUID?
    /// When the satisfying dose was actually logged, when ``state`` is `.taken`.
    let loggedTimestamp: Date?
    /// `true` when the med was scheduled on this day; `false` when offered for
    /// pre-start backfill before `startDate`.
    let isScheduledOnDay: Bool
    /// Daily-window bounds when the med uses a cutoff window rather than fixed times.
    var windowStartMinutes: Int?
    var cutoffMinutes: Int?
    /// Exact due timestamp for an hourly/shifting-interval slot.
    var dueDate: Date?
    /// Whether logging this slot shifts subsequent due times from the logged timestamp.
    var isShiftingInterval = false

    var hasDailyWindow: Bool {
        cutoffMinutes != nil
    }

    var id: String {
        "\(med.substance)#\(med.sortOrder)#\(slotIndex)"
    }

    var taken: Bool {
        state == .taken
    }

    /// Pending and at or past its scheduled time on today's journal-day clock.
    func isDueNow(
        isToday: Bool,
        nowMinutes: Int,
        at now: Date? = nil,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Bool {
        guard isToday, state == .pending else { return false }
        if let dueDate, let now {
            return dueDate <= now
        }
        if let cutoffMinutes {
            if case .open = MedSchedule.windowPhase(
                windowStartMinutes: windowStartMinutes,
                cutoffMinutes: cutoffMinutes,
                nowMinutes: nowMinutes,
                boundaryHour: boundaryHour,
            ) {
                return true
            }
            return false
        }
        guard let slotMinutes else { return true }
        return Calendar.journalMinutes(ofSlot: slotMinutes, boundaryHour: boundaryHour) <= nowMinutes
    }

    /// Whether a daily-window slot has passed its cutoff unlogged on today's clock.
    func isWindowMissed(isToday: Bool, nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
        guard isToday, state == .pending, let cutoffMinutes else { return false }
        if case .missed = MedSchedule.windowPhase(
            windowStartMinutes: windowStartMinutes,
            cutoffMinutes: cutoffMinutes,
            nowMinutes: nowMinutes,
            boundaryHour: boundaryHour,
        ) {
            return true
        }
        return false
    }

    /// Display text for a daily-window slot on the selected day.
    func windowStatusText(isToday: Bool, nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> String? {
        guard let cutoffMinutes else { return nil }
        if isToday, state == .pending,
           case let .upcoming(opensAt) = MedSchedule.windowPhase(
               windowStartMinutes: windowStartMinutes,
               cutoffMinutes: cutoffMinutes,
               nowMinutes: nowMinutes,
               boundaryHour: boundaryHour,
           ) {
            return String(localized: "Window opens at \(ClockTime.text(opensAt))")
        }
        return String(localized: "Take by \(ClockTime.text(cutoffMinutes))")
    }

    /// Pending on today and more than ``MyMedsCard/MedSlot/lateAfterMinutes``
    /// past its reminder time. An anytime, daily-window, or past-day slot never prompts.
    func isLate(isToday: Bool, nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
        guard isToday, state == .pending, !hasDailyWindow, let slotMinutes else { return false }
        return Calendar.journalMinutes(ofSlot: slotMinutes, boundaryHour: boundaryHour)
            + MyMedsCard.MedSlot.lateAfterMinutes < nowMinutes
    }
}

/// The selected day's complete checklist state derived by ``AdherenceModel``.
struct AdherenceDaySnapshot: Equatable {
    let day: Date
    let slots: [AdherenceDaySlot]
    /// Taken count across scheduled + backfilled items (matches ``DayAdherence/takenCount``).
    let takenCount: Int
    /// Expected count across scheduled + backfilled items (matches ``DayAdherence/totalCount``).
    let totalCount: Int
    /// `true` when no med had started yet on ``day`` — every slot is offered for
    /// optional backfill without counting the day as missed.
    let isPreStartOnly: Bool
}

/// Ephemeral confirmation shown after a 1-tap log in ``AdherenceView``.
struct AdherenceUndoNotice: Equatable {
    let id: UUID
    let message: String
    let entryIDs: [UUID]
}

/// The adherence figures and selected-day checklist ``AdherenceView`` renders.
///
/// The calendar pass groups the journal once by day and calls
/// ``AdherenceCalculator/adherence(for:entries:dailyItems:)`` once per day in
/// the displayed month and visible week, plus builds the selected day's
/// checkable slot list. Recomputing runs on explicit refreshes (dose commits,
/// med schedule edits, paging, or day selection) rather than on every `body`.
@Observable
@MainActor
final class AdherenceModel {
    /// The displayed month, day by day, in calendar order.
    private(set) var monthAdherence: [DayAdherence] = []

    /// Adherence keyed by journal day (`startOfDay`) across the displayed month
    /// plus the visible week strip (which can straddle two months), so every
    /// cell is an O(1) lookup.
    private(set) var adherenceByDay: [Date: DayAdherence] = [:]

    /// The currently selected day's checkable slots and totals.
    private(set) var selectedDaySnapshot: AdherenceDaySnapshot?

    /// Picker selection and layout state owned by the model so navigation logic
    /// stays unit-testable and ``AdherenceView`` stays thin.
    var selectedDay: Date
    var weekAnchor: Date
    var displayedMonth: Date
    var monthExpanded = false
    var supplementsExpanded = false

    /// Interaction warnings blocking a tap on today's checklist.
    private(set) var interactionWarnings: [InteractionResult] = []
    private(set) var pendingSlots: [AdherenceDaySlot] = []
    private(set) var pendingTimestamp: Date?
    private(set) var pendingDay: Date?

    /// Non-blocking Undo banner shown briefly after a direct log.
    var undoNotice: AdherenceUndoNotice?

    var calendar: Calendar { .current }

    init(now: Date = .now) {
        let cal = Calendar.current
        let today = cal.journalDay(for: now)
        selectedDay = today
        weekAnchor = today
        displayedMonth = Self.startOfMonth(for: today, calendar: cal)
    }

    /// Selects `day` (clamped to `today`), syncing the week strip and displayed month.
    func selectDay(_ day: Date, now: Date = .now) {
        let today = calendar.journalDay(for: now)
        let normalized = min(calendar.startOfDay(for: day), today)
        selectedDay = normalized
        weekAnchor = normalized
        displayedMonth = Self.startOfMonth(for: normalized, calendar: calendar)
    }

    /// Expands the week strip into the full month calendar (keeping whichever
    /// month the strip was paged to) or collapses back onto ``selectedDay``'s week.
    func toggleMonthExpanded() {
        monthExpanded.toggle()
        if !monthExpanded {
            weekAnchor = selectedDay
            displayedMonth = Self.startOfMonth(for: selectedDay, calendar: calendar)
        }
    }

    /// Shifts by ±1 month when expanded, or ±7 days when collapsed, clamped to `today`.
    func stepPeriod(by delta: Int, now: Date = .now) {
        let today = calendar.journalDay(for: now)
        if monthExpanded {
            guard let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) else { return }
            displayedMonth = min(
                Self.startOfMonth(for: next, calendar: calendar),
                Self.startOfMonth(for: today, calendar: calendar),
            )
        } else {
            guard let next = calendar.date(byAdding: .day, value: delta * 7, to: weekAnchor) else { return }
            let normalized = min(calendar.startOfDay(for: next), today)
            weekAnchor = normalized
            displayedMonth = Self.startOfMonth(for: normalized, calendar: calendar)
        }
    }

    /// Recomputes the displayed month, visible week strip, and selected day's
    /// live checklist using the model's current picker state.
    func recompute(entries: [DoseEntry], dailyItems: [DailyDoseItem], occurrences: [RoutineOccurrence]) {
        recompute(
            entries: entries,
            dailyItems: dailyItems,
            occurrences: occurrences,
            displayedMonth: displayedMonth,
            weekAnchor: weekAnchor,
            selectedDay: selectedDay,
        )
    }

    /// Hash of every input that can change adherence figures or checklist rows.
    static func refreshToken(
        dailyItems: [DailyDoseItem],
        occurrences: [RoutineOccurrence] = [],
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(Calendar.sessionDayBoundaryHour)
        for item in dailyItems {
            hasher.combine(item.substance)
            hasher.combine(item.substanceUID)
            hasher.combine(item.productName)
            hasher.combine(item.amount)
            hasher.combine(item.unit)
            hasher.combine(item.route)
            hasher.combine(item.isQuiet)
            hasher.combine(item.sortOrder)
            hasher.combine(item.startDate)
            hasher.combine(item.frequency)
            hasher.combine(item.frequencyDays)
            hasher.combine(item.frequencyIntervalDays)
            hasher.combine(item.reminderTimesMinutes)
            hasher.combine(item.windowStartMinutes)
            hasher.combine(item.cutoffMinutes)
            hasher.combine(item.preCutoffReminderMinutes)
            hasher.combine(item.intervalHours)
            hasher.combine(item.shiftsFromLastDose)
            hasher.combine(item.isAsNeeded)
            hasher.combine(item.isDeleted)
        }
        for occurrence in occurrences where occurrence.state == .skipped {
            hasher.combine(occurrence.dueDay)
            hasher.combine(occurrence.substance)
            hasher.combine(occurrence.slotMinutes)
            hasher.combine(occurrence.stateRaw)
        }
        return hasher.finalize()
    }

    /// The displayed month's days that had something due and have already
    /// happened — the only ones a count can honestly be taken over.
    private var actionableDays: [DayAdherence] {
        let today = calendar.journalDay(for: .now)
        return monthAdherence.filter { $0.status != .noData && $0.date <= today }
    }

    /// Scheduled doses taken so far in the displayed month, and how many were scheduled.
    var monthDosesTaken: Int {
        actionableDays.reduce(0) { $0 + $1.takenCount }
    }

    var monthDosesDue: Int {
        actionableDays.reduce(0) { $0 + $1.totalCount }
    }

    /// Recomputes the displayed month, visible week strip, and selected day's
    /// live checklist in one pass over the journal. A call that changes only
    /// the selected day reuses the month and week, recomputing today's cell
    /// (the one that reads the clock) and the selected day's checklist.
    func recompute(
        entries: [DoseEntry],
        dailyItems: [DailyDoseItem],
        occurrences: [RoutineOccurrence],
        displayedMonth: Date,
        weekAnchor: Date,
        selectedDay: Date,
        now: Date = .now,
    ) {
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let monthStart = Self.startOfMonth(for: displayedMonth, calendar: calendar)
        let weekDays = Self.weekDays(containing: weekAnchor, calendar: calendar)
        let products = CustomSubstanceStore.shared.productMeds
        var keyHasher = Hasher()
        keyHasher.combine(Self.refreshToken(dailyItems: dailyItems))
        keyHasher.combine(entries.count)
        keyHasher.combine(products)
        keyHasher.combine(calendar)
        keyHasher.combine(today)
        keyHasher.combine(monthStart)
        keyHasher.combine(weekDays.first)
        let key = keyHasher.finalize()

        let period: PeriodMemo
        if let periodMemo, periodMemo.key == key {
            period = periodMemo
            if period.byDay[today] != nil {
                let fresh = AdherenceCalculator.adherence(
                    for: today, entries: period.entriesByDay[today] ?? [], dailyItems: dailyItems,
                    calendar: calendar, boundaryHour: boundaryHour, scheduleOpens: period.scheduleOpens,
                    medHistory: period.history, now: now,
                )
                period.byDay[today] = fresh
                if let index = period.month.firstIndex(where: { $0.date == today }) {
                    period.month[index] = fresh
                }
            }
        } else {
            period = Self.period(
                entries: entries, dailyItems: dailyItems,
                monthStart: monthStart, weekDays: weekDays, key: key,
                calendar: calendar, boundaryHour: boundaryHour, now: now,
            )
            periodMemo = period
        }

        monthAdherence = period.month
        adherenceByDay = period.byDay

        let normalizedSelected = calendar.startOfDay(for: selectedDay)
        selectedDaySnapshot = Self.daySnapshot(
            for: normalizedSelected,
            dayEntries: period.entriesByDay[normalizedSelected] ?? [],
            dailyItems: dailyItems,
            occurrences: occurrences,
            scheduleOpens: period.scheduleOpens,
            allEntries: entries,
            medHistory: period.history,
            now: now,
            calendar: calendar,
            boundaryHour: boundaryHour,
        )
    }

    /// The month and week figures, with what the selected day's checklist reads
    /// from the same pass, as of the inputs ``key`` hashes: the meds and the
    /// dose-log revision (``refreshToken(dailyItems:occurrences:)``), the number
    /// of doses, the product meds, the calendar, today's journal day, the month
    /// shown and the week shown.
    private final class PeriodMemo {
        let key: Int
        var month: [DayAdherence]
        var byDay: [Date: DayAdherence]
        let entriesByDay: [Date: [DoseEntry]]
        let scheduleOpens: [ObjectIdentifier: Date]
        let history: AdherenceCalculator.MedHistory

        init(
            key: Int, month: [DayAdherence], byDay: [Date: DayAdherence], entriesByDay: [Date: [DoseEntry]],
            scheduleOpens: [ObjectIdentifier: Date], history: AdherenceCalculator.MedHistory,
        ) {
            self.key = key
            self.month = month
            self.byDay = byDay
            self.entriesByDay = entriesByDay
            self.scheduleOpens = scheduleOpens
            self.history = history
        }
    }

    @ObservationIgnored private var periodMemo: PeriodMemo?

    private static func period(
        entries: [DoseEntry],
        dailyItems: [DailyDoseItem],
        monthStart: Date,
        weekDays: [Date],
        key: Int,
        calendar: Calendar,
        boundaryHour: Int,
        now: Date,
    ) -> PeriodMemo {
        let entriesByDay = entriesByDay(entries, calendar: calendar, boundaryHour: boundaryHour)
        let scheduleOpens = AdherenceCalculator.scheduleOpens(
            for: dailyItems, entries: entries, now: now, calendar: calendar, boundaryHour: boundaryHour,
        )
        let history = AdherenceCalculator.MedHistory(
            items: dailyItems, entries: entries, calendar: calendar, boundaryHour: boundaryHour,
        )
        func adherence(on dayStart: Date) -> DayAdherence {
            AdherenceCalculator.adherence(
                for: dayStart, entries: entriesByDay[dayStart] ?? [], dailyItems: dailyItems,
                calendar: calendar, boundaryHour: boundaryHour, scheduleOpens: scheduleOpens,
                medHistory: history, now: now,
            )
        }

        var month: [DayAdherence] = []
        var byDay: [Date: DayAdherence] = [:]
        for dayOffset in calendar.range(of: .day, in: .month, for: monthStart) ?? 1 ..< 1 {
            guard let date = calendar.date(byAdding: .day, value: dayOffset - 1, to: monthStart) else { continue }
            let dayStart = calendar.startOfDay(for: date)
            let day = adherence(on: dayStart)
            month.append(day)
            byDay[dayStart] = day
        }
        // Fill any week-strip days that spill into an adjacent month.
        for dayStart in weekDays where byDay[dayStart] == nil {
            byDay[dayStart] = adherence(on: dayStart)
        }
        return PeriodMemo(
            key: key, month: month, byDay: byDay, entriesByDay: entriesByDay,
            scheduleOpens: scheduleOpens, history: history,
        )
    }

    // MARK: - Interaction guard (today only)

    /// Whether `slots` may log straight away on `day`. Past days backfill
    /// already-taken doses and skip active-right-now interaction warnings; today
    /// runs the same `.notable`-and-above check as ``MyMedsModel``.
    func mayLog(
        slots: [AdherenceDaySlot],
        on day: Date,
        at timestamp: Date?,
        against recentEntries: [DoseEntry],
        now: Date = .now,
        mutedStore: MutedInteractionPairsStore = .shared,
    ) -> Bool {
        guard calendar.isJournalDayToday(day, now: now) else { return true }
        let names = slots.map(\.med.substance)
        let active = InteractionChecker.activeEntries(from: recentEntries)
        let warnings = mutedStore.filteringUnmuted(
            InteractionChecker.checkBatch(names, against: active).admitted(.notable),
        )
        guard !warnings.isEmpty else { return true }
        pendingSlots = slots
        pendingTimestamp = timestamp
        pendingDay = day
        interactionWarnings = warnings
        return false
    }

    func clearPending() {
        pendingSlots = []
        pendingTimestamp = nil
        pendingDay = nil
        interactionWarnings = []
    }

    // MARK: - Pure calendar & slot derivation

    /// Start of the calendar month containing `date`.
    nonisolated static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps).map(calendar.startOfDay(for:)) ?? calendar.startOfDay(for: date)
    }

    /// The seven consecutive journal days (as `startOfDay`) of the week
    /// containing `date`, anchored to `calendar.firstWeekday`.
    nonisolated static func weekDays(containing date: Date, calendar: Calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let offsetFromWeekStart = (weekday - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -offsetFromWeekStart, to: day) ?? day
        return (0 ..< 7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map(calendar.startOfDay(for:))
        }
    }

    /// The timestamp a 1-tap check-off stamps on `day`:
    /// - Today: `now` (late timed slots prompt separately for slot time vs now).
    /// - Past day with a scheduled reminder time: that wall-clock slot time on `day`.
    /// - Past day with a daily time window: midpoint of `windowStart..cutoff`
    ///   when `windowStart` is set, else one hour before `cutoff` (clamped to the
    ///   journal day start), so backfilled doses always land inside the window.
    /// - Past day with no reminder time ("Anytime"): noon on `day`.
    static func defaultTimestamp(
        for slotMinutes: Int?,
        windowStartMinutes: Int? = nil,
        cutoffMinutes: Int? = nil,
        on day: Date,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Date {
        if calendar.isJournalDayToday(day, now: now, boundaryHour: boundaryHour) {
            return now
        }
        let targetMinutes: Int
        if let slotMinutes {
            targetMinutes = slotMinutes
        } else if let cutoffMinutes {
            let cutoffJournal = Calendar.journalMinutes(ofSlot: cutoffMinutes, boundaryHour: boundaryHour)
            let chosenJournal: Int
            if let windowStartMinutes {
                let startJournal = Calendar.journalMinutes(ofSlot: windowStartMinutes, boundaryHour: boundaryHour)
                chosenJournal = startJournal < cutoffJournal ? (startJournal + cutoffJournal) / 2 : cutoffJournal
            } else {
                chosenJournal = max(boundaryHour * 60, cutoffJournal - 60)
            }
            targetMinutes = ((chosenJournal % 1_440) + 1_440) % 1_440
        } else {
            targetMinutes = AdherenceCalculator.noonMinutes
        }
        return AdherenceCalculator.slotDate(
            minutes: targetMinutes, on: day, calendar: calendar, boundaryHour: boundaryHour,
        )
    }

    /// Convenience overload reading slot time and window bounds directly from `slot`.
    static func defaultTimestamp(
        for slot: AdherenceDaySlot,
        on day: Date,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Date {
        defaultTimestamp(
            for: slot.slotMinutes,
            windowStartMinutes: slot.windowStartMinutes,
            cutoffMinutes: slot.cutoffMinutes,
            on: day,
            now: now,
            calendar: calendar,
            boundaryHour: boundaryHour,
        )
    }

    /// Derives the complete slot checklist for `day` (today, any past day, or a
    /// pre-start backfill day). Matches entries to slots using the same two-pass
    /// algorithm as ``RoutineOccurrenceService/plan``: explicit
    /// `DoseEntry.medSlotMinutes` claims its slot first, then remaining doses
    /// claim the nearest open slot on the journal-day clock.
    static func daySnapshot(
        for day: Date,
        dayEntries: [DoseEntry],
        dailyItems: [DailyDoseItem],
        occurrences: [RoutineOccurrence],
        scheduleOpens: [ObjectIdentifier: Date] = [:],
        allEntries: [DoseEntry]? = nil,
        medHistory: AdherenceCalculator.MedHistory? = nil,
        now: Date = .now,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> AdherenceDaySnapshot {
        let normalizedDay = calendar.startOfDay(for: day)
        let products = CustomSubstanceStore.shared.productMeds
        let history = medHistory ?? AdherenceCalculator.MedHistory(
            items: dailyItems, entries: allEntries ?? dayEntries, products: products,
            calendar: calendar, boundaryHour: boundaryHour,
        )

        var skippedKeys: Set<String> = []
        for occurrence in occurrences where occurrence.state == .skipped
            && calendar.startOfDay(for: occurrence.dueDay) == normalizedDay {
            skippedKeys.insert(RoutineOccurrenceService.slotKey(for: occurrence))
        }

        struct EvaluatedMed {
            let item: DailyDoseItem
            let doses: [DoseEntry]
            let scheduled: Bool
            let loggedBeforeStart: Bool
            let beforeStart: Bool
        }

        let evaluated: [EvaluatedMed] = dailyItems.compactMap { item in
            guard !item.isAsNeeded else { return nil }
            let matcher = AdherenceCalculator.MedMatcher(item, products: products)
            let itemDoses = dayEntries
                .filter { matcher.matches($0) }
                .sorted { $0.timestamp < $1.timestamp }
            let opensDay = scheduleOpens[ObjectIdentifier(item)]
            let startDay = calendar.startOfDay(for: item.startDate)
            let beforeStart = normalizedDay < startDay || (opensDay.map { normalizedDay < $0 } ?? false)
            let opensOk = opensDay.map { normalizedDay >= $0 } ?? true
            let scheduled: Bool = if item.isHourlyInterval || item.usesShiftingInterval {
                AdherenceCalculator.isDue(
                    item, on: normalizedDay, history: history, includeOverdue: false,
                    calendar: calendar, boundaryHour: boundaryHour,
                ) && opensOk
            } else {
                AdherenceCalculator.isDue(item, on: normalizedDay, calendar: calendar) && opensOk
            }
            let loggedLate = !scheduled && !itemDoses.isEmpty && opensOk
                && (item.isHourlyInterval || item.usesShiftingInterval)
                && AdherenceCalculator.isDue(
                    item, on: normalizedDay, history: history, includeOverdue: true,
                    calendar: calendar, boundaryHour: boundaryHour,
                )
            let loggedBeforeStart = !itemDoses.isEmpty && normalizedDay < startDay
            return EvaluatedMed(
                item: item,
                doses: itemDoses,
                scheduled: scheduled || loggedLate,
                loggedBeforeStart: loggedBeforeStart,
                beforeStart: beforeStart,
            )
        }

        // Only offer unstarted pre-start backfill rows on genuine pre-start days
        // where no med was scheduled yet, so scheduled days stay clean and never
        // show unstarted meds beside a "taken" total or inside Take All.
        let hasScheduledMed = evaluated.contains(where: \.scheduled)
        let activeMeds = evaluated.filter { med in
            if hasScheduledMed {
                return med.scheduled || med.loggedBeforeStart
            }
            return med.beforeStart || !med.doses.isEmpty
        }

        var slots: [AdherenceDaySlot] = []
        var scheduledOrBackfilledTaken = 0
        var scheduledOrBackfilledTotal = 0

        for med in activeMeds {
            let item = med.item
            let itemDoses = med.doses
            let scheduled = med.scheduled
            let snapshot = DailyMedSnapshot(item)

            if let hours = item.intervalHours, hours > 0, scheduled || !itemDoses.isEmpty {
                let plan = AdherenceCalculator.hourlyDaySlotPlan(
                    for: item,
                    hours: hours,
                    on: normalizedDay,
                    dayDoses: itemDoses,
                    medHistory: history,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                )
                switch plan {
                case let .fixed(fixedTimes):
                    let slotTimes: [Int?] = fixedTimes.isEmpty ? [nil] : fixedTimes.map { Optional($0) }
                    let skippedIndices: Set<Int> = Set(slotTimes.indices.filter { idx in
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            slotMinutes: slotTimes[idx],
                        )
                        return skippedKeys.contains(key)
                    })

                    var assigned: [Int: DoseEntry] = [:]
                    var unplaced: [DoseEntry] = []
                    func isOpen(_ index: Int) -> Bool {
                        !skippedIndices.contains(index) && assigned[index] == nil
                    }
                    for dose in itemDoses {
                        if let tagged = dose.medSlotMinutes,
                           let matchIdx = slotTimes.indices.first(where: { slotTimes[$0] == tagged && isOpen($0) }) {
                            assigned[matchIdx] = dose
                        } else {
                            unplaced.append(dose)
                        }
                    }
                    for dose in unplaced {
                        let doseMinutes = dose.journalMinutes(in: calendar, boundaryHour: boundaryHour)
                        let bestIdx = slotTimes.indices
                            .filter { isOpen($0) }
                            .min { lhs, rhs in
                                slotDistance(doseMinutes, to: slotTimes[lhs], boundaryHour: boundaryHour)
                                    < slotDistance(doseMinutes, to: slotTimes[rhs], boundaryHour: boundaryHour)
                            }
                        if let bestIdx {
                            assigned[bestIdx] = dose
                        }
                    }

                    for idx in slotTimes.indices {
                        let matchedDose = assigned[idx]
                        let state: MyMedsCard.SlotState = if skippedIndices.contains(idx) {
                            .skipped
                        } else if matchedDose != nil {
                            .taken
                        } else {
                            .pending
                        }
                        slots.append(AdherenceDaySlot(
                            med: snapshot,
                            itemID: item.persistentModelID,
                            slotMinutes: slotTimes[idx],
                            slotIndex: idx,
                            slotCount: slotTimes.count,
                            state: state,
                            satisfyingEntryID: matchedDose?.id,
                            loggedTimestamp: matchedDose?.timestamp,
                            isScheduledOnDay: scheduled,
                            isShiftingInterval: false,
                        ))
                    }
                    if scheduled || med.loggedBeforeStart {
                        scheduledOrBackfilledTotal += slotTimes.count
                        scheduledOrBackfilledTaken += min(itemDoses.count, slotTimes.count)
                    }
                    continue

                case let .dynamic(takenDoses, nextDue):
                    let totalSlots = max(1, takenDoses.count + (nextDue != nil ? 1 : 0))
                    var slotIndex = 0
                    for dose in takenDoses {
                        let takenMinutes = dose.medSlotMinutes ?? MedSchedule.clockMinutes(of: dose.timestamp, calendar: calendar)
                        slots.append(AdherenceDaySlot(
                            med: snapshot,
                            itemID: item.persistentModelID,
                            slotMinutes: takenMinutes,
                            slotIndex: slotIndex,
                            slotCount: totalSlots,
                            state: .taken,
                            satisfyingEntryID: dose.id,
                            loggedTimestamp: dose.timestamp,
                            isScheduledOnDay: scheduled,
                            dueDate: dose.timestamp,
                            isShiftingInterval: item.usesShiftingInterval,
                        ))
                        slotIndex += 1
                    }
                    if let nextDue {
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            slotMinutes: nextDue.minutes,
                        )
                        slots.append(AdherenceDaySlot(
                            med: snapshot,
                            itemID: item.persistentModelID,
                            slotMinutes: nextDue.minutes,
                            slotIndex: slotIndex,
                            slotCount: totalSlots,
                            state: skippedKeys.contains(key) ? .skipped : .pending,
                            satisfyingEntryID: nil,
                            loggedTimestamp: nil,
                            isScheduledOnDay: scheduled,
                            dueDate: nextDue.dueDate,
                            isShiftingInterval: item.usesShiftingInterval,
                        ))
                    } else if takenDoses.isEmpty {
                        let fallbackTime = item.reminderTimesMinutes.min()
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            slotMinutes: fallbackTime,
                        )
                        slots.append(AdherenceDaySlot(
                            med: snapshot,
                            itemID: item.persistentModelID,
                            slotMinutes: fallbackTime,
                            slotIndex: 0,
                            slotCount: 1,
                            state: skippedKeys.contains(key) ? .skipped : .pending,
                            satisfyingEntryID: nil,
                            loggedTimestamp: nil,
                            isScheduledOnDay: scheduled,
                            isShiftingInterval: item.usesShiftingInterval,
                        ))
                    }
                    if scheduled || med.loggedBeforeStart {
                        scheduledOrBackfilledTotal += totalSlots
                        scheduledOrBackfilledTaken += min(takenDoses.count, totalSlots)
                    }
                    continue
                }
            }

            let times = item.hasDailyWindow ? [] : item.reminderTimesMinutes.sorted()
            let slotTimes: [Int?] = times.isEmpty ? [nil] : times.map { Optional($0) }

            // Determine skipped status per slot index.
            let skippedIndices: Set<Int> = Set(slotTimes.indices.filter { idx in
                let key = RoutineOccurrenceService.slotKey(
                    substance: item.substance,
                    substanceUID: item.substanceUID,
                    route: item.route,
                    slotMinutes: slotTimes[idx],
                )
                return skippedKeys.contains(key)
            })

            // Two-pass dose-to-slot assignment matching RoutineOccurrenceService.
            var assigned: [Int: DoseEntry] = [:]
            var unplaced: [DoseEntry] = []

            func isOpen(_ index: Int) -> Bool {
                !skippedIndices.contains(index) && assigned[index] == nil
            }

            for dose in itemDoses {
                if let tagged = dose.medSlotMinutes,
                   let matchIdx = slotTimes.indices.first(where: { slotTimes[$0] == tagged && isOpen($0) }) {
                    assigned[matchIdx] = dose
                } else {
                    unplaced.append(dose)
                }
            }
            for dose in unplaced {
                let doseMinutes = dose.journalMinutes(in: calendar, boundaryHour: boundaryHour)
                let bestIdx = slotTimes.indices
                    .filter { isOpen($0) }
                    .min { lhs, rhs in
                        slotDistance(doseMinutes, to: slotTimes[lhs], boundaryHour: boundaryHour)
                            < slotDistance(doseMinutes, to: slotTimes[rhs], boundaryHour: boundaryHour)
                    }
                if let bestIdx {
                    assigned[bestIdx] = dose
                }
            }

            for idx in slotTimes.indices {
                let matchedDose = assigned[idx]
                let state: MyMedsCard.SlotState = if skippedIndices.contains(idx) {
                    .skipped
                } else if matchedDose != nil {
                    .taken
                } else {
                    .pending
                }
                slots.append(AdherenceDaySlot(
                    med: snapshot,
                    itemID: item.persistentModelID,
                    slotMinutes: slotTimes[idx],
                    slotIndex: idx,
                    slotCount: slotTimes.count,
                    state: state,
                    satisfyingEntryID: matchedDose?.id,
                    loggedTimestamp: matchedDose?.timestamp,
                    isScheduledOnDay: scheduled,
                    windowStartMinutes: item.windowStartMinutes,
                    cutoffMinutes: item.cutoffMinutes,
                ))
            }

            if scheduled || med.loggedBeforeStart {
                scheduledOrBackfilledTotal += slotTimes.count
                scheduledOrBackfilledTaken += min(itemDoses.count, slotTimes.count)
            }
        }

        func slotOrder(_ slot: AdherenceDaySlot) -> (Int, Int, Int) {
            let anchor = slot.slotMinutes ?? slot.windowStartMinutes ?? slot.cutoffMinutes
            let minuteOrder = anchor.map { Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) } ?? .max
            return (minuteOrder, slot.med.sortOrder, slot.slotIndex)
        }
        slots.sort { slotOrder($0) < slotOrder($1) }

        return AdherenceDaySnapshot(
            day: normalizedDay,
            slots: slots,
            takenCount: scheduledOrBackfilledTaken,
            totalCount: scheduledOrBackfilledTotal,
            isPreStartOnly: !hasScheduledMed && !slots.isEmpty,
        )
    }

    private nonisolated static func slotDistance(_ entryMinutes: Int, to slotMinutes: Int?, boundaryHour: Int) -> Int {
        guard let slotMinutes else { return .max / 2 }
        return abs(entryMinutes - Calendar.journalMinutes(ofSlot: slotMinutes, boundaryHour: boundaryHour))
    }

    /// Doses bucketed by each one's own journal day, read on the clock of the
    /// zone it was logged in — the same test `adherence(for:)` applies.
    private static func entriesByDay(
        _ entries: [DoseEntry], calendar: Calendar, boundaryHour: Int,
    ) -> [Date: [DoseEntry]] {
        var entriesByDay: [Date: [DoseEntry]] = [:]
        for entry in entries {
            entriesByDay[entry.journalDay(in: calendar, boundaryHour: boundaryHour), default: []].append(entry)
        }
        return entriesByDay
    }
}
