import SwiftUI

/// The collapsed "Supplements" group row: a fractional ring, the taken count,
/// a one-tap Take All, and the disclosure chevron.
struct MyMedsSupplementsRow: View {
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

            // The group's own menu, as on a single med's row: skipping the
            // whole group never depends on finding the long press.
            if pendingCount > 0 || skippedCount > 0 {
                Menu {
                    groupActions
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .minimumHitTarget()
                }
                .accessibilityLabel(Text("More actions"))
                .accessibilityIdentifier("mymeds.supplements.more")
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
        .contextMenu { groupActions }
    }

    /// What can be done with the whole group today, shared by the row's menu
    /// and its long press.
    @ViewBuilder
    private var groupActions: some View {
        if pendingCount > 0 {
            Button("Skip Today", systemImage: "minus.circle", action: onSkipToday)
        }
        if skippedCount > 0 {
            Button("Undo Skip", systemImage: "arrow.uturn.backward", action: onUndoSkip)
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
struct MyMedsSlotRow: View {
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
            .modifier(MyMedsSkipAction(state: slotState, onSkipToday: onSkipToday, onUndoSkip: onUndoSkip))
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
            .modifier(MyMedsSkipAction(state: slotState, onSkipToday: onSkipToday, onUndoSkip: onUndoSkip))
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
struct MyMedsSkipAction: ViewModifier {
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
