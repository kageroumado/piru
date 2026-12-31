import Foundation
import SwiftData

/// The single writer of ``RoutineOccurrence`` state.
///
/// One occurrence per (med × time slot × day): a med with 8:00 and 13:00
/// reminder times has two rows per due day, a med with no set times has one
/// "anytime" row (`slotMinutes == nil`). As-needed meds carry no expectation
/// and get no occurrences. A day is a journal day (Settings ▸ Journal ▸ Day
/// Starts At), keyed by ``Foundation/Calendar/journalDay(for:boundaryHour:)``,
/// and a dose belongs to the journal day it fell in on the clock of the zone it
/// was logged in.
///
/// Rather than an incremental state machine hand-updated on every log, edit,
/// and delete — exactly where dose-scan inference failed silently —
/// ``reconcile(in:)`` idempotently re-derives today's occurrence states from
/// scratch on every call. The hooks that already funnel through
/// `DoseNotificationManager.syncMedReminders(in:)` (dose commits, med edits,
/// app foreground) therefore keep the record current for free.
@MainActor
enum RoutineOccurrenceService {
    /// Re-derive today's occurrence truth: expire past-day pendings to
    /// `missed`, materialize today's occurrences for due meds' slots, and
    /// re-run dose matching. `skipped` is a sticky user choice and survives;
    /// `logged` rows whose dose disappeared revert to `pending`. Saves only
    /// when the plan has something to write: an unchanged day leaves the
    /// context untouched, so no `@Query` re-evaluates for nothing.
    static func reconcile(in context: ModelContext, now: Date = .now) {
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = Calendar.current.journalDay(for: now, boundaryHour: boundaryHour)
        let products = CustomSubstanceStore.shared.productMeds
        let plan = plan(from: context, today: today, products: products)
        if !plan.isEmpty {
            apply(plan, in: context, today: today)
            context.saveOrLog("routine occurrences")
        }
        lastReconciled = ReconcileStamp(
            context: context, today: today, boundaryHour: boundaryHour, products: products, medsFingerprint: plan.medsFingerprint,
        )
    }

    /// ``reconcile(in:now:)``, skipped when the last one ran on these very inputs,
    /// so a second caller after the same commit (the Watch's med list, a second
    /// after the reminders) reads the rows the first one wrote.
    static func reconcileIfChanged(in context: ModelContext, now: Date = .now) {
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = Calendar.current.journalDay(for: now, boundaryHour: boundaryHour)
        let items = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        let stamp = ReconcileStamp(
            context: context, today: today, boundaryHour: boundaryHour,
            products: CustomSubstanceStore.shared.productMeds, medsFingerprint: medsFingerprint(items),
        )
        guard stamp != lastReconciled else { return }
        reconcile(in: context, now: now)
    }

    /// What the last ``reconcile(in:now:)`` read: the store, today's journal day
    /// and its boundary, the store's dose-log revision (every dose commit,
    /// skip, undo and sync merge moves it), the widget doses not yet announced,
    /// the product meds and every field of every med the plan reads.
    private struct ReconcileStamp: Equatable {
        /// Held weakly and compared by identity: a container made later at the
        /// same address is another store.
        weak var container: ModelContainer?
        let today: Date
        let boundaryHour: Int
        let revision: Int
        let outsideWrites: Int
        let products: [String: MedSchedule.ProductMed]
        let medsFingerprint: Int

        init(
            context: ModelContext, today: Date, boundaryHour: Int,
            products: [String: MedSchedule.ProductMed], medsFingerprint: Int,
        ) {
            container = context.container
            self.today = today
            self.boundaryHour = boundaryHour
            revision = DoseLogService.shared.revision(for: context)
            outsideWrites = OutsideDoseWrites.count(in: ProfileRegistry.groupDefaults)
            self.products = products
            self.medsFingerprint = medsFingerprint
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            guard let container = lhs.container, container === rhs.container else { return false }
            return lhs.today == rhs.today && lhs.boundaryHour == rhs.boundaryHour && lhs.revision == rhs.revision
                && lhs.outsideWrites == rhs.outsideWrites && lhs.products == rhs.products
                && lhs.medsFingerprint == rhs.medsFingerprint
        }
    }

    private static var lastReconciled: ReconcileStamp?

    /// A hash of every med field ``plan(from:today:products:)`` reads.
    private nonisolated static func medsFingerprint(_ items: [DailyDoseItem]) -> Int {
        var hasher = Hasher()
        for item in items {
            hasher.combine(item.persistentModelID)
            hasher.combine(item.substance)
            hasher.combine(item.substanceUID)
            hasher.combine(item.identityKey)
            hasher.combine(item.route)
            hasher.combine(item.isAsNeeded)
            hasher.combine(item.startDate)
            hasher.combine(item.frequency)
            hasher.combine(item.frequencyDays)
            hasher.combine(item.frequencyIntervalDays)
            hasher.combine(item.reminderTimesMinutes)
            hasher.combine(item.cutoffMinutes)
            hasher.combine(item.intervalHours)
            hasher.combine(item.shiftsFromLastDose)
        }
        return hasher.finalize()
    }

    /// Whether ``reconcile(in:now:)`` would write anything, decided on
    /// ``DatabaseActor`` over a fresh context, so the launch and foreground
    /// syncs skip the main-actor fetches and the save on an unchanged day.
    @DatabaseActor
    static func needsReconcile(container: ModelContainer, now: Date = .now) -> Bool {
        let context = ModelContext(container)
        let today = Calendar.current.journalDay(for: now)
        return !plan(from: context, today: today, products: MedSchedule.productMeds()).isEmpty
    }

    // MARK: - Snapshots

    /// The reconcile's inputs as values, so the same decision runs on the
    /// main context (to apply) and on ``DatabaseActor`` (to ask).
    nonisolated struct ItemSnapshot: Sendable {
        let substance: String
        let substanceUID: String?
        let route: RouteOfAdministration
        /// Sorted reminder times, or a single `nil` "anytime" slot.
        let slots: [Int?]
    }

    nonisolated struct OccurrenceSnapshot: Sendable, LiveOccurrence {
        let id: PersistentIdentifier
        let substance: String
        let substanceUID: String?
        let route: RouteOfAdministration
        let slotMinutes: Int?
        let state: RoutineOccurrence.State
        let satisfyingEntryID: UUID?
    }

    nonisolated struct EntrySnapshot: Sendable {
        let id: UUID
        let substance: String
        let substanceUID: String?
        let route: RouteOfAdministration
        let timestamp: Date
        /// ``DoseEntry/combinationName``: the product this dose was one component of.
        var combinationName: String?
        /// ``DoseEntry/timeZoneIdentifier``: the zone the dose was logged in.
        var timeZoneIdentifier: String?
        /// ``DoseEntry/medSlotMinutes``: the slot the dose was checked off for.
        var medSlotMinutes: Int?
    }

    /// What one reconcile has to write. Empty on an unchanged day.
    nonisolated struct Plan: Sendable {
        struct NewOccurrence: Sendable {
            let substance: String
            let substanceUID: String?
            let route: RouteOfAdministration
            let slotMinutes: Int?
            let state: RoutineOccurrence.State
            let satisfyingEntryID: UUID?
        }

        /// Past-day pendings that become `missed`.
        var expire: [PersistentIdentifier] = []
        var inserts: [NewOccurrence] = []
        /// Today's pendings whose (med × slot) is no longer due.
        var deletes: [PersistentIdentifier] = []
        /// Existing occurrences whose match outcome changed.
        var updates: [PersistentIdentifier: (state: RoutineOccurrence.State, satisfyingEntryID: UUID?)] = [:]
        /// Existing occurrences whose med now carries another identifier.
        var restamps: [PersistentIdentifier: String] = [:]
        /// ``medsFingerprint(_:)`` of the meds the plan was made from.
        var medsFingerprint = 0

        var isEmpty: Bool {
            expire.isEmpty && inserts.isEmpty && deletes.isEmpty && updates.isEmpty && restamps.isEmpty
        }
    }

    /// Read today's (and yesterday's existing) inputs from `context` and plan
    /// the reconcile. Yesterday's existing occurrences re-match against
    /// yesterday's entries so backfilling or removing a past dose clears or
    /// restores the Journal's missed-yesterday notice automatically.
    private nonisolated static func plan(
        from context: ModelContext, today: Date, products: [String: MedSchedule.ProductMed],
    ) -> Plan {
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86_400)

        let pendingRaw = RoutineOccurrence.State.pending.rawValue
        let expiredPredicate = #Predicate<RoutineOccurrence> { $0.dueDay < today && $0.stateRaw == pendingRaw }
        let expired = ((try? context.fetch(FetchDescriptor(predicate: expiredPredicate))) ?? []).map(\.persistentModelID)

        // A window wide enough for a dose logged in any zone covering yesterday
        // and today, narrowed per day by each entry's own journal day.
        let windowStart = calendar.doseFetchWindow(forJournalDay: yesterday, boundaryHour: boundaryHour).start
        let windowEnd = calendar.doseFetchWindow(forJournalDay: today, boundaryHour: boundaryHour).end
        let entryPredicate = #Predicate<DoseEntry> { $0.timestamp >= windowStart && $0.timestamp < windowEnd }
        let fetched = (try? context.fetch(FetchDescriptor(predicate: entryPredicate))) ?? []
        var todayDoses: [DoseEntry] = []
        var yesterdayDoses: [DoseEntry] = []
        for entry in fetched {
            switch entry.journalDay(in: calendar, boundaryHour: boundaryHour) {
            case today: todayDoses.append(entry)
            case yesterday: yesterdayDoses.append(entry)
            default: continue
            }
        }

        let allItems = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        let medsFingerprint = medsFingerprint(allItems)
        // The last dose of each med whose schedule counts from it: any dose for
        // every N hours, one before today for a shifting day interval.
        let historyItems = allItems.filter { !$0.isAsNeeded && AdherenceCalculator.MedHistory.readsHistory($0) }
        let matchers = historyItems.map { AdherenceCalculator.MedMatcher($0, products: products) }
        let lastDoses = AdherenceCalculator.newestDoses(
            in: context,
            accepting: zip(historyItems, matchers).map { item, matcher -> (DoseEntry) -> Bool in
                if let hours = item.intervalHours, hours > 0 {
                    return { matcher.matches($0) }
                }
                return { matcher.matches($0) && $0.journalDay(in: calendar, boundaryHour: boundaryHour) < today }
            },
        )
        var lastDoseByItem: [ObjectIdentifier: MedSchedule.LastDoseAnchor] = [:]
        var matcherByItem: [ObjectIdentifier: AdherenceCalculator.MedMatcher] = [:]
        for (index, item) in historyItems.enumerated() {
            matcherByItem[ObjectIdentifier(item)] = matchers[index]
            if let dose = lastDoses[index] {
                lastDoseByItem[ObjectIdentifier(item)] = MedSchedule.LastDoseAnchor(
                    timestamp: dose.timestamp, timeZoneIdentifier: dose.timeZoneIdentifier,
                )
            }
        }
        let todayNewestFirst = todayDoses.sorted { $0.timestamp > $1.timestamp }

        let items: [ItemSnapshot] = allItems.compactMap { item -> ItemSnapshot? in
            guard !item.isAsNeeded else { return nil }
            if let hours = item.intervalHours, hours > 0 {
                let startDay = calendar.startOfDay(for: item.startDate)
                guard today >= startDay else { return nil }
                if !item.shiftsFromLastDose, hours < 24 {
                    let anchor = item.reminderTimesMinutes.min {
                        Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                            < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
                    } ?? (8 * 60)
                    let slots = MedSchedule.hourlySlotMinutes(
                        intervalHours: hours, anchorMinutes: anchor, boundaryHour: boundaryHour,
                    )
                    return ItemSnapshot(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slots: slots.map(Optional.some),
                    )
                }
                let matcher = matcherByItem[ObjectIdentifier(item)] ?? AdherenceCalculator.MedMatcher(item, products: products)
                let todayMatched = todayNewestFirst.filter { matcher.matches($0) }
                let nowRef = calendar.journalDayStart(of: today, boundaryHour: boundaryHour)
                var slotMinutes: [Int?] = todayMatched.map {
                    $0.medSlotMinutes ?? MedSchedule.clockMinutes(of: $0.timestamp, calendar: calendar)
                }
                if let nextDue = MedSchedule.nextIntervalDueDate(
                    intervalHours: hours,
                    frequency: item.frequency,
                    intervalDays: item.frequencyIntervalDays,
                    shiftsFromLastDose: item.shiftsFromLastDose,
                    startDate: item.startDate,
                    reminderTimesMinutes: item.reminderTimesMinutes,
                    lastDose: lastDoseByItem[ObjectIdentifier(item)],
                    now: nowRef,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ), calendar.journalDay(for: nextDue, boundaryHour: boundaryHour) <= today {
                    let nextClock = MedSchedule.clockMinutes(of: nextDue, calendar: calendar)
                    if !slotMinutes.contains(nextClock) {
                        slotMinutes.append(nextClock)
                    }
                }
                guard !slotMinutes.isEmpty else { return nil }
                return ItemSnapshot(
                    substance: item.substance, substanceUID: item.substanceUID,
                    route: item.route, slots: slotMinutes,
                )
            }

            if item.usesShiftingInterval {
                guard MedSchedule.isShiftingDayDue(
                    frequency: item.frequency,
                    intervalDays: item.frequencyIntervalDays,
                    startDate: item.startDate,
                    lastDoseBeforeDay: lastDoseByItem[ObjectIdentifier(item)],
                    on: today,
                    includeOverdue: true,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ) else { return nil }
            } else {
                guard AdherenceCalculator.isDue(
                    startDate: item.startDate, frequency: item.frequency,
                    frequencyDays: item.frequencyDays, intervalDays: item.frequencyIntervalDays, on: today,
                ) else { return nil }
            }

            let times = item.hasDailyWindow ? [] : item.reminderTimesMinutes.sorted()
            return ItemSnapshot(
                substance: item.substance, substanceUID: item.substanceUID,
                route: item.route, slots: times.isEmpty ? [nil] : times,
            )
        }
        let occurrencePredicate = #Predicate<RoutineOccurrence> { $0.dueDay == today }
        let occurrences = ((try? context.fetch(FetchDescriptor(predicate: occurrencePredicate))) ?? []).map {
            OccurrenceSnapshot(
                id: $0.persistentModelID, substance: $0.substance, substanceUID: $0.substanceUID, route: $0.route,
                slotMinutes: $0.slotMinutes, state: $0.state, satisfyingEntryID: $0.satisfyingEntryID,
            )
        }
        let yesterdayPredicate = #Predicate<RoutineOccurrence> { $0.dueDay == yesterday }
        let yesterdayOccurrences = ((try? context.fetch(FetchDescriptor(predicate: yesterdayPredicate))) ?? []).map {
            OccurrenceSnapshot(
                id: $0.persistentModelID, substance: $0.substance, substanceUID: $0.substanceUID, route: $0.route,
                slotMinutes: $0.slotMinutes, state: $0.state, satisfyingEntryID: $0.satisfyingEntryID,
            )
        }
        func snapshot(_ entry: DoseEntry) -> EntrySnapshot {
            EntrySnapshot(
                id: entry.id, substance: entry.substance, substanceUID: entry.substanceUID, route: entry.route,
                timestamp: entry.timestamp, combinationName: entry.combinationName,
                timeZoneIdentifier: entry.timeZoneIdentifier, medSlotMinutes: entry.medSlotMinutes,
            )
        }
        let entries = todayDoses.map(snapshot)
        let yesterdayEntries = yesterdayDoses.map(snapshot)

        var result = plan(
            dueItems: items, occurrences: occurrences, expired: expired, entries: entries,
            products: products, calendar: calendar, boundaryHour: boundaryHour,
        )
        reconcilePastOccurrences(
            yesterdayOccurrences,
            entries: yesterdayEntries,
            products: products,
            calendar: calendar,
            boundaryHour: boundaryHour,
            into: &result,
        )
        result.medsFingerprint = medsFingerprint
        return result
    }

    /// Re-matches already-materialized occurrences for a closed day (such as
    /// yesterday) against that day's entries: backfilling a missed slot marks
    /// it `.logged`, deleting its dose restores `.missed`, and `.skipped`
    /// stays sticky.
    nonisolated static func reconcilePastOccurrences(
        _ occurrences: [OccurrenceSnapshot],
        entries: [EntrySnapshot],
        products: [String: MedSchedule.ProductMed] = [:],
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        into plan: inout Plan,
    ) {
        guard !occurrences.isEmpty else { return }
        let expiredSet = Set(plan.expire)
        var claimed = Set<Int>()
        var assignment: [Int: UUID] = [:]

        func open(_ index: Int, for entry: EntrySnapshot) -> Bool {
            occurrences[index].state != .skipped && !claimed.contains(index)
                && matches(entry: entry, occurrence: occurrences[index], products: products)
        }

        let byTime = entries.sorted { $0.timestamp < $1.timestamp }
        var unplaced: [EntrySnapshot] = []
        for entry in byTime {
            guard let slot = entry.medSlotMinutes,
                  let named = occurrences.indices.first(where: { occurrences[$0].slotMinutes == slot && open($0, for: entry) })
            else {
                unplaced.append(entry)
                continue
            }
            claimed.insert(named)
            assignment[named] = entry.id
        }
        for entry in unplaced {
            let entryMinutes = calendar.journalMinutes(
                for: entry.timestamp, loggedIn: entry.timeZoneIdentifier, boundaryHour: boundaryHour,
            )
            let best = occurrences.indices
                .filter { open($0, for: entry) }
                .min {
                    distance(entryMinutes, toSlotAt: occurrences[$0].slotMinutes, boundaryHour: boundaryHour)
                        < distance(entryMinutes, toSlotAt: occurrences[$1].slotMinutes, boundaryHour: boundaryHour)
                }
            guard let best else { continue }
            claimed.insert(best)
            assignment[best] = entry.id
        }

        for (index, occurrence) in occurrences.enumerated() where occurrence.state != .skipped {
            let target: (state: RoutineOccurrence.State, satisfyingEntryID: UUID?) = if let entryID = assignment[index] {
                (.logged, entryID)
            } else if occurrence.state == .logged, occurrence.satisfyingEntryID == nil {
                // Historical `.logged` rows with no linked entry survive untouched.
                (.logged, nil)
            } else {
                (.missed, nil)
            }
            let effectiveState: RoutineOccurrence.State = expiredSet.contains(occurrence.id) ? .missed : occurrence.state
            if effectiveState != target.state || occurrence.satisfyingEntryID != target.satisfyingEntryID {
                plan.updates[occurrence.id] = target
            }
        }
    }

    /// The pure reconcile: which occurrences to create, drop, expire, and
    /// which match outcomes changed. Matching runs as a batch
    /// over today's entries: identity (uid-first, else name) + route, one
    /// claim per entry. A dose checked off for a slot
    /// (``DoseEntry/medSlotMinutes``) claims that slot first, so an 8:00 dose
    /// recorded at 15:00 ticks 8:00 and leaves 20:00 open; every other dose
    /// then takes the nearest open slot, in timestamp order, measured on the
    /// journal-day clock it was logged by. Unclaimed occurrences revert to
    /// `pending`, which is the whole delete/edit reconciliation.
    nonisolated static func plan(
        dueItems: [ItemSnapshot],
        occurrences: [OccurrenceSnapshot],
        expired: [PersistentIdentifier],
        entries: [EntrySnapshot],
        products: [String: MedSchedule.ProductMed] = [:],
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> Plan {
        var plan = Plan()
        plan.expire = expired

        // Today's live set: the existing rows that still correspond to a due
        // slot (or are settled history), plus a row for every due slot without
        // one. Each live row is keyed by its position in `live`.
        struct Live: LiveOccurrence {
            let substance: String
            let substanceUID: String?
            let route: RouteOfAdministration
            let slotMinutes: Int?
            let state: RoutineOccurrence.State
            let existing: OccurrenceSnapshot?
        }
        var live: [Live] = []
        for occurrence in occurrences {
            let item = dueItems.first { item in
                item.slots.contains { corresponds(occurrence, to: item, slot: $0) }
            }
            if occurrence.state == .pending, item == nil {
                plan.deletes.append(occurrence.id)
            } else {
                // The card, Skip Today and the reminder scheduler find a
                // slot's occurrence by a key built from the med. A row made
                // while the med had no identifier takes the one it has now,
                // or a taken slot reads as due to all three.
                var substanceUID = occurrence.substanceUID
                if let itemUID = item?.substanceUID, !itemUID.isEmpty, itemUID != substanceUID {
                    plan.restamps[occurrence.id] = itemUID
                    substanceUID = itemUID
                }
                live.append(Live(
                    substance: occurrence.substance, substanceUID: substanceUID, route: occurrence.route,
                    slotMinutes: occurrence.slotMinutes, state: occurrence.state, existing: occurrence,
                ))
            }
        }
        for item in dueItems {
            for slot in item.slots where !live.contains(where: { corresponds($0, to: item, slot: slot) }) {
                live.append(Live(
                    substance: item.substance, substanceUID: item.substanceUID, route: item.route,
                    slotMinutes: slot, state: .pending, existing: nil,
                ))
            }
        }

        var claimed = Set<Int>()
        var assignment: [Int: UUID] = [:]
        func open(_ index: Int, for entry: EntrySnapshot) -> Bool {
            live[index].state != .skipped && !claimed.contains(index)
                && matches(entry: entry, occurrence: live[index], products: products)
        }
        let byTime = entries.sorted { $0.timestamp < $1.timestamp }
        var unplaced: [EntrySnapshot] = []
        for entry in byTime {
            guard let slot = entry.medSlotMinutes,
                  let named = live.indices.first(where: { live[$0].slotMinutes == slot && open($0, for: entry) })
            else {
                unplaced.append(entry)
                continue
            }
            claimed.insert(named)
            assignment[named] = entry.id
        }
        for entry in unplaced {
            let entryMinutes = calendar.journalMinutes(
                for: entry.timestamp, loggedIn: entry.timeZoneIdentifier, boundaryHour: boundaryHour,
            )
            let best = live.indices
                .filter { open($0, for: entry) }
                .min {
                    distance(entryMinutes, toSlotAt: live[$0].slotMinutes, boundaryHour: boundaryHour)
                        < distance(entryMinutes, toSlotAt: live[$1].slotMinutes, boundaryHour: boundaryHour)
                }
            guard let best else { continue }
            claimed.insert(best)
            assignment[best] = entry.id
        }

        for (index, row) in live.enumerated() {
            let outcome: (state: RoutineOccurrence.State, satisfyingEntryID: UUID?) = if row.state == .skipped {
                (.skipped, row.existing?.satisfyingEntryID)
            } else if let entryID = assignment[index] {
                (.logged, entryID)
            } else {
                (.pending, nil)
            }
            if let existing = row.existing {
                if existing.state != outcome.state || existing.satisfyingEntryID != outcome.satisfyingEntryID {
                    plan.updates[existing.id] = outcome
                }
            } else {
                plan.inserts.append(Plan.NewOccurrence(
                    substance: row.substance, substanceUID: row.substanceUID, route: row.route,
                    slotMinutes: row.slotMinutes, state: outcome.state, satisfyingEntryID: outcome.satisfyingEntryID,
                ))
            }
        }
        return plan
    }

    /// Write `plan` into `context` (no save).
    private static func apply(_ plan: Plan, in context: ModelContext, today: Date) {
        for id in plan.expire {
            if let occurrence = context.model(for: id) as? RoutineOccurrence {
                occurrence.state = .missed
            }
        }
        for id in plan.deletes {
            if let occurrence = context.model(for: id) as? RoutineOccurrence {
                context.delete(occurrence)
            }
        }
        for (id, outcome) in plan.updates {
            if let occurrence = context.model(for: id) as? RoutineOccurrence {
                occurrence.state = outcome.state
                occurrence.satisfyingEntryID = outcome.satisfyingEntryID
            }
        }
        for (id, substanceUID) in plan.restamps {
            if let occurrence = context.model(for: id) as? RoutineOccurrence {
                occurrence.substanceUID = substanceUID
            }
        }
        for new in plan.inserts {
            let occurrence = RoutineOccurrence(
                substance: new.substance,
                substanceUID: new.substanceUID,
                route: new.route,
                dueDay: today,
                slotMinutes: new.slotMinutes,
            )
            occurrence.state = new.state
            occurrence.satisfyingEntryID = new.satisfyingEntryID
            context.insert(occurrence)
        }
    }

    /// The stable key of one (med × slot): identity (uid when resolved, else
    /// lowercased name) + route + slot minutes. Shared by the reminder
    /// scheduler and the Skip Today action so both sides agree on which
    /// occurrence a notification is about.
    nonisolated static func slotKey(
        substance: String,
        substanceUID: String?,
        route: RouteOfAdministration,
        slotMinutes: Int?,
    ) -> String {
        let identity = (substanceUID?.isEmpty == false) ? substanceUID! : substance.lowercased()
        return "\(identity)|\(route.rawValue)|\(slotMinutes.map(String.init) ?? "any")"
    }

    static func slotKey(for occurrence: RoutineOccurrence) -> String {
        slotKey(
            substance: occurrence.substance,
            substanceUID: occurrence.substanceUID,
            route: occurrence.route,
            slotMinutes: occurrence.slotMinutes,
        )
    }

    /// The slot keys of the current journal day that need no reminder and no
    /// re-ask: `logged` or `skipped`. Assumes ``reconcile(in:)`` ran this pass.
    ///
    /// A key names the slot's firing *in the current journal day*
    /// (``Foundation/Calendar/date(ofSlot:inJournalDay:boundaryHour:)``): with
    /// a 4 AM start, a ticked 00:30 slot silences tonight's 00:30, and a ticked
    /// 8:00 read at 02:00 silences nothing still ahead. The scheduler places
    /// the firing; this only says which slots are done.
    static func satisfiedSlotKeys(in context: ModelContext, now: Date = .now) -> Set<String> {
        let today = Calendar.current.journalDay(for: now)
        return Set(
            todaysOccurrences(today, in: context)
                .filter { $0.state == .logged || $0.state == .skipped }
                .map(slotKey(for:)),
        )
    }

    /// The user's "stop asking about these today": every unlogged pending or
    /// missed occurrence whose slot key matches becomes `skipped` (sticky
    /// through later reconciles). Materializes today's due occurrences first if
    /// any requested key has no row yet. The caller resyncs reminders so the
    /// remaining follow-ups cancel.
    static func skipToday(slotKeys: Set<String>, in context: ModelContext, now: Date = .now) {
        guard !slotKeys.isEmpty else { return }
        let today = Calendar.current.journalDay(for: now)
        var todayRows = todaysOccurrences(today, in: context)
        let existingKeys = Set(todayRows.map(slotKey(for:)))
        if !slotKeys.isSubset(of: existingKeys) {
            reconcile(in: context, now: now)
            todayRows = todaysOccurrences(today, in: context)
        }
        var changed = false
        for occurrence in todayRows
            where (occurrence.state == .pending || occurrence.state == .missed)
            && slotKeys.contains(slotKey(for: occurrence)) {
            occurrence.state = .skipped
            changed = true
        }
        if changed {
            context.saveOrLog("skip routine today")
            DoseLogService.shared.changed()
        }
    }

    /// Reverses ``skipToday(slotKeys:in:now:)`` for today's skipped occurrences
    /// matching `slotKeys`, returning them to `pending`. The caller resyncs
    /// reminders (which re-runs reconciliation so any dose already logged today
    /// can reclaim the slot and re-arms remaining reminders).
    static func undoSkip(slotKeys: Set<String>, in context: ModelContext, now: Date = .now) {
        guard !slotKeys.isEmpty else { return }
        let today = Calendar.current.journalDay(for: now)
        var changed = false
        for occurrence in todaysOccurrences(today, in: context)
            where occurrence.state == .skipped && slotKeys.contains(slotKey(for: occurrence)) {
            occurrence.state = .pending
            occurrence.satisfyingEntryID = nil
            changed = true
        }
        if changed {
            context.saveOrLog("undo routine skip")
            DoseLogService.shared.changed()
        }
    }

    /// Points each occurrence a removed dose satisfied at the dose kept in its place, `kept[removed]`:
    /// what removing a duplicate owes the days it was counted on. Left for the caller's save.
    static func relinkSatisfyingEntries(_ kept: [UUID: UUID], in context: ModelContext) {
        guard !kept.isEmpty else { return }
        let occurrences = (try? context.fetch(FetchDescriptor<RoutineOccurrence>())) ?? []
        for occurrence in occurrences {
            guard let removed = occurrence.satisfyingEntryID, let replacement = kept[removed] else { continue }
            occurrence.satisfyingEntryID = replacement
        }
    }

    // MARK: - Joins

    /// Occurrence ↔ (med, slot) correspondence: identity + route + slot.
    private nonisolated static func corresponds(_ occurrence: some LiveOccurrence, to item: ItemSnapshot, slot: Int?) -> Bool {
        occurrence.slotMinutes == slot
            && occurrence.route == item.route
            && MedSchedule.identityMatches(
                keyA: occurrence.substanceUID, nameA: occurrence.substance,
                keyB: item.substanceUID, nameB: item.substance,
            )
    }

    /// Entry ↔ occurrence match: identity and route. Identity runs
    /// through ``MedSchedule/identityMatches(keyA:nameA:keyB:nameB:)``, the
    /// same join the quick-log chips and the adherence calendar use, so the
    /// checklist and the Log sheet agree on what has been taken today. An
    /// occurrence of a combination product is claimed by the product's lead
    /// component entry (``MedSchedule/productMatches(entryName:entryCombination:product:)``).
    private nonisolated static func matches(
        entry: EntrySnapshot, occurrence: some LiveOccurrence, products: [String: MedSchedule.ProductMed],
    ) -> Bool {
        if let product = products[occurrence.substance.lowercased()] {
            return MedSchedule.productMatches(
                entryName: entry.substance, entryCombination: entry.combinationName, product: product,
            )
        }
        return entry.route == occurrence.route
            && MedSchedule.identityMatches(
                keyA: entry.substanceUID, nameA: entry.substance,
                keyB: occurrence.substanceUID, nameB: occurrence.substance,
            )
    }

    /// How far a dose (on the journal-day scale) is from a slot. An anytime
    /// slot sorts after any timed slot.
    private nonisolated static func distance(_ minutes: Int, toSlotAt slotMinutes: Int?, boundaryHour: Int) -> Int {
        guard let slotMinutes else { return .max }
        return abs(minutes - Calendar.journalMinutes(ofSlot: slotMinutes, boundaryHour: boundaryHour))
    }

    private static func todaysOccurrences(_ today: Date, in context: ModelContext) -> [RoutineOccurrence] {
        let predicate = #Predicate<RoutineOccurrence> { $0.dueDay == today }
        return (try? context.fetch(FetchDescriptor(predicate: predicate))) ?? []
    }
}

/// The identity fields the matching joins read, shared by an existing
/// occurrence and one the plan is about to create.
nonisolated protocol LiveOccurrence {
    var substance: String { get }
    var substanceUID: String? { get }
    var route: RouteOfAdministration { get }
    var slotMinutes: Int? { get }
}
