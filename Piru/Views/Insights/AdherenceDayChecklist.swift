import SwiftUI

// MARK: - Live Selected-Day Checklist Card

/// The selected day's live, checkable medication list directly beneath the
/// unified week/month picker. Uses the same visual grammar as ``MyMedsCard``:
/// primary meds first, quiet supplements folded into one row with 1-tap catch-up.
struct AdherenceDayChecklistCard: View {
    let snapshot: AdherenceDaySnapshot
    let calendar: Calendar
    let allowsEditing: Bool
    @Binding var supplementsExpanded: Bool
    let onLogSlot: (AdherenceDaySlot, Date?) -> Void
    let onTapTakenSlot: (AdherenceDaySlot) -> Void
    let onRemoveTakenSlot: (AdherenceDaySlot) -> Void
    let onTakeAllSupplements: ([AdherenceDaySlot]) -> Void
    let onOpenMed: (AdherenceDaySlot) -> Void
    let onOpenEntry: (UUID) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isToday: Bool {
        calendar.isJournalDayToday(snapshot.day)
    }

    /// "Today · Dec 27" while the word agrees with the date; between midnight
    /// and the day start, the weekday and date.
    private var dayTitle: String {
        let shortDate = snapshot.day.formatted(.dateTime.month(.abbreviated).day())
        switch calendar.relativeJournalDay(snapshot.day) {
        case .today: return String(localized: "Today · \(shortDate)")
        case .yesterday: return String(localized: "Yesterday · \(shortDate)")
        case .tomorrow, nil: return snapshot.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
    }

    var body: some View {
        if isToday {
            // Minute ticks keep `due` and `isLate` current while today stays open.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                cardBody(now: context.date, nowMinutes: calendar.journalMinutes(for: context.date, loggedIn: nil))
            }
        } else {
            cardBody(now: nil, nowMinutes: 0)
        }
    }

    private func cardBody(now: Date?, nowMinutes: Int) -> some View {
        let slots = snapshot.slots
        let collapseQuiet = slots.count(where: \.med.isQuiet) >= 2
        let loudSlots = collapseQuiet ? slots.filter { !$0.med.isQuiet } : slots
        let quietSlots = collapseQuiet ? slots.filter(\.med.isQuiet) : []

        return VStack(alignment: .leading, spacing: Spacing.lg) {
            header

            if snapshot.isPreStartOnly {
                Text("Before your schedule started. Tap a circle to log a dose for this day.")
                    .captionSecondary()
            }

            if slots.isEmpty {
                Text("No scheduled meds due on this day.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.vertical, Spacing.sm)
            } else {
                VStack(spacing: 0) {
                    ForEach(loudSlots) { slot in
                        slotRow(slot, indented: false, now: now, nowMinutes: nowMinutes)
                    }
                    if !quietSlots.isEmpty {
                        let pendingQuiet = quietSlots.filter { $0.state == .pending }
                        let skippedQuiet = quietSlots.filter { $0.state == .skipped }
                        AdherenceSupplementsRow(
                            takenCount: quietSlots.count(where: \.taken),
                            pendingCount: pendingQuiet.count,
                            skippedCount: skippedQuiet.count,
                            total: quietSlots.count,
                            allowsEditing: allowsEditing,
                            expanded: $supplementsExpanded,
                            onTakeAll: {
                                onTakeAllSupplements(pendingQuiet)
                            },
                        )
                        if supplementsExpanded {
                            ForEach(quietSlots) { slot in
                                slotRow(slot, indented: true, now: now, nowMinutes: nowMinutes)
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, Spacing.lg)
        .padding(.horizontal, Spacing.xxl)
        .themeCard()
    }

    @ViewBuilder
    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            Text(dayTitle)
                .cardTitle()
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer()
            }
            if snapshot.isPreStartOnly {
                if snapshot.takenCount > 0 {
                    Text("\(snapshot.takenCount) logged")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
            } else if snapshot.totalCount > 0 {
                let skippedCount = snapshot.slots.count { $0.state == .skipped }
                let activeTotal = max(0, snapshot.totalCount - skippedCount)
                if activeTotal == 0, skippedCount > 0 {
                    Text("Skipped")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("\(snapshot.takenCount)/\(activeTotal) taken")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
    }

    private func slotRow(_ slot: AdherenceDaySlot, indented: Bool, now: Date?, nowMinutes: Int) -> some View {
        let doseText = "\(slot.med.amount.doseFormatted) \(slot.med.unit.unitDisplay(for: slot.med.amount))"
        let subtitle = slot.slotCount > 1
            ? "\(doseText) · \(slot.slotIndex + 1)/\(slot.slotCount)"
            : doseText
        let scheduledTimeText = slot.hasDailyWindow
            ? slot.windowStatusText(isToday: isToday, nowMinutes: nowMinutes)
            : slot.slotMinutes.map(ClockTime.text)
        let loggedTimeText = slot.loggedTimestamp?.formatted(date: .omitted, time: .shortened)
        let due = slot.isDueNow(isToday: isToday, nowMinutes: nowMinutes, at: now)
        let windowMissed = slot.isWindowMissed(isToday: isToday, nowMinutes: nowMinutes)
        // Offer "Taken at <slot time>" only on Today once that slot's time has
        // passed — never for a future time later today or redundantly on past days.
        let slotDate: Date? = if isToday, due, let minutes = slot.slotMinutes {
            AdherenceCalculator.slotDate(minutes: minutes, on: snapshot.day, calendar: calendar)
        } else {
            nil
        }
        let slotTimeKey = slot.slotMinutes.map(String.init) ?? (slot.cutoffMinutes.map { "w\($0)" } ?? "any")
        let slotIdentifier = "adherence.slot.\(slot.med.identityKey).\(slotTimeKey).\(slot.slotIndex)"

        return AdherenceSlotRow(
            title: slot.med.displayName,
            subtitle: subtitle,
            scheduledTimeText: scheduledTimeText,
            loggedTimeText: loggedTimeText,
            slotState: slot.state,
            due: due,
            windowMissed: windowMissed,
            asksWhenTaken: slot.isLate(isToday: isToday, nowMinutes: nowMinutes),
            indented: indented,
            allowsEditing: allowsEditing,
            entryID: slot.satisfyingEntryID,
            slotIdentifier: slotIdentifier,
            hasMultipleSlots: slot.slotCount > 1,
            onLogDefault: { onLogSlot(slot, nil) },
            onLogAtSlotTime: slotDate.map { date in { onLogSlot(slot, date) } },
            onTapTaken: { onTapTakenSlot(slot) },
            onRemoveTaken: { onRemoveTakenSlot(slot) },
            onOpenMed: { onOpenMed(slot) },
            onOpenEntry: onOpenEntry,
        )
    }
}

// MARK: - Supplements Fold Row

private struct AdherenceSupplementsRow: View {
    let takenCount: Int
    let pendingCount: Int
    let skippedCount: Int
    let total: Int
    let allowsEditing: Bool
    @Binding var expanded: Bool
    let onTakeAll: () -> Void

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
                    progressCircle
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
            .accessibilityIdentifier("adherence.supplements")
            .accessibilityHint(expanded ? Text("Collapses the list") : Text("Expands the list"))

            if allowsEditing, pendingCount > 0 {
                Button(action: onTakeAll) {
                    Text("Take All")
                        .font(.piruLabel(.caption, weight: .semibold))
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.sm)
                        .skinProminentFill(in: skinChipShape())
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("adherence.supplements.takeAll")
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
    }

    private var progressCircle: some View {
        ZStack {
            if allSkipped {
                MedSlotCheck(state: .skipped, due: false)
            } else if activeTotal > 0, takenCount >= activeTotal {
                MedSlotCheck(state: .taken, due: false)
            } else {
                Circle()
                    .stroke(Theme.secondaryLabel.opacity(0.35), lineWidth: 2)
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

// MARK: - Single Slot Row

/// Narrow-input slot row so checking off one med does not re-evaluate siblings.
private struct AdherenceSlotRow: View {
    let title: String
    let subtitle: String
    let scheduledTimeText: String?
    let loggedTimeText: String?
    let slotState: MyMedsCard.SlotState
    let due: Bool
    let windowMissed: Bool
    let asksWhenTaken: Bool
    let indented: Bool
    let allowsEditing: Bool
    let entryID: UUID?
    let slotIdentifier: String
    let hasMultipleSlots: Bool
    let onLogDefault: () -> Void
    let onLogAtSlotTime: (() -> Void)?
    let onTapTaken: () -> Void
    let onRemoveTaken: () -> Void
    let onOpenMed: () -> Void
    let onOpenEntry: (UUID) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var askingWhen = false

    private var taken: Bool {
        slotState == .taken
    }

    private var dismissed: Bool {
        taken || slotState == .skipped
    }

    private var displayedTimeText: String? {
        taken ? (loggedTimeText ?? scheduledTimeText) : scheduledTimeText
    }

    var body: some View {
        HStack(spacing: Spacing.lg) {
            Button {
                if taken {
                    onTapTaken()
                } else if asksWhenTaken, onLogAtSlotTime != nil {
                    askingWhen = true
                } else {
                    onLogDefault()
                }
            } label: {
                MedSlotCheck(state: slotState, due: due)
                    .minimumHitTarget()
            }
            .buttonStyle(.plain)
            .disabled(!allowsEditing || slotState == .skipped)
            .contextMenu {
                if taken, let entryID {
                    Button("Open Entry", systemImage: "doc.text") { onOpenEntry(entryID) }
                    if allowsEditing {
                        Button("Remove Entry", systemImage: "trash", role: .destructive, action: onRemoveTaken)
                    }
                } else if allowsEditing, !taken, slotState != .skipped, let onLogAtSlotTime, let scheduledTimeText {
                    Button("Taken at \(scheduledTimeText)", systemImage: "clock.arrow.circlepath", action: onLogAtSlotTime)
                }
            }
            .confirmationDialog(Text("When did you take \(title)?"), isPresented: $askingWhen, titleVisibility: .visible) {
                if let onLogAtSlotTime, let scheduledTimeText {
                    Button("Taken at \(scheduledTimeText)", action: onLogAtSlotTime)
                }
                Button("Just now", action: onLogDefault)
            }
            .accessibilityLabel(hasMultipleSlots ? "\(title), \(displayedTimeText ?? "")" : title)
            .accessibilityValue(accessibilityStateValue)
            .accessibilityIdentifier(slotIdentifier)
            .accessibilityInputLabels([Text("Check \(title)"), Text("Log \(title)")])
            .accessibilityHint(accessibilityHintText)

            Button(action: onOpenMed) {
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
            .disabled(!allowsEditing)
            .accessibilityLabel(hasMultipleSlots ? Text("\(title), \(displayedTimeText ?? "") details") : Text("\(title) details"))
            .accessibilityIdentifier("\(slotIdentifier).details")
            .accessibilityInputLabels([Text(title), Text("\(title) details")])
            .accessibilityHint(allowsEditing ? Text("Opens this med") : Text(""))
        }
        .padding(.vertical, Spacing.xs)
        .padding(.leading, indented ? Spacing.xxl : 0)
        .opacity(slotState == .skipped ? 0.6 : 1)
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
        } else if due, scheduledTimeText != nil {
            Text("due")
                .capsuleChip(text: Theme.accent, fill: Theme.accent)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var trailingDetail: some View {
        if let displayedTimeText {
            if taken {
                HStack(spacing: Spacing.xs) {
                    Text(subtitle)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                    Middot()
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(displayedTimeText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Color.successText)
                }
            } else {
                Text("\(subtitle) · \(displayedTimeText)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }
        } else {
            Text(subtitle)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private var accessibilityStateValue: Text {
        switch slotState {
        case .taken:
            if let loggedTimeText {
                return Text("Taken at \(loggedTimeText)")
            }
            return Text("Taken")
        case .skipped: return Text("Skipped")
        case .pending: return Text("Not taken yet")
        }
    }

    private var accessibilityHintText: Text {
        if !allowsEditing || slotState == .skipped {
            return Text("")
        }
        return taken ? Text("Options for this logged entry") : Text("Records this entry")
    }
}

// MARK: - Non-Blocking Undo Toast

/// Isolated host observing only `model.undoNotice`, so its 4.5s auto-dismiss
/// never re-evaluates the calendar grid or checklist.
struct AdherenceUndoToastHost: View {
    let model: AdherenceModel
    let onUndo: (AdherenceUndoNotice) -> Void

    var body: some View {
        Group {
            if let notice = model.undoNotice {
                AdherenceUndoToast(message: notice.message) {
                    onUndo(notice)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.undoNotice?.id)
        .task(id: model.undoNotice?.id) {
            guard let currentID = model.undoNotice?.id else { return }
            try? await Task.sleep(for: .seconds(4.5))
            if model.undoNotice?.id == currentID {
                model.undoNotice = nil
            }
        }
    }
}

/// Brief confirmation bar after a 1-tap check-off with one-tap Undo. Hosted in
/// `.safeAreaInset(edge: .bottom)` so it never overlaps scroll content.
struct AdherenceUndoToast: View {
    let message: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: Spacing.lg) {
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: Spacing.sm)
            Button(action: onUndo) {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .minimumHitTarget()
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.md)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .padding(.horizontal)
        .padding(.bottom, Spacing.sm)
    }
}
