import Charts
import SwiftData
import SwiftUI

// MARK: - Model

@Observable
@MainActor
final class InsightsModel {
    struct AdherenceSummary {
        /// Scheduled doses taken so far this month, and how many were due.
        let taken: Int
        let due: Int
        let hasData: Bool
    }

    /// The Usage card's window: the range the Usage screen opens on, counted
    /// by the screen's own rule, one bar per day of it.
    static let usageRange = UsageTimeRange.opening

    private(set) var adherence: AdherenceSummary?
    /// The Usage card's count, or `nil` while the journal holds no entry at all.
    private(set) var usage: UsageWindowCount?
    private(set) var active: [ActiveSubstance] = []
    private(set) var monthCells: [DayAdherence?] = []
    /// Whether the log holds an injectable hormone, which the Hormone Levels
    /// card waits on.
    private(set) var hasInjectableHormone = false

    private var calendar: Calendar { .current }

    /// The change token the published values were computed from. The view's
    /// `.task(id:)` also fires on re-appearance with the id unchanged; the
    /// whole-log recompute below is main-actor work, so it runs only when
    /// something it reads has changed.
    @ObservationIgnored private var computedToken: Int?
    /// When ``active`` was last computed; it decays with the clock, so it is
    /// refreshed on re-appearance once it is a minute old even when the log
    /// has not changed.
    @ObservationIgnored private var activeComputedAt: Date = .distantPast
    private static let activeStaleAfter: TimeInterval = 60
    /// The dose-log revision ``hasInjectableHormone`` was read at. The view's
    /// task fires on re-appearance too, and the answer moves only with the log.
    @ObservationIgnored private var hormoneRevision: Int?

    /// Scans `entries`, the whole log, for an injectable hormone, once per
    /// dose-log revision.
    func refreshHasInjectableHormone(entries: [DoseEntry]) {
        let revision = DoseLogService.shared.shownRevision
        guard hormoneRevision != revision else { return }
        hormoneRevision = revision
        let found = HormoneLevelsLog.hasInjectableHormone(in: entries)
        if found != hasInjectableHormone { hasInjectableHormone = found }
    }

    func changeToken(
        substanceColors: [SubstanceColor],
        dailyItems: [DailyDoseItem],
        leavingOut leftOut: Set<SubstanceCategory>,
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(AdherenceModel.refreshToken(dailyItems: dailyItems))
        for color in substanceColors {
            hasher.combine(color.substance)
            hasher.combine(color.tint)
        }
        hasher.combine(leftOut)
        return hasher.finalize()
    }

    /// `leftOut` is the classes the Usage card counts nowhere, as the Usage
    /// screen does. The other cards read every dose.
    func recompute(
        entries: [DoseEntry],
        dailyItems: [DailyDoseItem],
        substanceColors: [SubstanceColor],
        leavingOut leftOut: Set<SubstanceCategory>,
    ) async {
        let token = changeToken(substanceColors: substanceColors, dailyItems: dailyItems, leavingOut: leftOut)
        if computedToken == token {
            // The In Your Body card decays with the clock even when nothing was
            // logged, so it alone is refreshed once it has gone stale.
            if Date.now.timeIntervalSince(activeComputedAt) > Self.activeStaleAfter {
                active = ActiveSubstanceCalculator.compute(from: entries, colorMap: substanceColors.colorMap)
                activeComputedAt = .now
            }
            return
        }
        await SubstanceStore.loaded()
        let cal = calendar
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let cells = computeMonthCells(
            cal: cal, entries: entries, dailyItems: dailyItems, boundaryHour: boundaryHour,
            scheduleOpens: AdherenceCalculator.scheduleOpens(for: dailyItems, entries: entries, boundaryHour: boundaryHour),
        )
        monthCells = cells
        adherence = Self.monthAdherence(fromCells: cells)
        active = ActiveSubstanceCalculator.compute(from: entries, colorMap: substanceColors.colorMap)
        activeComputedAt = .now
        usage = entries.isEmpty ? nil : UsageAnalytics.windowCount(
            JournalVisibility.visible(entries, hiding: leftOut).map(\.timestamp),
            range: Self.usageRange, now: .now, calendar: cal, boundaryHour: boundaryHour,
            journalStart: entries.map(\.timestamp).min(),
        )
        computedToken = token
    }

    /// How far before a month's first midnight a dose of that month can lie. A
    /// dose's journal day is a date on the clock of the zone it was logged in,
    /// and no two zones' clocks are more than 26 hours apart.
    private static let zoneSpread: TimeInterval = 2 * 86_400

    private func computeMonthCells(
        cal: Calendar, entries: [DoseEntry], dailyItems: [DailyDoseItem], boundaryHour: Int,
        scheduleOpens: [ObjectIdentifier: Date],
    ) -> [DayAdherence?] {
        guard !dailyItems.isEmpty,
              let start = cal.date(from: cal.dateComponents([.year, .month], from: cal.journalDay(for: .now))),
              let range = cal.range(of: .day, in: .month, for: start) else { return [] }

        // Journal days, each dose on the clock of the zone it was logged in. Only
        // the doses that can fall in this month are placed on one: the day costs a
        // calendar computation per dose, and the cells read this month alone.
        let earliest = start.addingTimeInterval(-Self.zoneSpread)
        var entriesByDay: [Date: [DoseEntry]] = [:]
        for entry in entries where entry.timestamp >= earliest {
            entriesByDay[entry.journalDay(in: cal, boundaryHour: boundaryHour), default: []].append(entry)
        }

        // The interval schedules count from a med's last dose, which can be
        // older than the month: the history reads the whole journal, once.
        let history = AdherenceCalculator.MedHistory(
            items: dailyItems, entries: entries, calendar: cal, boundaryHour: boundaryHour,
        )
        let firstWeekday = cal.component(.weekday, from: start) - cal.firstWeekday
        let leadingBlanks = (firstWeekday + 7) % 7
        var cells: [DayAdherence?] = Array(repeating: nil, count: leadingBlanks)
        for dayOffset in range {
            guard let date = cal.date(byAdding: .day, value: dayOffset - 1, to: start) else { continue }
            let dayStart = cal.startOfDay(for: date)
            cells.append(AdherenceCalculator.adherence(
                for: dayStart, entries: entriesByDay[dayStart] ?? [], dailyItems: dailyItems,
                calendar: cal, boundaryHour: boundaryHour, scheduleOpens: scheduleOpens, medHistory: history,
            ))
        }
        return cells
    }

    /// The month summary read off the calendar cells — the same per-day
    /// adherence the mini calendar draws, computed once for both.
    private static func monthAdherence(fromCells cells: [DayAdherence?]) -> AdherenceSummary {
        let month = cells.compactMap(\.self)
        guard !month.isEmpty else {
            return AdherenceSummary(taken: 0, due: 0, hasData: false)
        }
        let today = Calendar.current.journalDay(for: .now)
        let actionable = month.filter { $0.status != .noData && $0.date <= today }
        let due = actionable.reduce(0) { $0 + $1.totalCount }
        let taken = actionable.reduce(0) { $0 + $1.takenCount }

        return AdherenceSummary(taken: taken, due: due, hasData: due > 0)
    }
}

// MARK: - View

/// Insights overview — Apple Health–style large cards that surface each
/// insight's headline graph (or calendar) inline, tapping through to the full
/// detail screen.
struct InsightsView: View {
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query(sort: \DailyDoseItem.sortOrder) private var dailyItems: [DailyDoseItem]
    @Query private var substanceColors: [SubstanceColor]
    /// Any note carrying a "did it work?" answer. The card appears once there
    /// is something for it to read; nobody who never rates a dose sees it.
    @Query(filter: #Predicate<SessionNote> { $0.worked != nil }) private var ratedNotes: [SessionNote]
    /// Settings ▸ Journal ▸ Hide Meds & Other Classes, which the Usage card
    /// follows as the Usage screen does. On the view, as in the Journal, so
    /// Android observes it.
    @AppStorage(.journalHidesMeds) private var hidesMeds

    private var leftOutOfUsage: Set<SubstanceCategory> {
        JournalVisibility.leftOutOfUsage(hidingMeds: hidesMeds)
    }

    @State private var model = InsightsModel()

    private let calendarColumns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)
    /// Top-aligned, so a card whose title wraps at a large text size never
    /// shifts its neighbor down the row.
    private let compactColumns = [
        GridItem(.flexible(), spacing: Spacing.xl, alignment: .top),
        GridItem(.flexible(), spacing: Spacing.xl, alignment: .top),
    ]

    private var hasRatedNotes: Bool {
        !ratedNotes.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                usageCard
                    .accessibilityIdentifier("insights.usage")
                adherenceCard
                    .accessibilityIdentifier("insights.adherence")
                if model.hasInjectableHormone {
                    HormoneLevelsInsightCard()
                        .accessibilityIdentifier("insights.hormoneLevels")
                }
                inYourBodyCard
                    .accessibilityIdentifier("insights.inYourBody")
                #if !os(Android)
                    largeCard(
                        icon: "chart.line.uptrend.xyaxis",
                        tint: .orange,
                        title: "7-Day Effects",
                        route: .insight(.effectInsights),
                        showsProMark: !EffectInsightsEntitlement.isUnlocked(.multiDayEffects),
                    ) {
                        Text("Rolling Mood, Focus, Body, and Sleep Horizon across the week")
                            .captionSecondary()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("insights.7DayEffects")
                #endif
                InsightsToleranceCard()
                    .accessibilityIdentifier("insights.tolerance")
                largeCard(icon: "chart.xyaxis.line", tint: .pink, title: "Receptor Load", route: .insight(.receptorLoad)) {
                    Text("Modeled load on each receptor mechanism over time")
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("insights.receptorLoad")

                LazyVGrid(columns: compactColumns, spacing: Spacing.xl) {
                    #if !os(Android)
                        CompactRouteCard(
                            icon: "chart.dots.scatter",
                            tint: .teal,
                            title: Text("What Changed?"),
                            subtitle: Text("Compare your weeks"),
                            route: .diaryReview,
                        )
                        .accessibilityIdentifier("insights.whatChanged")
                        CompactRouteCard(
                            icon: "stethoscope",
                            tint: .blue,
                            title: Text("Next Appointment"),
                            subtitle: Text("Questions, and one page to bring"),
                            route: .appointment,
                        )
                        .accessibilityIdentifier("insights.nextAppointment")
                    #endif
                    CompactRouteCard(
                        icon: "list.clipboard",
                        tint: .brown,
                        title: Text("Patterns"),
                        subtitle: Text("Trends, exposure, and overlap"),
                        route: .insight(.patterns),
                    )
                    .accessibilityIdentifier("insights.patterns")
                    if hasRatedNotes {
                        CompactRouteCard(
                            icon: "checkmark.bubble",
                            tint: .teal,
                            title: Text("Did It Work?"),
                            subtitle: Text("Compare your dose ratings"),
                            route: .insight(.feltPatterns),
                        )
                        .accessibilityIdentifier("insights.didItWork")
                    }
                    CompactRouteCard(
                        icon: "square.and.arrow.up.on.square",
                        tint: .indigo,
                        title: Text("Reports"),
                        subtitle: Text("Export sessions and journal summaries"),
                        route: .insight(.reports),
                    )
                    .accessibilityIdentifier("insights.reports")
                }

                #if !os(Android)
                    if !PiruClub.isPaidMember, PiruClub.standing != .open {
                        InsightsPiruProCard()
                            .accessibilityIdentifier("insights.piruPro")
                    }
                #endif
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .appNavigationBar("Insights")
        .task(id: model.changeToken(substanceColors: substanceColors, dailyItems: dailyItems, leavingOut: leftOutOfUsage)) {
            await model.recompute(
                entries: allEntries,
                dailyItems: dailyItems,
                substanceColors: substanceColors,
                leavingOut: leftOutOfUsage,
            )
        }
        // In a task rather than `body`: it scans the whole log.
        .task(id: DoseLogService.shared.shownRevision) {
            model.refreshHasInjectableHormone(entries: allEntries)
        }
    }

    // MARK: - Usage

    private var usageCard: some View {
        largeCard(icon: "chart.bar.fill", tint: .blue, title: "Usage", route: .insight(.usage)) {
            if let usage = model.usage {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
                            UsageCardFigures(usage: usage)
                            Spacer(minLength: Spacing.sm)
                            usageWindowLabel
                        }
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            UsageCardFigures(usage: usage)
                            usageWindowLabel
                        }
                    }
                    UsageCardBars(usage: usage)
                }
            } else {
                emptyContent("No entries recorded yet")
            }
        }
    }

    private var usageWindowLabel: some View {
        Text(InsightsModel.usageRange.windowName)
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
    }

    // MARK: - In Your Body

    private var inYourBodyCard: some View {
        largeCard(icon: "waveform.path.ecg", tint: .teal, title: "In Your Body", route: .insightGroup(.inYourBody)) {
            if model.active.isEmpty {
                emptyContent("Nothing active right now")
            } else {
                VStack(spacing: Spacing.lg) {
                    ForEach(model.active.prefix(3)) { sub in
                        GlanceRow(dotColor: sub.color, title: Text(sub.displayName)) {
                            Text("\(sub.totalRemaining.doseFormatted) \(sub.unit.unitDisplay(for: sub.totalRemaining))")
                                .sectionLabel()
                                .foregroundStyle(sub.color)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if model.active.count > 3 {
                        GlanceMoreRow(count: model.active.count - 3)
                    }
                }
            }
        }
    }

    // MARK: - Adherence

    /// The count and the month on one line, the month's shape under it — the
    /// layout every card on this tab uses: figures first, picture second.
    ///
    /// No streak counter here, and no flame: a streak a single missed day
    /// resets to zero is a scoreboard, and this card is read by people for whom
    /// a scoreboard is a shame vector rather than a nudge. The calendar says
    /// which days; the count only ever goes up.
    private var adherenceCard: some View {
        largeCard(icon: "calendar", tint: Theme.accent, title: "Adherence", route: .insight(.adherence)) {
            if dailyItems.isEmpty {
                emptyContent("Add your meds to see adherence")
            } else {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let a = model.adherence, a.hasData {
                        AdherenceCardFigures(taken: a.taken, due: a.due)
                    }
                    miniCalendar
                }
            }
        }
    }

    private var miniCalendar: some View {
        let cal = Calendar.current
        let today = cal.journalDay(for: .now)
        return VStack(spacing: 5) {
            LazyVGrid(columns: calendarColumns, spacing: 3) {
                ForEach(Array(model.monthCells.enumerated()), id: \.offset) { _, cell in
                    if let cell {
                        let cellDay = cal.startOfDay(for: cell.date)
                        RoundedRectangle(cornerRadius: Theme.CornerRadius.tiny)
                            .fill(adherenceDotColor(cell, day: cellDay, today: today))
                            .frame(height: 15)
                            .overlay {
                                if cellDay == today {
                                    RoundedRectangle(cornerRadius: Theme.CornerRadius.tiny)
                                        .stroke(Theme.accent, lineWidth: 1.5)
                                }
                            }
                    } else {
                        Color.clear.frame(height: 15)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("This month's adherence calendar"))
    }

    /// The month grid's code: taken in the success color, partly taken a
    /// lighter step of it, a missed day filled in the dose scale's heavy red
    /// held back to `strong`. Every past day is a filled cell; an outline
    /// marks only today.
    private func adherenceDotColor(_ day: DayAdherence, day cellDay: Date, today: Date) -> Color {
        if cellDay > today { return Color.platformTertiarySystemFill }
        switch day.status {
        case .complete: return .successAccent.opacity(Theme.Opacity.dimmed)
        case .partial: return .successAccent.opacity(Theme.Opacity.tintActive)
        case .missed: return .Dose.Heavy.accent.opacity(Theme.Opacity.strong)
        case .noData: return Color.platformSecondarySystemFill
        }
    }

    private func emptyContent(_ message: LocalizedStringKey) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Usage card

/// The card's two figures. Each number stays on one line with its unit; at a text
/// size where both don't fit side by side, the second drops under the first.
private struct UsageCardFigures: View {
    let usage: UsageWindowCount

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xl) {
                entries
                perDay
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                entries
                perDay
            }
        }
    }

    private var entries: some View {
        CardFigure(value: Text("\(usage.entryCount)"), unit: Text("entries"))
    }

    private var perDay: some View {
        CardFigure(value: Text(usage.averagePerDayText), unit: Text("/day"))
    }
}

/// A bold number and its unit, never broken across lines.
private struct CardFigure: View {
    let value: Text
    let unit: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            value
                .font(.piru(.title2, design: .rounded, weight: .bold))
            unit
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// "12/12 scheduled" and the month the grid below is drawn for. At a text size
/// where both don't fit side by side, the month drops under the count.
private struct AdherenceCardFigures: View {
    let taken: Int
    let due: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                count
                Spacer(minLength: Spacing.lg)
                month
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                count
                month
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(taken) of \(due) scheduled doses"))
    }

    private var count: some View {
        CardFigure(value: Text(verbatim: "\(taken)/\(due)"), unit: Text("scheduled"))
    }

    private var month: some View {
        // The journal day's month: after midnight and before the day turns over,
        // the grid is still last month's.
        Text(Calendar.current.journalDay(for: .now), format: .dateTime.month(.wide))
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .lineLimit(1)
            .fixedSize()
    }
}

/// One bar per journal day of the window, across the card's full width, in
/// the accent the Usage screen draws its entry counts in.
private struct UsageCardBars: View {
    let usage: UsageWindowCount

    private struct Bar: Identifiable {
        let id: Int
        let count: Int
    }

    var body: some View {
        let bars = usage.buckets.enumerated().map { Bar(id: $0.offset, count: $0.element) }
        Chart {
            // A categorical x, so the bars share the width out evenly.
            ForEach(bars) { bar in
                BarMark(
                    x: .value("Day", String(bar.id)),
                    y: .value("Entries", bar.count),
                )
                .foregroundStyle(Theme.accent)
                .cornerRadius(2)
            }
            // The baseline spans the whole window, so a quiet stretch reads as
            // days with nothing logged.
            RuleMark(y: .value("Entries", 0))
                .foregroundStyle(Theme.secondaryLabel.opacity(Theme.Opacity.dimmed))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 76)
        .accessibilityLabel(Text("Entries recorded per day"))
        .accessibilityValue(Text("\(usage.entryCount) entries"))
    }
}

// MARK: - Card chrome

/// Card chrome shared by every Insights glance card: the tint colors the icon,
/// the title keeps the label color.
private func largeCard(
    icon: String,
    tint: Color,
    title: LocalizedStringKey,
    route: PushRoute,
    showsProMark: Bool = false,
    @ViewBuilder content: @escaping () -> some View,
) -> some View {
    GlanceCard(icon: icon, tint: tint, title: Text(title), route: route, showsProMark: showsProMark, content: content)
}

#if !os(Android)
    private struct InsightsPiruProCard: View {
        @Environment(\.appNavigator) private var navigator

        private var subtitle: LocalizedStringKey {
            if case let .grace(daysLeft) = PiruClub.standing {
                return "Free for you for ^[\(daysLeft) more day](inflect: true)."
            }
            return "Curves fitted to you, 7-Day Effects, longer comparisons, and an appointment summary."
        }

        var body: some View {
            Button {
                navigator.present(.club())
            } label: {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    GlanceCardHeader(icon: Image.piruProSymbol, iconTint: Theme.accent, title: Text("Piru Pro")) {
                        GlanceCardChevron()
                    }
                    Text(subtitle)
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.xxl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .themeCard()
                .skinFrameCorners()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
#endif

/// Tolerance states worth surfacing on a glance card, worst first.
private var notableToleranceStates: [ClassTolerance] {
    ToleranceStore.shared.states.values
        .filter { $0.severity > 0.10 }
        .sorted { $0.severity > $1.severity }
}

// MARK: - Tolerance card

/// The Modeled Tolerance card: the per-class states the screen draws, worst
/// first.
private struct InsightsToleranceCard: View {
    var body: some View {
        GlanceCard(
            icon: "chart.line.downtrend.xyaxis", tint: .purple,
            title: Text("Modeled Tolerance"), route: .insight(.tolerance),
        ) {
            ToleranceBars(states: Array(notableToleranceStates.prefix(4)))
        }
    }
}

/// The per-class tolerance bars, worst first, or the line saying there are none.
private struct ToleranceBars: View {
    let states: [ClassTolerance]

    var body: some View {
        if states.isEmpty {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "chart.line.flattrend.xyaxis")
                    .font(.piru(.title))
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Nothing notable in the model")
                        .sectionLabel()
                    Text("Based only on the entries in your journal.")
                        .captionSecondary()
                }
                Spacer()
            }
        } else {
            VStack(spacing: Spacing.lg) {
                ForEach(states) { state in
                    ToleranceBarRow(state: state)
                }
            }
        }
    }
}

private struct ToleranceBarRow: View {
    let state: ClassTolerance

    var body: some View {
        let color = state.receptorClass.familyColor
        HStack(spacing: Spacing.lg) {
            LegendDot(color: color)
            Text(state.receptorClass.casualName)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 10)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(color.opacity(0.15))
                        .frame(height: 6)
                    Capsule()
                        .fill(color)
                        .frame(width: max(6, geo.size.width * state.severity), height: 6)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(width: 96, height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(state.receptorClass.casualName))
        .accessibilityValue(Text("\(Int(state.severity * 100))% tolerance"))
    }
}
