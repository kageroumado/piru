import SwiftUI

// MARK: - Live Selected-Day Checklist Card

/// The selected day's live, checkable medication list directly beneath the
/// unified week/month picker. Uses the same visual grammar as ``MyMedsCard``:
/// primary meds first, quiet supplements folded into one row with 1-tap catch-up.
struct AdherenceDayChecklistCard: View {
    let snapshot: AdherenceDaySnapshot
    let calendar: Calendar
    @Binding var supplementsExpanded: Bool
    let onLogSlot: (AdherenceDaySlot, Date?) -> Void
    let onTapTakenSlot: (AdherenceDaySlot) -> Void
    let onTakeAllSupplements: ([AdherenceDaySlot]) -> Void
    let onOpenMed: (AdherenceDaySlot) -> Void
    let onOpenEntry: (UUID) -> Void

    private var isToday: Bool {
        calendar.isJournalDayToday(snapshot.day)
    }

    private var isYesterday: Bool {
        calendar.isJournalDayYesterday(snapshot.day)
    }

    private var dayTitle: String {
        let shortDate = snapshot.day.formatted(.dateTime.month(.abbreviated).day())
        if isToday {
            return String(localized: "Today · \(shortDate)")
        }
        if isYesterday {
            return String(localized: "Yesterday · \(shortDate)")
        }
        return snapshot.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    var body: some View {
        let slots = snapshot.slots
        let collapseQuiet = slots.count(where: \.med.isQuiet) >= 2
        let loudSlots = collapseQuiet ? slots.filter { !$0.med.isQuiet } : slots
        let quietSlots = collapseQuiet ? slots.filter(\.med.isQuiet) : []
        let nowMinutes = MyMedsCard.MedSlot.nowMinutes

        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(alignment: .firstTextBaseline) {
                Text(dayTitle)
                    .cardTitle()
                Spacer()
                if snapshot.totalCount > 0 {
                    Text("\(snapshot.takenCount)/\(snapshot.totalCount) taken")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }

            if snapshot.isPreStartOnly {
                Text("Before schedule start. Tapping a row logs it without marking earlier days missed.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.platformSecondarySystemFill, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.medium))
            }

            if slots.isEmpty {
                Text("No scheduled meds due on this day.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.vertical, Spacing.sm)
            } else {
                VStack(spacing: 0) {
                    ForEach(loudSlots) { slot in
                        slotRow(slot, indented: false, nowMinutes: nowMinutes)
                    }
                    if !quietSlots.isEmpty {
                        AdherenceSupplementsRow(
                            takenCount: quietSlots.count(where: \.taken),
                            total: quietSlots.count,
                            expanded: $supplementsExpanded,
                            onTakeAll: {
                                let remaining = quietSlots.filter { $0.state == .pending }
                                onTakeAllSupplements(remaining)
                            },
                        )
                        if supplementsExpanded {
                            ForEach(quietSlots) { slot in
                                slotRow(slot, indented: true, nowMinutes: nowMinutes)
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

    private func slotRow(_ slot: AdherenceDaySlot, indented: Bool, nowMinutes: Int) -> some View {
        let doseText = "\(slot.med.amount.doseFormatted) \(slot.med.unit.unitDisplay(for: slot.med.amount))"
        let subtitle = slot.slotCount > 1
            ? "\(doseText) · \(slot.slotIndex + 1)/\(slot.slotCount)"
            : doseText
        let scheduledTimeText = slot.slotMinutes.map(ClockTime.text)
        let loggedTimeText = slot.loggedTimestamp?.formatted(date: .omitted, time: .shortened)
        let slotDate = slot.slotMinutes.map { AdherenceCalculator.slotDate(minutes: $0, on: snapshot.day, calendar: calendar) }

        return AdherenceSlotRow(
            title: slot.med.displayName,
            subtitle: subtitle,
            scheduledTimeText: scheduledTimeText,
            loggedTimeText: loggedTimeText,
            slotState: slot.state,
            due: slot.isDueNow(isToday: isToday, nowMinutes: nowMinutes),
            asksWhenTaken: slot.isLate(isToday: isToday, nowMinutes: nowMinutes),
            indented: indented,
            entryID: slot.satisfyingEntryID,
            onLogDefault: { onLogSlot(slot, nil) },
            onLogAtSlotTime: slotDate.map { date in { onLogSlot(slot, date) } },
            onTapTaken: { onTapTakenSlot(slot) },
            onOpenMed: { onOpenMed(slot) },
            onOpenEntry: onOpenEntry,
        )
    }
}

// MARK: - Supplements Fold Row

private struct AdherenceSupplementsRow: View {
    let takenCount: Int
    let total: Int
    @Binding var expanded: Bool
    let onTakeAll: () -> Void

    var body: some View {
        HStack(spacing: Spacing.lg) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: Spacing.lg) {
                    progressCircle
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Supplements")
                            .font(.subheadline.weight(.medium))
                        Text("\(takenCount) of \(total) taken")
                            .captionSecondary()
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Supplements")
            .accessibilityValue("\(takenCount) of \(total) taken")
            .accessibilityHint(expanded ? Text("Collapses the list") : Text("Expands the list"))

            if takenCount < total {
                Button(action: onTakeAll) {
                    Text("Take All")
                        .capsuleChip(
                            text: SkinStore.shared.current.onAccent,
                            fill: Theme.accent,
                            size: .hero,
                        )
                }
                .buttonStyle(.plain)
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
    }

    private var progressCircle: some View {
        ZStack {
            if takenCount == total {
                MedSlotCheck(state: .taken, due: false)
            } else {
                Circle()
                    .stroke(Color.platformTertiarySystemFill, lineWidth: 2)
                Circle()
                    .trim(from: 0, to: total == 0 ? 0 : CGFloat(takenCount) / CGFloat(total))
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
    let asksWhenTaken: Bool
    let indented: Bool
    let entryID: UUID?
    let onLogDefault: () -> Void
    let onLogAtSlotTime: (() -> Void)?
    let onTapTaken: () -> Void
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
            .disabled(slotState == .skipped)
            .contextMenu {
                if taken, let entryID {
                    Button("Open Entry", systemImage: "doc.text") { onOpenEntry(entryID) }
                    Button("Remove Entry", systemImage: "trash", role: .destructive, action: onTapTaken)
                } else if !taken, slotState != .skipped, let onLogAtSlotTime, let scheduledTimeText {
                    Button("Taken at \(scheduledTimeText)", systemImage: "clock.arrow.circlepath", action: onLogAtSlotTime)
                }
            }
            .confirmationDialog(Text("When did you take \(title)?"), isPresented: $askingWhen, titleVisibility: .visible) {
                if let onLogAtSlotTime, let scheduledTimeText {
                    Button("Taken at \(scheduledTimeText)", action: onLogAtSlotTime)
                }
                Button("Just now", action: onLogDefault)
            }
            .accessibilityLabel(title)
            .accessibilityValue(accessibilityStateValue)
            .accessibilityInputLabels([Text("Check \(title)"), Text("Log \(title)")])
            .accessibilityHint(
                slotState == .skipped
                    ? Text("Skipped")
                    : taken ? Text("Options for this logged entry") : Text("Records this entry"),
            )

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
                    HStack(spacing: Spacing.lg) {
                        titleText
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        stateChip
                        trailingDetail
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(title) details"))
            .accessibilityInputLabels([Text(title), Text("\(title) details")])
            .accessibilityHint(Text("Opens this med"))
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
        } else if due, scheduledTimeText != nil {
            Text("due")
                .capsuleChip(text: Theme.accent, fill: Theme.accent)
        }
    }

    private var trailingDetail: some View {
        HStack(spacing: Spacing.xs) {
            Text(subtitle)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.secondaryLabel)
            if let displayedTimeText {
                Text("·")
                    .foregroundStyle(Theme.secondaryLabel)
                Text(displayedTimeText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(taken ? Color.successText : Theme.secondaryLabel)
            }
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
}

// MARK: - Non-Blocking Undo Toast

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
