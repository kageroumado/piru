import SwiftData
import SwiftUI

/// The Journal tab's "My Meds" card — the daily front door of the Meds
/// redesign: today's checklist at a
/// glance, tap a circle to log, quiet meds folded into one "Supplements"
/// row with a one-tap Take All. Hidden entirely while nothing is due today
/// (no meds at all, only PRN meds, or only off-cycle schedules) — so a
/// recreational-only journal never carries it.
struct MyMedsCard: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    @Query(sort: \DailyDoseItem.sortOrder) private var items: [DailyDoseItem]
    /// The last 72 hours of doses: what the interaction check reads, and the
    /// pool today's undo picks from — wide enough to hold the whole journal
    /// day, Day Starts At included, of a dose logged in any zone.
    @Query private var recentEntries: [DoseEntry]
    /// The Journal already holds the color query; one subscription serves both.
    let substanceColors: [SubstanceColor]
    /// Set where the card is pinned over the timeline: the card folds into one
    /// row as the timeline scrolls down and unfolds as it scrolls up.
    let fold: JournalHeaderFold?
    /// Yesterday's and today's occurrences — today's drive the slot states,
    /// yesterday's `missed` rows the missed-yesterday info line.
    @Query private var recentOccurrences: [RoutineOccurrence]

    @State private var supplementsExpanded = false
    @State private var showInteractionSheet = false
    @State private var entryPendingRemoval: DoseEntry?
    @State private var showingRemovalConfirmation = false

    /// The interaction warnings a tap has to clear — see ``MyMedsModel``.
    @State private var model = MyMedsModel()

    /// The info lines' fetched facts (supply projections) and the dismissed
    /// missed-day keys, refreshed off `body`.
    @State private var info = MyMedsInfoModel()

    init(substanceColors: [SubstanceColor], fold: JournalHeaderFold? = nil) {
        self.substanceColors = substanceColors
        self.fold = fold
        let yesterdayStart = Self.yesterdayStart
        let cutoff = Date.now.addingTimeInterval(-72 * 3_600)
        _recentEntries = Query(
            filter: #Predicate<DoseEntry> { $0.timestamp >= cutoff },
            sort: \DoseEntry.timestamp,
        )
        _recentOccurrences = Query(
            filter: #Predicate<RoutineOccurrence> { $0.dueDay >= yesterdayStart },
        )
    }

    /// "Today" is the journal day (Settings ▸ Journal ▸ Day Starts At): with a
    /// 4 AM start, the checklist at 01:00 is still the evening before's.
    private static var today: Date {
        Calendar.current.journalDay(for: .now)
    }

    /// Today's doses, each placed by the clock of the zone it was logged in.
    private var todayEntries: [DoseEntry] {
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: .now, boundaryHour: boundaryHour)
        return recentEntries.filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == today }
    }

    private static var yesterdayStart: Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: -1, to: today) ?? today
    }

    private var todayOccurrences: [RoutineOccurrence] {
        let today = Self.today
        return recentOccurrences.filter { $0.dueDay >= today }
    }

    /// Yesterday's slots that ended the day unlogged (`missed` is written by
    /// `RoutineOccurrenceService.reconcile`, never inferred here).
    private var yesterdayMissed: [RoutineOccurrence] {
        let today = Self.today
        return recentOccurrences.filter { $0.dueDay < today && $0.state == .missed }
    }

    // MARK: Body

    /// Rows render only once the substance batch cache is warm: each row
    /// resolves its display name through `CustomSubstanceStore` → the batch
    /// index, and on the Journal's cold first frame that built the whole batch
    /// synchronously on the main actor (caught by the DEBUG tripwire in
    /// `SubstanceStore.all`). Starts warm when the cache already is: the pinned
    /// header re-creates this card as the navigation bar collapses, and a card
    /// that waited for `.task` again would sit empty over the timeline.
    @State private var warmed = SubstanceStore.shared.isBatchCacheWarm

    var body: some View {
        Group {
            if warmed {
                card
            } else {
                // A real (zero-height) view, not `EmptyView` — `.task` on a
                // view that never appears never fires, and the gate would
                // deadlock closed.
                Color.clear.frame(height: 0)
            }
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            warmed = true
        }
    }

    @ViewBuilder
    private var card: some View {
        // The slot derivation rebuilds the occurrence index and walks every
        // item, so derive it once per body pass and hand slices down.
        let needsHistory = items.contains { !$0.isAsNeeded && ($0.usesShiftingInterval || $0.isHourlyInterval) }
        let historyEntries = needsHistory ? DoseLogEntries.shared.entries(in: modelContext) : []
        let slots = MyMedsModel.slots(items: items, occurrences: todayOccurrences, entries: historyEntries)
        if !slots.isEmpty {
            // The Supplements fold only pays for itself with 2+ quiet slots — a
            // single quiet med renders as a plain row rather than a one-item group.
            let collapseQuiet = slots.count(where: \.med.isQuiet) >= 2
            let loudSlots = collapseQuiet ? slots.filter { !$0.med.isQuiet } : slots
            let quietSlots = collapseQuiet ? slots.filter(\.med.isQuiet) : []
            Group {
                if let fold {
                    HeaderFoldStack(fold: fold) {
                        fullCard(slots: slots, loudSlots: loudSlots, quietSlots: quietSlots)
                    } folded: {
                        MyMedsFoldedRow(slots: slots.map { MyMedsFoldedSlot(name: $0.med.displayName, state: $0.state, due: $0.isDueNow) }) {
                            fold.unfold()
                        }
                    }
                } else {
                    fullCard(slots: slots, loudSlots: loudSlots, quietSlots: quietSlots)
                }
            }
            .modifier(MyMedsSurface(floats: fold != nil))
            // Keyed on the commit counter: an id-less `.task` re-fires on every
            // appearance, and a List recycles this row while scrolling, which
            // would rerun the supply fetches mid-scroll.
            .task(id: DoseLogService.shared.shownRevision) {
                info.refresh(items: items, in: modelContext)
            }
            .sheet(isPresented: $showInteractionSheet) {
                InteractionWarningSheet(
                    warnings: model.interactionWarnings,
                    onProceed: {
                        showInteractionSheet = false
                        log(slots: model.pendingSlots, at: model.pendingTimestamp)
                    },
                    onCancel: {
                        showInteractionSheet = false
                        model.clearPending()
                    },
                )
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                "Remove this entry?",
                isPresented: $showingRemovalConfirmation,
                titleVisibility: .visible,
            ) {
                Button("Remove Entry", role: .destructive) {
                    guard let entry = entryPendingRemoval else { return }
                    if let combo = entry.combinationName {
                        let siblings = todayEntries.filter {
                            $0.combinationName == combo && abs($0.timestamp.timeIntervalSince(entry.timestamp)) < 1
                        }
                        for sibling in siblings {
                            SessionEditingService.shared.delete(sibling, in: modelContext)
                        }
                    } else {
                        SessionEditingService.shared.delete(entry, in: modelContext)
                    }
                    entryPendingRemoval = nil
                }
                Button("Cancel", role: .cancel) {
                    entryPendingRemoval = nil
                }
            }
        }
    }

    private func fullCard(slots: [MedSlot], loudSlots: [MedSlot], quietSlots: [MedSlot]) -> some View {
        let slotCounts = Dictionary(grouping: slots, by: \.itemID).mapValues(\.count)
        return VStack(alignment: .leading, spacing: Spacing.lg) {
            header(slots: slots)

            VStack(spacing: 0) {
                ForEach(loudSlots) { slot in
                    slotRow(slot, indented: false, hasMultipleSlots: (slotCounts[slot.itemID] ?? 1) > 1)
                }
                if !quietSlots.isEmpty {
                    supplementsRow(quietSlots: quietSlots)
                    if supplementsExpanded {
                        ForEach(quietSlots) { slot in
                            slotRow(slot, indented: true, hasMultipleSlots: (slotCounts[slot.itemID] ?? 1) > 1)
                        }
                    }
                }
            }
            .headerFoldDetail()

            MyMedsInfoSection(
                slots: slots,
                items: items,
                yesterdayMissed: yesterdayMissed,
                yesterdayStart: Self.yesterdayStart,
                info: info,
            )
        }
        .padding(.vertical, Spacing.lg)
        .padding(.horizontal, Spacing.xxl)
    }

    private func header(slots: [MedSlot]) -> some View {
        let skippedCount = slots.count { $0.state == .skipped }
        return MyMedsHeader(
            takenCount: slots.count(where: \.taken),
            activeTotal: slots.count - skippedCount,
            skippedCount: skippedCount,
            onTap: { navigator.openRecord(.myMeds, besideList: opensRecordsBesideList) },
        )
    }

    // MARK: Rows

    /// One checklist row as its own invalidation boundary (value inputs
    /// only), so toggling `supplementsExpanded` or logging one slot doesn't
    /// re-evaluate every other row's body.
    private func slotRow(_ slot: MedSlot, indented: Bool, hasMultipleSlots: Bool) -> some View {
        let nowMinutes = MedSlot.nowMinutes
        let timeText = slot.hasDailyWindow
            ? slot.windowStatusText(at: nowMinutes)
            : slot.time.map(ClockTime.text)
        let slotTimeKey = slot.time.map(String.init) ?? (slot.cutoffMinutes.map { "w\($0)" } ?? "any")
        let slotIdentifier = "mymeds.slot.\(slot.med.identityKey).\(slotTimeKey).\(slot.index)"
        return MyMedsSlotRow(
            title: slot.med.displayName,
            subtitle: "\(slot.med.amount.doseFormatted) \(slot.med.unit.unitDisplay(for: slot.med.amount))",
            timeText: timeText,
            slotState: slot.state,
            due: slot.dueDate != nil ? slot.isDue(at: .now) : slot.isDue(at: nowMinutes),
            windowMissed: slot.isWindowMissed(at: nowMinutes),
            asksWhenTaken: slot.isLate(at: nowMinutes),
            indented: indented,
            slotIdentifier: slotIdentifier,
            hasMultipleSlots: hasMultipleSlots,
            onLogAtSlotTime: logAtSlotTime(slot),
            onToggle: {
                if slot.taken {
                    unlog(slot)
                } else {
                    attemptLog(slots: [slot])
                }
            },
            onSkipToday: { skipToday(slots: [slot]) },
            onUndoSkip: { undoSkip(slots: [slot]) },
            onOpen: {
                navigator.openRecord(.medDetail(identityKey: slot.med.identityKey, sortOrder: slot.med.sortOrder), besideList: opensRecordsBesideList)
            },
        )
    }

    private func supplementsRow(quietSlots: [MedSlot]) -> some View {
        let pending = quietSlots.filter { $0.state == .pending }
        let skipped = quietSlots.filter { $0.state == .skipped }
        return MyMedsSupplementsRow(
            takenCount: quietSlots.count(where: \.taken),
            pendingCount: pending.count,
            skippedCount: skipped.count,
            total: quietSlots.count,
            expanded: $supplementsExpanded,
            onTakeAll: { attemptLog(slots: pending) },
            onSkipToday: { skipToday(slots: pending) },
            onUndoSkip: { undoSkip(slots: skipped) },
        )
    }

    // MARK: Logging

    /// Logging a due slot at its own reminder time today, or `nil` for a slot
    /// with no time or one not yet due.
    private func logAtSlotTime(_ slot: MedSlot) -> (() -> Void)? {
        guard slot.isDueNow, let minutes = slot.time else { return nil }
        return { attemptLog(slots: [slot], at: AdherenceCalculator.slotDate(minutes: minutes, on: Self.today)) }
    }

    /// Log `slots` at `timestamp`, or now when it is `nil`.
    private func attemptLog(slots: [MedSlot], at timestamp: Date? = nil) {
        if model.mayLog(slots: slots, at: timestamp, against: recentEntries) {
            log(slots: slots, at: timestamp)
        } else {
            showInteractionSheet = true
        }
    }

    /// Build the tapped slot(s)' entries and exact-name library matches; the
    /// shared batch pipeline owns the rest (sessions, colors, Live Activity,
    /// commit, deferred bookkeeping).
    private func log(slots: [MedSlot], at timestamp: Date? = nil) {
        guard !slots.isEmpty else { return }
        let now = timestamp ?? .now
        var batch: [(entry: DoseEntry, substance: Substance?)] = []

        for slot in slots {
            guard let item = liveItem(for: slot) else { continue }
            // The slot rides on the dose, so the checklist ticks this slot
            // whenever it was taken (`DoseEntry.medSlotMinutes`). Combination
            // products (liquids, creams, compounded pills) expand to their
            // component entries just like Quick Log so inventory deducts cleanly.
            for entry in DoseEntry.medicationEntries(item, at: now, slotMinutes: slot.time) {
                let matched = SubstanceLibrary.lookup(entry.substance).flatMap {
                    $0.name.lowercased() == entry.substance.lowercased() ? $0 : nil
                }
                batch.append((entry, matched))
            }
        }
        guard !batch.isEmpty else {
            model.clearPending()
            return
        }

        // Meds pass no deferredBookkeeping: routine medications skip the
        // ramp-down notifications on purpose.
        DoseLogService.shared.logBatch(batch, colors: Array(substanceColors), in: modelContext)
        if slots.contains(where: { $0.hasDailyWindow || $0.isShiftingInterval }) {
            DoseNotificationManager.syncMedReminders(in: modelContext)
        }
        model.clearPending()
    }

    /// Ask before deleting the dose that ticked this slot (else today's most-
    /// recent one matching its med). The checklist remains unchanged until
    /// the user confirms removal.
    private func unlog(_ slot: MedSlot) {
        guard let item = liveItem(for: slot) else { return }
        let matching = todayEntries.filter { AdherenceCalculator.entryMatches(entry: $0, item: item) }
        guard let entry = matching.first(where: { $0.id == slot.satisfyingEntryID })
            ?? matching.max(by: { $0.timestamp < $1.timestamp })
        else { return }

        entryPendingRemoval = entry
        showingRemovalConfirmation = true
    }

    /// Marks `slots` skipped for today and reconciles pending reminders/alarms.
    private func skipToday(slots: [MedSlot]) {
        let keys = Set(slots.map(\.slotKey).filter { !$0.isEmpty })
        guard !keys.isEmpty else { return }
        RoutineOccurrenceService.skipToday(slotKeys: keys, in: modelContext)
        DoseNotificationManager.syncMedReminders(in: modelContext)
    }

    /// Clears today's skip on `slots` and reconciles occurrences and reminders.
    private func undoSkip(slots: [MedSlot]) {
        let keys = Set(slots.map(\.slotKey).filter { !$0.isEmpty })
        guard !keys.isEmpty else { return }
        RoutineOccurrenceService.undoSkip(slotKeys: keys, in: modelContext)
        DoseNotificationManager.syncMedReminders(in: modelContext)
    }

    // MARK: Helpers

    /// The slot's med as the store holds it now, or `nil` once it is deleted.
    private func liveItem(for slot: MedSlot) -> DailyDoseItem? {
        items.first { $0.persistentModelID == slot.itemID && !$0.isDeleted }
    }
}
