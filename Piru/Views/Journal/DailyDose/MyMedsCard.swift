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

    // MARK: Slot derivation

    /// What today's occurrence row records for a slot.
    enum SlotState {
        case pending
        case taken
        case skipped
    }

    /// One checkable dose slot: a due med × one of its reminder times (or a
    /// single "anytime" slot). Earliest slots absorb today's matched doses
    /// first.
    ///
    /// Holds a ``DailyMedSnapshot`` and the med's row identity, never the
    /// `@Model`: the card keeps tapped slots across its interaction sheet, and
    /// logging re-resolves the live med from the card's `@Query` by
    /// ``itemID`` — a med deleted meanwhile is skipped instead of read.
    struct MedSlot: Identifiable {
        let med: DailyMedSnapshot
        let itemID: PersistentIdentifier
        let time: Int?
        let index: Int
        let state: SlotState
        /// The `DoseEntry.id` that ticked this slot, when it is taken — the
        /// dose an untick removes.
        var satisfyingEntryID: UUID?
        /// The ``RoutineOccurrenceService/slotKey(substance:substanceUID:route:slotMinutes:)``
        /// identifying this slot's occurrence for Skip Today / Undo Skip.
        var slotKey = ""
        /// Daily-window bounds when the med uses a cutoff window rather than fixed times.
        var windowStartMinutes: Int?
        var cutoffMinutes: Int?
        /// Exact due timestamp for an hourly/shifting-interval slot.
        var dueDate: Date?
        /// Whether logging this slot shifts subsequent due times from the logged timestamp.
        var isShiftingInterval = false

        /// How long after its time a slot stays plainly due. Past this, a tap
        /// asks whether the dose was taken at the slot's time or just now.
        static let lateAfterMinutes = 60

        var hasDailyWindow: Bool {
            cutoffMinutes != nil
        }

        var taken: Bool {
            state == .taken
        }

        var id: String {
            med.substance + String(med.sortOrder) + "#" + String(index)
        }

        var isDueNow: Bool {
            isDue(at: .now)
        }

        /// Pending, and more than ``lateAfterMinutes`` past its time.
        var isLate: Bool {
            isLate(at: Self.nowMinutes)
        }

        /// Exact instant check for `dueDate`-backed interval slots, falling back
        /// to `nowMinutes` for clock-based and window slots.
        func isDue(
            at now: Date,
            calendar: Calendar = .current,
            boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        ) -> Bool {
            guard state == .pending else { return false }
            if let dueDate {
                return dueDate <= now
            }
            let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
            return isDue(at: nowMinutes, boundaryHour: boundaryHour)
        }

        /// Pending and strictly past the daily window's cutoff time.
        var isWindowMissedNow: Bool {
            isWindowMissed(at: Self.nowMinutes)
        }

        /// Current phase of a daily-window slot at `nowMinutes`, or `nil` for fixed/anytime slots.
        func windowPhase(
            at nowMinutes: Int,
            boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        ) -> MedSchedule.DailyWindowPhase? {
            guard let cutoffMinutes else { return nil }
            return MedSchedule.windowPhase(
                windowStartMinutes: windowStartMinutes,
                cutoffMinutes: cutoffMinutes,
                nowMinutes: nowMinutes,
                boundaryHour: boundaryHour,
            )
        }

        /// ``isDueNow`` at `nowMinutes` on the journal-day clock.
        func isDue(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending else { return false }
            if let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) {
                if case .open = phase { return true }
                return false
            }
            guard let time else { return true }
            return Calendar.journalMinutes(ofSlot: time, boundaryHour: boundaryHour) <= nowMinutes
        }

        /// Whether this daily-window slot has passed its cutoff unlogged at `nowMinutes`.
        func isWindowMissed(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending, let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) else { return false }
            if case .missed = phase { return true }
            return false
        }

        /// Trailing status/time text for a daily-window slot at `nowMinutes`.
        func windowStatusText(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> String? {
            guard let cutoffMinutes else { return nil }
            if state == .pending, let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) {
                switch phase {
                case let .upcoming(opensAt):
                    return String(localized: "Window opens at \(ClockTime.text(opensAt))")
                case let .open(cutoff), let .missed(cutoff):
                    return String(localized: "Take by \(ClockTime.text(cutoff))")
                }
            }
            return String(localized: "Take by \(ClockTime.text(cutoffMinutes))")
        }

        /// ``isLate`` at `nowMinutes` on the journal-day clock. An anytime or
        /// daily-window slot is never late (daily-window meds stay 1-tap loggable).
        func isLate(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending, !hasDailyWindow, let time else { return false }
            return Calendar.journalMinutes(ofSlot: time, boundaryHour: boundaryHour) + Self.lateAfterMinutes < nowMinutes
        }

        /// Now, on the journal-day clock (minutes from the midnight that opens
        /// today's journal day; past 1440 after midnight).
        static var nowMinutes: Int {
            Calendar.current.journalMinutes(for: .now, loggedIn: nil)
        }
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
                        MyMedsFoldedRow(slots: slots.map { FoldedSlot(name: $0.med.displayName, state: $0.state, due: $0.isDueNow) }) {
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

            let lines = infoLines(slots: slots)
            if !lines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(lines, id: \.self) { line in
                        infoLine(line)
                    }
                }
                .headerFoldDetail()
            }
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
        return SlotRowView(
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
        return SupplementsRowView(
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

    private func displayName(for item: DailyDoseItem) -> String {
        item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
    }

    // MARK: Info lines

    /// The two-at-most facts under the rows, chosen by ``MyMedsInfo/select``.
    private func infoLines(slots: [MedSlot]) -> [MyMedsInfoLine] {
        // On the journal-day clock, like `MedSlot.nowMinutes`.
        let nowMinutes = MedSlot.nowMinutes
        let summaries = slots.map { slot -> MyMedsInfo.SlotSummary in
            if slot.hasDailyWindow {
                if slot.state == .pending, let phase = slot.windowPhase(at: nowMinutes) {
                    switch phase {
                    case let .upcoming(opensAt):
                        return MyMedsInfo.SlotSummary(
                            name: slot.med.displayName,
                            minutes: Calendar.journalMinutes(ofSlot: opensAt),
                            pending: true,
                        )
                    case .open:
                        return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: true)
                    case .missed:
                        return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: false)
                    }
                }
                return MyMedsInfo.SlotSummary(name: slot.med.displayName, minutes: nil, pending: false)
            }
            return MyMedsInfo.SlotSummary(
                name: slot.med.displayName,
                minutes: slot.time.map { Calendar.journalMinutes(ofSlot: $0) },
                pending: slot.state == .pending,
            )
        }
        let missed = yesterdayMissed.map { occurrence in
            let item = items.first { $0.substance.lowercased() == occurrence.substance.lowercased() }
            let name = item.map(displayName(for:)) ?? CustomSubstanceStore.shared.displayName(for: occurrence.substance)
            return (name: name, slotMinutes: occurrence.slotMinutes)
        }
        let missedLine = MyMedsInfo.missedYesterday(missed: missed, yesterday: Self.yesterdayStart)
        let missedDismissed: Bool = if case let .missedYesterday(notice)? = missedLine {
            info.isDismissed(notice.dayKey)
        } else {
            false
        }
        return MyMedsInfo.select(
            restock: info.restock,
            nextDue: MyMedsInfo.nextDue(slots: summaries, nowMinutes: MedSlot.nowMinutes),
            missed: missedLine,
            missedDismissed: missedDismissed,
        )
    }

    @ViewBuilder
    private func infoLine(_ line: MyMedsInfoLine) -> some View {
        switch line {
        case let .restock(name, daysLeft, itemID):
            RestockInfoLine(name: name, daysLeft: daysLeft) {
                navigator.present(.inventoryItemForm(id: itemID))
            }
        case let .nextDue(name, minutes):
            NextDueInfoLine(name: name, timeText: ClockTime.text(minutes % 1_440)) {
                navigator.openRecord(.myMeds, besideList: opensRecordsBesideList)
            }
        case let .missedYesterday(notice):
            MissedYesterdayInfoLine(
                notice: notice,
                onTap: { navigator.openAdherence(on: Self.yesterdayStart) },
                onDismiss: { withAnimation(.snappy) { info.dismiss(notice.dayKey) } },
            )
        }
    }
}

// MARK: - Header

/// The card's tappable header: the title and today's taken count while any
/// slot is still pending. No due hint here: a pending row and its "due" chip
/// already say it. Value inputs only, so a row logging elsewhere in the card
/// doesn't re-evaluate the header.
/// The card's surface. Pinned over the timeline it floats on what scrolls
/// under it, so it is Liquid Glass like the dose bubbles and the dock, tinted
/// with the card's color so the copy on it keeps its contrast; a glazed skin
/// keeps its rim. As a row of the day list it is the app's card.
private struct MyMedsSurface: ViewModifier {
    let floats: Bool

    func body(content: Content) -> some View {
        if floats {
            let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(Theme.cardCornerRadius)), isUniform: true)
            content
                .glassEffect(.regular.tint(Theme.cardBackground.opacity(Self.tint)), in: shape)
                .overlay {
                    if let glaze = SkinStore.shared.current.cardGlaze {
                        shape.stroke(LinearGradient(colors: glaze.rim, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                    }
                }
        } else {
            content.themeCard()
        }
    }

    private static let tint = 0.5
}

private struct MyMedsHeader: View {
    let takenCount: Int
    let activeTotal: Int
    let skippedCount: Int
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.headerFoldDetailOpacity) private var detailOpacity

    private var accessibilityProgressValue: String {
        if activeTotal == 0, skippedCount > 0 {
            return String(localized: "Skipped for today")
        }
        if skippedCount > 0 {
            return String(localized: "\(takenCount) of \(activeTotal) taken, \(skippedCount) skipped")
        }
        return String(localized: "\(takenCount) of \(activeTotal) taken")
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.lg) {
                // The count drops under the title at accessibility sizes,
                // where beside it both truncated.
                let titleLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                    : AnyLayout(HStackLayout(spacing: Spacing.md))
                titleLayout {
                    Text("My Meds")
                        .cardTitle()
                    // Plain caption text: the progress is a fact about today,
                    // and a filled chip here read as a control. A finished day
                    // says it with its checks.
                    if activeTotal == 0, skippedCount > 0 {
                        Text("Skipped")
                            .captionSecondary()
                            .headerFoldDetail()
                    } else if takenCount < activeTotal {
                        Text("\(takenCount)/\(activeTotal)")
                            .monospacedDigit()
                            .captionSecondary()
                            .headerFoldDetail()
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .infoLineTrailingSlot()
                    .headerFoldDetail()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("My Meds")
        .accessibilityValue(accessibilityProgressValue)
        .accessibilityIdentifier("mymeds.card.header")
        .accessibilityHint("Opens your meds")
        .accessibilityHidden(detailOpacity < 0.5)
    }
}

// MARK: - Folded row

/// What the folded row shows of one slot.
private struct FoldedSlot: Equatable {
    let name: String
    let state: MyMedsCard.SlotState
    let due: Bool
}

/// The card folded into one row over the scrolled timeline: the title, the
/// meds still to take today, and a check per slot. A tap unfolds the card,
/// where each slot can be checked off.
private struct MyMedsFoldedRow: View {
    let slots: [FoldedSlot]
    let onTap: () -> Void

    @Environment(\.headerFoldDetailOpacity) private var detailOpacity

    /// Beyond this many slots the checks give way to the taken count.
    private static let maxChecks = 6

    private var pendingNames: [String] {
        var seen = Set<String>()
        return slots.filter { $0.state == .pending }.map(\.name).filter { seen.insert($0).inserted }
    }

    private var takenCount: Int {
        slots.count { $0.state == .taken }
    }

    private var skippedCount: Int {
        slots.count { $0.state == .skipped }
    }

    private var activeTotal: Int {
        slots.count - skippedCount
    }

    private var accessibilityProgressValue: String {
        if activeTotal == 0, skippedCount > 0 {
            return String(localized: "Skipped for today")
        }
        if skippedCount > 0 {
            return String(localized: "\(takenCount) of \(activeTotal) taken, \(skippedCount) skipped")
        }
        return String(localized: "\(takenCount) of \(activeTotal) taken")
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.md) {
                Text("My Meds")
                    .cardTitle()
                    .layoutPriority(1)
                Text(pendingNames.formatted(.list(type: .and)))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .headerFoldDetail()
                Spacer(minLength: 0)
                checks
                    .headerFoldDetail()
            }
            // The full card's header row is as tall as its chevron slot; at
            // the same height the two titles lie on one another, so the fold
            // shows one title throughout.
            .frame(minHeight: IconSize.iconCompact)
            .padding(.vertical, Spacing.lg)
            .padding(.horizontal, Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("My Meds")
        .accessibilityValue(accessibilityProgressValue)
        .accessibilityIdentifier("mymeds.card.folded")
        .accessibilityHint("Shows today's meds")
        .accessibilityHidden(detailOpacity < 0.5)
    }

    @ViewBuilder
    private var checks: some View {
        if slots.count <= Self.maxChecks {
            HStack(spacing: Spacing.xs) {
                ForEach(slots.indices, id: \.self) { index in
                    MedSlotCheck(state: slots[index].state, due: slots[index].due)
                }
            }
            .fixedSize()
        } else if activeTotal == 0, skippedCount > 0 {
            Text("Skipped")
                .captionSecondary()
        } else {
            Text("\(takenCount)/\(activeTotal)")
                .monospacedDigit()
                .captionSecondary()
        }
    }
}

// MARK: - Row subviews

/// The collapsed "Supplements" group row: a fractional ring, the taken count,
/// a one-tap Take All, and the disclosure chevron.
private struct SupplementsRowView: View {
    let takenCount: Int
    let pendingCount: Int
    let skippedCount: Int
    let total: Int
    @Binding var expanded: Bool
    let onTakeAll: () -> Void
    let onSkipToday: () -> Void
    let onUndoSkip: () -> Void

    @Environment(\.headerFoldDetailOpacity) private var detailOpacity

    private var activeTotal: Int {
        max(0, total - skippedCount)
    }

    private var allSkipped: Bool {
        total > 0 && skippedCount == total
    }

    private var statusText: Text {
        if allSkipped {
            Text("Skipped")
        } else if skippedCount > 0 {
            Text("\(takenCount) of \(activeTotal) taken · \(skippedCount) skipped")
        } else {
            Text("\(takenCount) of \(total) taken")
        }
    }

    var body: some View {
        HStack(spacing: Spacing.lg) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: Spacing.lg) {
                    circle
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Supplements")
                            .font(.subheadline.weight(allSkipped ? .regular : .medium))
                            .foregroundStyle(allSkipped ? Theme.secondaryLabel : .primary)
                        statusText
                            .captionSecondary()
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Supplements")
            .accessibilityValue(statusText)
            .accessibilityIdentifier("mymeds.supplements")
            .accessibilityHint(expanded ? Text("Collapses the list") : Text("Expands the list"))
            .accessibilityAction(named: pendingCount > 0 ? "Skip Today" : "Undo Skip") {
                if pendingCount > 0 {
                    onSkipToday()
                } else if skippedCount > 0 {
                    onUndoSkip()
                }
            }
            .accessibilityHidden(detailOpacity < 0.5)

            if pendingCount > 0 {
                Button(action: onTakeAll) {
                    Text("Take All")
                        .font(.piruLabel(.caption, weight: .semibold))
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.sm)
                        .skinProminentFill(in: skinChipShape())
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mymeds.supplements.takeAll")
                .accessibilityHidden(detailOpacity < 0.5)
            }

            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.vertical, Spacing.xs)
        .opacity(allSkipped ? 0.6 : 1)
        .contextMenu {
            if pendingCount > 0 {
                Button("Skip Today", systemImage: "minus.circle", action: onSkipToday)
            }
            if skippedCount > 0 {
                Button("Undo Skip", systemImage: "arrow.uturn.backward", action: onUndoSkip)
            }
        }
    }

    private var circle: some View {
        ZStack {
            if allSkipped {
                MedSlotCheck(state: .skipped, due: false)
            } else if activeTotal > 0, takenCount >= activeTotal {
                MedSlotCheck(state: .taken, due: false)
            } else {
                Circle()
                    .stroke(Color.platformTertiarySystemFill, lineWidth: 2)
                Circle()
                    .trim(from: 0, to: activeTotal == 0 ? 0 : CGFloat(takenCount) / CGFloat(activeTotal))
                    .stroke(Color.successAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

/// One checklist row — value inputs only, so it invalidates independently of
/// the card (AGENTS.md decomposition rule: rows in a `ForEach` must not share
/// the parent's boundary).
private struct SlotRowView: View {
    let title: String
    let subtitle: String
    let timeText: String?
    let slotState: MyMedsCard.SlotState
    let due: Bool
    /// Pending daily-window slot strictly past its cutoff time.
    let windowMissed: Bool
    /// Whether a tap on the check asks when the dose was taken — the slot's
    /// time or just now — instead of logging straight away: a slot well past
    /// its time (``MyMedsCard/MedSlot/isLate``).
    let asksWhenTaken: Bool
    let indented: Bool
    let slotIdentifier: String
    let hasMultipleSlots: Bool
    /// Logs the slot at its own reminder time: offered once that time has
    /// passed, for a dose taken on time and checked off later.
    let onLogAtSlotTime: (() -> Void)?
    let onToggle: () -> Void
    let onSkipToday: () -> Void
    let onUndoSkip: () -> Void
    let onOpen: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.headerFoldDetailOpacity) private var detailOpacity
    @State private var askingWhen = false

    private var taken: Bool {
        slotState == .taken
    }

    private var checkAccessibilityLabel: String {
        if hasMultipleSlots, let timeText {
            return "\(title), \(timeText)"
        }
        return title
    }

    var body: some View {
        HStack(spacing: Spacing.lg) {
            Button {
                if asksWhenTaken, onLogAtSlotTime != nil {
                    askingWhen = true
                } else {
                    onToggle()
                }
            } label: {
                MedSlotCheck(state: slotState, due: due)
                    .minimumHitTarget()
            }
            .buttonStyle(.plain)
            .disabled(slotState == .skipped)
            // Either answer ticks this slot: the dose carries the slot it was
            // checked off for, whatever time it is stamped with.
            .confirmationDialog(Text("When did you take \(title)?"), isPresented: $askingWhen, titleVisibility: .visible) {
                if let onLogAtSlotTime, let timeText {
                    Button("Taken at \(timeText)", action: onLogAtSlotTime)
                }
                Button("Just now", action: onToggle)
            }
            .accessibilityLabel(checkAccessibilityLabel)
            .accessibilityValue(accessibilityStateValue)
            .accessibilityIdentifier(slotIdentifier)
            // "Tap <name>" belongs to the row that opens the med, whose visible
            // text is the name; the check gets its own spoken names.
            .accessibilityInputLabels([Text("Check \(title)"), Text("Log \(title)")])
            .accessibilityHint(slotState == .skipped ? Text("Skipped for today") : taken ? Text("Removes this entry") : Text("Records this entry"))
            .modifier(SkipAccessibilityAction(state: slotState, onSkipToday: onSkipToday, onUndoSkip: onUndoSkip))
            .accessibilityHidden(detailOpacity < 0.5)

            Button(action: onOpen) {
                // At accessibility sizes the name takes its own lines and the
                // amount and time wrap beneath it; on one line they truncated
                // to "1… · 8:…".
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        titleText
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                            stateChip
                            trailingDetail
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                } else {
                    HStack(spacing: Spacing.md) {
                        titleText
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: Spacing.sm) {
                            stateChip
                            trailingDetail
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                        }
                        .layoutPriority(1)
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasMultipleSlots && timeText != nil ? Text("\(title), \(timeText!) details") : Text("\(title) details"))
            .accessibilityIdentifier("\(slotIdentifier).details")
            .accessibilityInputLabels([Text(title), Text("\(title) details")])
            .accessibilityHint(Text("Opens this med"))
            .modifier(SkipAccessibilityAction(state: slotState, onSkipToday: onSkipToday, onUndoSkip: onUndoSkip))
            .accessibilityHidden(detailOpacity < 0.5)

            // The row's own menu: a visible control for what a long press
            // offers, so skipping a dose never depends on finding the gesture.
            Menu {
                slotActions
                Button("Edit Med", systemImage: "pencil", action: onOpen)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .minimumHitTarget()
            }
            .accessibilityLabel(Text("More actions"))
            .accessibilityIdentifier("\(slotIdentifier).more")
            .accessibilityHidden(detailOpacity < 0.5)
        }
        .padding(.vertical, Spacing.xs)
        .padding(.leading, indented ? Spacing.xxl : 0)
        .opacity(slotState == .skipped ? 0.6 : 1)
        .contextMenu { slotActions }
    }

    /// What can be done with this slot today, shared by the row's menu and
    /// its long press.
    @ViewBuilder
    private var slotActions: some View {
        switch slotState {
        case .pending:
            if let onLogAtSlotTime, let timeText {
                Button("Taken at \(timeText)", systemImage: "clock.arrow.circlepath", action: onLogAtSlotTime)
            }
            Button("Skip Today", systemImage: "minus.circle", action: onSkipToday)
        case .skipped:
            Button("Undo Skip", systemImage: "arrow.uturn.backward", action: onUndoSkip)
        case .taken:
            Button("Remove Entry", systemImage: "trash", role: .destructive, action: onToggle)
        }
    }

    private var dismissed: Bool {
        taken || slotState == .skipped
    }

    private var titleText: some View {
        Text(title)
            .font(.subheadline.weight(dismissed ? .regular : .medium))
            .foregroundStyle(dismissed ? Theme.secondaryLabel : .primary)
    }

    @ViewBuilder
    private var stateChip: some View {
        if slotState == .skipped {
            Text("Skipped")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize()
        } else if windowMissed {
            Text("Missed")
                .capsuleChip(text: Theme.secondaryLabel, fill: Theme.secondaryLabel)
                .fixedSize()
        } else if due, timeText != nil {
            Text("due")
                .capsuleChip(text: Theme.accent, fill: Theme.accent)
                .fixedSize()
        }
    }

    private var trailingDetail: some View {
        Text(timeText.map { "\(subtitle) · \($0)" } ?? subtitle)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.secondaryLabel)
    }

    private var accessibilityStateValue: Text {
        switch slotState {
        case .taken:
            Text("Taken")
        case .skipped:
            Text("Skipped")
        case .pending:
            if windowMissed {
                Text("Missed")
            } else {
                Text("Not taken yet")
            }
        }
    }
}

/// Exposes Skip Today / Undo Skip as a VoiceOver & automation custom action so
/// callers never depend on long-press coordinates.
private struct SkipAccessibilityAction: ViewModifier {
    let state: MyMedsCard.SlotState
    let onSkipToday: () -> Void
    let onUndoSkip: () -> Void

    func body(content: Content) -> some View {
        switch state {
        case .pending:
            content.accessibilityAction(named: "Skip Today", onSkipToday)
        case .skipped:
            content.accessibilityAction(named: "Undo Skip", onUndoSkip)
        case .taken:
            content
        }
    }
}
