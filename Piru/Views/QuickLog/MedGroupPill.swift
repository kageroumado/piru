import SwiftUI

/// One My Meds pill: a time-of-day group (or a lone PRN med) that is a
/// *shortcut* — one tap stages the set still to take now
/// (``DailyCategoryGroup/toStage``, the eight-supplements use case),
/// skipping anything already staged; a tap on
/// a staged pill takes back exactly the doses it staged
/// (``DoseTrayModel/togglePill(_:meds:colorLookup:)``). Long-press to manage
/// meds.
///
/// Four faces on one uniform pill height matching `+ Add a Med`:
/// **Plain**: scheduled for later today, or unscheduled.
/// **Due**: a slot has opened — accent outline, inline slot time, and a plus
/// circle inviting a tap to stage.
/// **Staged**: currently in the tray, waiting to be recorded — richer tinted
/// fill, accent outline, and a tray badge (distinct from Done's checkmark).
/// **Done**: every slot is covered by a dose logged today. The green checkmark
/// is reserved exclusively for logged meds; the pill stays tappable for re-logs.
///
/// Value inputs only, so a staging change re-evaluates pills, not the list.
struct MedGroupPill: View {
    let group: DailyCategoryGroup
    /// Everything this pill staged is still in the tray, so a tap unstages.
    let allStaged: Bool
    let onTap: () -> Void

    @Environment(\.appNavigator) private var navigator

    private var done: Bool {
        group.remaining.isEmpty
    }

    private var count: Int {
        group.items.count
    }

    private var taken: Int {
        count - group.remaining.count
    }

    var body: some View {
        Button(action: onTap, label: { label })
            .buttonStyle(.plain)
            // Otherwise reads "Daily, middle dot, 2"; speak it as a clean
            // label + item count, with the due/logged state as a value.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(group.title)
            .accessibilityValue(accessibilityValue)
            .accessibilityHint(allStaged ? Text("Unstages this group’s meds") : Text("Stages this group’s meds"))
            .accessibilityAddTraits(.isButton)
            .contextMenu {
                Button {
                    navigator.present(.dailyDoseSettings)
                } label: {
                    Label("Manage Meds…", systemImage: "pencil")
                }
            }
    }

    private var label: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: leadingIcon)
                .imageScale(.small)
                .accessibilityHidden(true)
            titleLine
            if group.isDue {
                Text(verbatim: "·")
                    .opacity(0.55)
                    .accessibilityHidden(true)
                Text(dueText)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(secondaryForeground)
            }
            if allStaged {
                Image(systemName: "tray.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            } else if group.isDue {
                Image(systemName: "plus.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
        }
        .sectionLabel()
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(fill, in: skinChipShape())
        .overlay { outline }
        .foregroundStyle(foreground)
    }

    private var leadingIcon: String {
        if done, !allStaged { return "checkmark" }
        return group.icon
    }

    @ViewBuilder
    private var outline: some View {
        if allStaged || group.isDue {
            skinChipShape().stroke(Theme.accent, lineWidth: 1.5)
        }
    }

    /// A single-med pill is just the med's name — "· 1" is noise. A slot
    /// with several shows its count, and progress once any of them is taken
    /// ("· 1 of 2", "✓ Morning · 2 of 2"), so the check always has a visible
    /// subject.
    private var titleLine: some View {
        HStack(spacing: Spacing.sm) {
            Text(group.title)
            if count > 1 {
                Group {
                    if taken > 0 {
                        Text("· \(taken) of \(count)")
                    } else {
                        Text(verbatim: "· \(count)")
                    }
                }
                .opacity(0.75)
            }
        }
    }

    private var fill: Color {
        if allStaged { return Theme.accent.opacity(Theme.Opacity.tintActive) }
        if done { return Color.successAccent.opacity(Theme.Opacity.tint) }
        return Theme.accent.opacity(Theme.Opacity.tint)
    }

    private var foreground: Color {
        if allStaged { return Theme.accent }
        if done { return .successText }
        return Theme.accent
    }

    private var secondaryForeground: Color {
        allStaged ? Theme.accent : Theme.secondaryLabel
    }

    /// The due pill's second line: the slot that opened, or "Due now" for an
    /// anytime med (its own title may already be "Anytime").
    private var dueText: String {
        group.dueSlotMinutes.map(Self.timeText) ?? String(localized: "Due now")
    }

    private var accessibilityValue: Text {
        if allStaged { return Text("Staged") }
        if group.isDue {
            let due = group.dueSlotMinutes.map { String(localized: "Due at \(Self.timeText($0))") } ?? String(localized: "Due now")
            guard count > 1 else { return Text(due) }
            let items = String(inflecting: "^[\(count) item](inflect: true)")
            let value = "\(due), \(items)"
            return Text(value)
        }
        if done { return Text("^[\(count) item](inflect: true), all logged today") }
        if taken > 0 { return Text("\(taken) of \(count) logged today") }
        return Text("^[\(count) item](inflect: true)")
    }

    private static func timeText(_ minutes: Int) -> String {
        let date = Calendar.current.date(
            bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now,
        ) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
