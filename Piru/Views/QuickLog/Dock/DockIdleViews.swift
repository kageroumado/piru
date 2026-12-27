import SwiftData
import SwiftUI

// MARK: - Shortcut Slots

/// The idle dock's leading area: the user's shortcut slots, in order. Empty
/// slots take no room. Lives in the accessory's overlay row (beside the "+")
/// because every slot is its own button over the full-width body button.
struct DockShortcutSlots: View {
    let currentTime: Date
    let compact: Bool
    let controlSide: CGFloat

    @State private var preferences = DockPreferences.shared
    @Environment(\.profileDirectory) private var directory
    @Query private var substanceColors: [SubstanceColor]

    var body: some View {
        let tints = Array(substanceColors).tintMap
        let shortcuts = preferences.shownShortcuts(linkedProfile: directory.showsLinkedProfile)
        HStack(spacing: 0) {
            ForEach(shortcuts.prefix(Self.visibleCount(of: shortcuts.count, compact: compact))) { shortcut in
                DockShortcutButton(
                    shortcut: shortcut,
                    compact: compact,
                    controlSide: controlSide,
                    tint: shortcut.favoriteSubstance.flatMap { tints[$0.lowercased()] },
                    sessionActive: sessionActive,
                )
            }
        }
    }

    /// Re-read per accessory minute-tick: "active" is a time-dependent read of
    /// the session manager, so the `currentTime` input keeps it fresh.
    private var sessionActive: Bool {
        _ = currentTime
        return ActiveSessionManager.shared.hasActiveSession
    }
}

extension DockShortcutSlots {
    /// How many slots show: all of them in the full bar; only the first when
    /// the tab bar is folded, where three slots would leave the label a few
    /// characters ("Vita…").
    static func visibleCount(of total: Int, compact: Bool) -> Int {
        compact ? min(total, 1) : total
    }

    /// The width the body content must leave free for the slots, so the center
    /// label lands on true center.
    static func reservedWidth(slots: Int, controlSide: CGFloat) -> CGFloat {
        CGFloat(slots) * controlSide
    }
}

/// One slot. Fixed kinds show their symbol; a favorite shows its substance's
/// color with its initial, the same identity the Log sheet's cards carry.
private struct DockShortcutButton: View {
    let shortcut: DockShortcut
    let compact: Bool
    let controlSide: CGFloat
    let tint: P3Color?
    let sessionActive: Bool

    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    /// A favorite's display name, resolved once the substance cache is warm
    /// (the accessory mounts before the launch prewarm lands).
    @State private var favoriteTitle: String?

    private var isEnabled: Bool {
        !shortcut.requiresActiveSession || sessionActive
    }

    var body: some View {
        Button(action: perform) {
            glyph
                .frame(width: controlSide, height: controlSide)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(Text(title))
        .task(id: shortcut) {
            guard let substance = shortcut.favoriteSubstance else { return }
            await SubstanceStore.shared.ensureAllLoaded()
            guard !Task.isCancelled else { return }
            favoriteTitle = CustomSubstanceStore.shared.displayName(for: substance)
        }
    }

    @ViewBuilder
    private var glyph: some View {
        if let substance = shortcut.favoriteSubstance {
            Text(substance.prefix(1).uppercased())
                .font((compact ? Font.caption2 : Font.caption).weight(.bold))
                .foregroundStyle(.white)
                .frame(width: compact ? 20 : 26, height: compact ? 20 : 26)
                .background(tint?.color ?? .gray, in: Circle())
        } else {
            Image(systemName: shortcut.systemImage)
                .font((compact ? Font.subheadline : Font.title3).weight(.medium))
                // Accent like the "+": a gray glyph beside a tinted one reads as disabled.
                .foregroundStyle(isEnabled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
        }
    }

    private var title: String {
        if let substance = shortcut.favoriteSubstance {
            return favoriteTitle ?? substance
        }
        return shortcut.fixedTitle.map { String(localized: $0) } ?? ""
    }

    private func perform() {
        shortcut.perform(navigator: navigator, modelContext: modelContext)
    }
}

extension DockShortcut {
    /// What a slot does when pressed — shared by the accessory's slot buttons
    /// and the macOS sidebar's shortcut rows.
    @MainActor
    func perform(navigator: AppNavigator, modelContext: ModelContext) {
        switch self {
        case .inventory:
            navigator.open(.tool(.inventory), home: .tools)
        case .interactions:
            navigator.open(.tool(.interactions), home: .tools)
        case .timeline:
            navigator.open(.timeline, home: .journal)
        case .myMeds:
            navigator.open(.myMeds, home: .journal)
        case .addNote, .addSummary:
            guard navigator.sheetStack.isEmpty else { return }
            navigator.presentNoteEditorOnCurrentSession(summary: self == .addSummary, in: modelContext)
        case let .favorite(substance):
            // Stages the substance at its reference dose; the user still commits.
            OnboardingTips.logDoseInvoked()
            guard navigator.sheetStack.isEmpty else { return }
            navigator.present(.quickLog(routine: nil, prefillSubstance: substance))
        }
    }
}

// MARK: - Center Label

/// The idle dock's center text: the first applicable label from the user's
/// list. Owns the context derivation (due meds, last dose, next med) and
/// reports the due count out for the "+" badge. Recomputes once per accessory
/// minute-tick, plus whenever the meds list changes or a dose commits.
struct DockLabelText: View {
    let currentTime: Date
    let compact: Bool
    @Binding var dueCount: Int

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DailyDoseItem.sortOrder) private var items: [DailyDoseItem]
    @State private var preferences = DockPreferences.shared
    @State private var context = DockLabelContext()

    var body: some View {
        label
            .task(id: recomputeKey) { await recompute() }
    }

    @ViewBuilder
    private var label: some View {
        let resolved = DockLabel.resolve(preferences.labels, in: context)
        if resolved == DockLabel.unavailable {
            // Nothing to say: a small neutral pill rather than a bare dash.
            Capsule()
                .fill(.secondary)
                .frame(width: 32, height: 5)
                .accessibilityHidden(true)
        } else {
            Text(verbatim: resolved)
                .font((compact ? Font.caption : Font.subheadline).weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var recomputeKey: String {
        "\(Int(currentTime.timeIntervalSinceReferenceDate / 60))|\(items.count)|\(DoseLogService.shared.shownRevision)"
    }

    /// Display names resolve through the substance batch cache, which is cold
    /// at launch — the accessory mounts before the prewarm lands, so wait for it.
    private func recompute() async {
        await SubstanceStore.shared.ensureAllLoaded()
        guard !Task.isCancelled else { return }
        context = DockLabelContext.derive(items: items, in: modelContext, now: currentTime)
        dueCount = context.dueMedNames.count
    }
}

extension DockLabelContext {
    /// Gathers the label inputs off today's doses (one indexed fetch) and the
    /// most recent dose (one limit-1 fetch). "Due" is the same derivation as
    /// the Log sheet's My Meds pills, so the dock and the sheet never disagree.
    @MainActor
    static func derive(items: [DailyDoseItem], in modelContext: ModelContext, now: Date) -> DockLabelContext {
        var context = DockLabelContext(now: now)
        context.lastDose = lastDose(in: modelContext)

        let scheduled = items.filter { !$0.isAsNeeded }
        guard !scheduled.isEmpty else { return context }

        // Today's journal day, each dose placed by the clock it was logged by.
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let windowStart = calendar.doseFetchWindow(forJournalDay: today, boundaryHour: boundaryHour).start
        let descriptor = FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= windowStart })
        let todays = ((try? modelContext.fetch(descriptor)) ?? [])
            .filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == today }

        context.dueMedNames = DueNowSlot.derive(items: items, todayEntries: todays, now: now)
            .map(\.item.displayName)
        context.nextMed = nextMed(items: scheduled, todayEntries: todays, now: now, calendar: calendar)
        return context
    }

    private static func lastDose(in modelContext: ModelContext) -> DockDoseRef? {
        var descriptor = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let entry = try? modelContext.fetch(descriptor).first else { return nil }
        return DockDoseRef(
            name: entry.productName ?? CustomSubstanceStore.shared.displayName(for: entry.substance),
            timestamp: entry.timestamp,
        )
    }

    /// The earliest untaken timed slot still ahead this journal day; failing
    /// that, the earliest slot of any med due the next one. Times are on the
    /// journal-day clock, so with a 4 AM start a 02:00 slot is tonight's last.
    private static func nextMed(items: [DailyDoseItem], todayEntries: [DoseEntry], now: Date, calendar: Calendar) -> DockMedRef? {
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let todayKey = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
        func journal(_ minutes: Int) -> Int {
            Calendar.journalMinutes(ofSlot: minutes, boundaryHour: boundaryHour)
        }
        var today: [(item: DailyDoseItem, minutes: Int)] = []
        for item in items where !item.isAsNeeded && AdherenceCalculator.isDue(item, on: todayKey, calendar: calendar) {
            let status = DueNowSlot.openSlots(of: item, todayEntries: todayEntries, calendar: calendar, boundaryHour: boundaryHour)
            if let cutoff = item.cutoffMinutes {
                if !status.hasDose,
                   case let .upcoming(opensAt) = MedSchedule.windowPhase(
                       windowStartMinutes: item.windowStartMinutes,
                       cutoffMinutes: cutoff,
                       nowMinutes: nowMinutes,
                       boundaryHour: boundaryHour,
                   ) {
                    today.append((item, opensAt))
                }
                continue
            }
            if let slot = status.open.first(where: { journal($0) > nowMinutes }) {
                today.append((item, slot))
            }
        }
        if let soonest = today.min(by: { journal($0.minutes) < journal($1.minutes) }) {
            let at = calendar.date(ofSlot: soonest.minutes, inJournalDay: todayKey, boundaryHour: boundaryHour)
            return DockMedRef(name: displayName(for: soonest.item), at: at)
        }

        let tomorrow = calendar.journalDay(after: todayKey)
        let first = items
            .filter { !$0.isAsNeeded && AdherenceCalculator.isDue($0, on: tomorrow) }
            .compactMap { item -> (item: DailyDoseItem, minutes: Int)? in
                if let cutoff = item.cutoffMinutes {
                    return (item, item.windowStartMinutes ?? cutoff)
                }
                return item.reminderTimesMinutes.min(by: { journal($0) < journal($1) }).map { (item: item, minutes: $0) }
            }
            .min { journal($0.minutes) < journal($1.minutes) }
        guard let first else { return nil }
        let at = calendar.date(ofSlot: first.minutes, inJournalDay: tomorrow, boundaryHour: boundaryHour)
        return DockMedRef(name: displayName(for: first.item), at: at)
    }

    private static func displayName(for item: DailyDoseItem) -> String {
        item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
    }
}

// MARK: - Due Badge

/// The meds-due count on the "+", the app-icon badge idiom: it says there is
/// something to do in the Log sheet, where the due pills are first on screen.
struct DockDueBadge: View {
    let count: Int
    /// Hides the badge from assistive tech when mounted on the accessory `+`
    /// button, which already announces the due-meds count on its own value.
    var isDecorative: Bool = true

    static func accessibilityText(for count: Int) -> String {
        SessionAccessoryInfo.medsDueText(count)
    }

    var body: some View {
        if count > 0 {
            Text(verbatim: "\(count)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 5)
                .frame(minWidth: 16, minHeight: 16)
                .background(Theme.accent, in: skinChipShape())
                .accessibilityLabel(Text(verbatim: Self.accessibilityText(for: count)))
                .accessibilityHidden(isDecorative)
        }
    }
}
