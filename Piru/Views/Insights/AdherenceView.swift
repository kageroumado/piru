import SwiftData
import SwiftUI

struct AdherenceView: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList
    @Environment(\.profileDirectory) private var directory

    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }

    @Query(sort: \DailyDoseItem.sortOrder) private var dailyItems: [DailyDoseItem]
    @Query private var substanceColors: [SubstanceColor]
    /// Only skipped occurrences affect slot state on past or current days —
    /// filtering at the store keeps this query tiny regardless of history size.
    @Query(filter: #Predicate<RoutineOccurrence> { $0.stateRaw == "skipped" })
    private var skippedOccurrences: [RoutineOccurrence]

    @State private var model = AdherenceModel()
    @State private var slotPendingAction: AdherenceDaySlot?
    @State private var showInteractionSheet = false

    private var refreshKey: Int {
        var hasher = Hasher()
        hasher.combine(AdherenceModel.refreshToken(dailyItems: dailyItems, occurrences: skippedOccurrences))
        hasher.combine(model.selectedDay)
        hasher.combine(model.weekAnchor)
        hasher.combine(model.displayedMonth)
        return hasher.finalize()
    }

    private var allowsEditing: Bool {
        !directory.showsLinkedProfile
    }

    var body: some View {
        Group {
            if dailyItems.isEmpty {
                AdherenceEmptyState(showsAddButton: allowsEditing) {
                    navigator.push(.myMeds)
                }
            } else {
                adherenceContent
            }
        }
        .rebuildsEachJournalDay()
        .toolbar {
            if !dailyItems.isEmpty {
                ToolbarItem(placement: .platformTopBarTrailing) {
                    AdherenceSplitToolbarButton()
                }
            }
        }
        .onAppear { applyPendingDayIfNeeded() }
        .onChange(of: navigator.pendingAdherenceDay) { applyPendingDayIfNeeded() }
    }

    private var adherenceContent: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                AdherenceDatePickerCard(model: model)
                if let snapshot = model.selectedDaySnapshot {
                    AdherenceDayChecklistCard(
                        snapshot: snapshot,
                        calendar: model.calendar,
                        allowsEditing: allowsEditing,
                        supplementsExpanded: $model.supplementsExpanded,
                        onLogSlot: { slot, timestamp in
                            attemptLog(slots: [slot], on: snapshot.day, at: timestamp)
                        },
                        onTapTakenSlot: { slot in
                            slotPendingAction = slot
                        },
                        onRemoveTakenSlot: { slot in
                            removeLoggedEntry(for: slot)
                        },
                        onTakeAllSupplements: { slots in
                            attemptLog(slots: slots, on: snapshot.day, at: nil)
                        },
                        onOpenMed: { slot in
                            guard allowsEditing else { return }
                            navigator.openRecord(
                                .medDetail(identityKey: slot.med.identityKey, sortOrder: slot.med.sortOrder),
                                besideList: opensRecordsBesideList,
                            )
                        },
                        onOpenEntry: openEntry(id:),
                    )
                }
                AdherenceMonthCard(
                    taken: model.monthDosesTaken,
                    due: model.monthDosesDue,
                    monthName: model.displayedMonth.formatted(.dateTime.month(.wide)),
                )
                AdherenceRemindersLink()
                    .ownRecordsOnly()
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            AdherenceUndoToastHost(model: model, onUndo: undo(_:))
        }
        .skinBackdrop()
        .task(id: refreshKey) {
            await SubstanceStore.shared.ensureAllLoaded()
            model.recompute(entries: allEntries, dailyItems: dailyItems, occurrences: skippedOccurrences)
        }
        .sheet(isPresented: $showInteractionSheet) {
            InteractionWarningSheet(
                warnings: model.interactionWarnings,
                onProceed: {
                    showInteractionSheet = false
                    if let day = model.pendingDay {
                        log(slots: model.pendingSlots, on: day, at: model.pendingTimestamp)
                    } else {
                        model.clearPending()
                    }
                },
                onCancel: {
                    showInteractionSheet = false
                    model.clearPending()
                },
            )
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            slotActionTitle,
            isPresented: Binding(
                get: { slotPendingAction != nil },
                set: { if !$0 { slotPendingAction = nil } },
            ),
            titleVisibility: .visible,
        ) {
            if let slot = slotPendingAction {
                if let entryID = slot.satisfyingEntryID {
                    Button("Open Entry") {
                        slotPendingAction = nil
                        openEntry(id: entryID)
                    }
                }
                if allowsEditing {
                    Button("Remove Entry", role: .destructive) {
                        removeLoggedEntry(for: slot)
                        slotPendingAction = nil
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                slotPendingAction = nil
            }
        }
    }

    // MARK: - Actions

    private var slotActionTitle: Text {
        guard let slot = slotPendingAction else { return Text("") }
        if let loggedAt = slot.loggedTimestamp {
            let time = loggedAt.formatted(date: .omitted, time: .shortened)
            return Text("\(slot.med.displayName) · logged at \(time)")
        }
        return Text(slot.med.displayName)
    }

    private func applyPendingDayIfNeeded() {
        guard let pending = navigator.pendingAdherenceDay else { return }
        navigator.pendingAdherenceDay = nil
        model.selectDay(pending)
    }

    private func attemptLog(slots: [AdherenceDaySlot], on day: Date, at timestamp: Date?) {
        guard allowsEditing, !slots.isEmpty else { return }
        let cutoff = Date.now.addingTimeInterval(-72 * 3_600)
        let recent = allEntries.filter { $0.timestamp >= cutoff }
        if model.mayLog(slots: slots, on: day, at: timestamp, against: recent) {
            log(slots: slots, on: day, at: timestamp)
        } else {
            showInteractionSheet = true
        }
    }

    private func log(slots: [AdherenceDaySlot], on day: Date, at explicitTimestamp: Date?) {
        guard allowsEditing, !slots.isEmpty else { return }
        var batch: [(entry: DoseEntry, substance: Substance?)] = []
        var loggedSlots: [(slot: AdherenceDaySlot, timestamp: Date)] = []

        for slot in slots {
            guard let item = dailyItems.first(where: { $0.persistentModelID == slot.itemID && !$0.isDeleted }) else { continue }
            let stamp = explicitTimestamp
                ?? AdherenceModel.defaultTimestamp(for: slot, on: day, calendar: model.calendar)
            for entry in DoseEntry.medicationEntries(item, at: stamp, slotMinutes: slot.slotMinutes) {
                let matched = SubstanceLibrary.lookup(entry.substance).flatMap {
                    $0.name.lowercased() == entry.substance.lowercased() ? $0 : nil
                }
                batch.append((entry, matched))
            }
            loggedSlots.append((slot, stamp))
        }
        guard !batch.isEmpty else {
            model.clearPending()
            return
        }

        DoseLogService.shared.logBatch(batch, colors: Array(substanceColors), in: modelContext)
        if slots.contains(where: { $0.hasDailyWindow || $0.isShiftingInterval }) {
            DoseNotificationManager.syncMedReminders(in: modelContext)
        }
        PlatformHaptics.success()

        let createdIDs = batch.map(\.entry.id)
        let message = if loggedSlots.count == 1, let single = loggedSlots.first {
            String(localized: "Logged \(single.slot.med.displayName) at \(single.timestamp.formatted(date: .omitted, time: .shortened))")
        } else {
            String(localized: "Logged \(batch.count) doses")
        }
        model.undoNotice = AdherenceUndoNotice(id: UUID(), message: message, entryIDs: createdIDs)
        model.clearPending()
    }

    private func undo(_ notice: AdherenceUndoNotice) {
        model.undoNotice = nil
        let targetIDs = Set(notice.entryIDs)
        let matches = allEntries.filter { targetIDs.contains($0.id) }
        for entry in matches {
            SessionEditingService.shared.delete(entry, in: modelContext)
        }
    }

    private func removeLoggedEntry(for slot: AdherenceDaySlot) {
        guard allowsEditing else { return }
        if let entryID = slot.satisfyingEntryID,
           let entry = allEntries.first(where: { $0.id == entryID }) {
            deleteMatchingEntries(startingFrom: entry)
            return
        }
        guard let item = dailyItems.first(where: { $0.persistentModelID == slot.itemID && !$0.isDeleted }) else { return }
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let dayMatches = allEntries.filter {
            $0.journalDay(in: model.calendar, boundaryHour: boundaryHour) == model.selectedDay
                && AdherenceCalculator.entryMatches(entry: $0, item: item)
        }
        if let entry = dayMatches.max(by: { $0.timestamp < $1.timestamp }) {
            deleteMatchingEntries(startingFrom: entry)
        }
    }

    /// Removes `entry` (and sibling component rows logged together as one
    /// combination product at the same instant, if any).
    private func deleteMatchingEntries(startingFrom entry: DoseEntry) {
        if let combo = entry.combinationName {
            let siblings = allEntries.filter {
                $0.combinationName == combo && abs($0.timestamp.timeIntervalSince(entry.timestamp)) < 1
            }
            for sibling in siblings {
                SessionEditingService.shared.delete(sibling, in: modelContext)
            }
        } else {
            SessionEditingService.shared.delete(entry, in: modelContext)
        }
    }

    private func openEntry(id: UUID) {
        guard let entry = allEntries.first(where: { $0.id == id }) else { return }
        navigator.openRecord(.entry(timestamp: entry.timestamp, id: entry.id), besideList: opensRecordsBesideList)
    }
}

// MARK: - Toolbar AM/PM Split Toggle

/// Isolated `@AppStorage` owner so toggling AM/PM halves invalidates only the
/// toolbar button and calendar cells, not ``AdherenceView``.
private struct AdherenceSplitToolbarButton: View {
    @AppStorage(AdherenceCalculator.splitsDayKey) private var splitsDay = true

    var body: some View {
        Button {
            withAnimation(.snappy) { splitsDay.toggle() }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "circle.lefthalf.filled")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text("AM/PM")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xs)
            .background(
                splitsDay ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.clear),
                in: Capsule(),
            )
            .foregroundStyle(splitsDay ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondaryLabel))
        }
        .accessibilityLabel(Text("Split Days at Noon"))
        .accessibilityAddTraits(splitsDay ? [.isSelected] : [])
    }
}

// MARK: - Empty State

private struct AdherenceEmptyState: View {
    let showsAddButton: Bool
    let onAddMeds: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xxl) {
            ContentUnavailableView(
                "No Meds Yet",
                systemImage: "pills",
                description: Text("Adherence tracks how consistently you take your scheduled meds. Add a med to start tracking."),
            )
            if showsAddButton {
                Button(action: onAddMeds) {
                    Label("Add Your Meds", systemImage: "plus")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, Spacing.xxxl)
                }
                .skinButtonStyle(.prominent)
                .tint(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .skinBackdrop()
    }
}

// MARK: - Month Card

/// The month as a count, under the selected-day checklist.
///
/// No streak counter here, and no flame: a streak a single missed day resets to
/// zero is a scoreboard, and this screen is read by people for whom a scoreboard
/// is a shame vector rather than a nudge. The count only ever goes up.
private struct AdherenceMonthCard: View {
    let taken: Int
    let due: Int
    let monthName: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "calendar")
                .font(.piru(.title2))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            if due > 0 {
                Text("\(taken) of \(due) scheduled doses in \(monthName)")
                    .font(.piru(.body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            } else {
                Text("No scheduled doses in \(monthName)")
                    .font(.piru(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer()
        }
        .padding()
        .themeCard()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Reminders Link

private struct AdherenceRemindersLink: View {
    var body: some View {
        NavigationLink {
            NotificationSettingsView()
        } label: {
            HStack(spacing: Spacing.xl) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("Reminders")
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .themeCard()
        }
        .buttonStyle(.plain)
    }
}
