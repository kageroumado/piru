import Charts
import SwiftData
import SwiftUI

/// How far back "What Changed?" looks.
enum DiaryReviewRange: String, CaseIterable, Identifiable {
    case week
    case month
    case appointment

    var id: String {
        rawValue
    }

    var title: LocalizedStringKey {
        switch self {
        case .week: "Week"
        case .month: "4 Weeks"
        case .appointment: "Since Appointment"
        }
    }

    /// The days on each side, given the last appointment.
    func days(since appointment: Date?, now: Date = .now, calendar: Calendar = .current) -> Int {
        switch self {
        case .week: 7
        case .month: 28
        case .appointment:
            appointment.map { max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: now).day ?? 0) + 1) } ?? 28
        }
    }
}

/// Reads what a review needs from the journal, off the main actor.
@MainActor
@Observable
final class DiaryReviewModel {
    private(set) var review: DiaryReview?

    func load(days: Int, container: ModelContainer) async {
        let spans = DiaryReview.spans(days: days)
        review = await Self.build(now: spans.now, before: spans.before, container: container)
    }

    @DatabaseActor
    private static func build(now: [String], before: [String], container: ModelContainer) -> DiaryReview {
        let context = ModelContext(container)
        let keys = Set(before + now)
        let first = (before.first ?? now.first).flatMap { Diary.day(for: $0) } ?? .now
        let pages = ((try? context.fetch(FetchDescriptor<DiaryPage>())) ?? []).filter { keys.contains($0.dayKey) }
        let days = pages.map { page in
            DiaryReview.Day(
                key: page.dayKey,
                answers: Dictionary(uniqueKeysWithValues: DiaryQuestion.allCases.compactMap { question in page[keyPath: question.path].map { (question, $0) } }),
                note: page.note.trimmingCharacters(in: .whitespacesAndNewlines),
            )
        }
        let occurrences = (try? context.fetch(FetchDescriptor<RoutineOccurrence>(predicate: #Predicate { $0.dueDay >= first }))) ?? []
        // Only what is on the routine: a change in anything else is not this page's business.
        let meds = Set(((try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []).filter { !$0.isAsNeeded }.map { $0.substance.lowercased() })
        let entries = (try? context.fetch(FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= first }))) ?? []
        return DiaryReview(
            now: now, before: before, days: days,
            routine: occurrences.map { (Diary.key(ofDay: $0.dueDay), $0.state) },
            doses: entries.filter { meds.contains($0.substance.lowercased()) }.map {
                DiaryReview.Dose(substance: $0.substance, amount: $0.amount, unit: $0.unit, key: Diary.dayKey(for: $0.timestamp))
            },
        )
    }
}

/// Access rules for "What Changed?": the first populated 7-day comparison is free;
/// subsequent weeks, 4 Weeks, and Since Appointment require Piru Pro.
nonisolated enum DiaryReviewAccess {
    /// ISO calendar week key (`YYYY-Www`) in the given calendar/time zone.
    static func weekKey(for date: Date = .now, timeZone: TimeZone = .current) -> String {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = timeZone
        let year = iso.component(.yearForWeekOfYear, from: date)
        let week = iso.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", year, week)
    }

    /// Whether side-by-side comparison is unlocked for `range` during `currentWeekKey`.
    static func allowsComparison(
        range: DiaryReviewRange,
        isClubOpen: Bool,
        recordedFirstWeekKey: String?,
        currentWeekKey: String,
    ) -> Bool {
        if isClubOpen { return true }
        guard range == .week else { return false }
        return recordedFirstWeekKey == nil || recordedFirstWeekKey == currentWeekKey
    }

    /// Whether the app owes its one automatic Piru Pro sheet: a free-tier person has just
    /// read their first compared week. It is raised as they leave the screen.
    static func owesFirstOffer(
        standing: PiruClub.Standing,
        alreadyShown: Bool,
        hasComparison: Bool,
        isDemo: Bool,
        isScreenshotTour: Bool,
    ) -> Bool {
        standing == .visitor && !alreadyShown && hasComparison && !isDemo && !isScreenshotTour
    }

    /// Whether `review` contains at least one question rated in both the current and prior stretch.
    static func hasPopulatedComparison(_ review: DiaryReview) -> Bool {
        !review.rows.isEmpty && review.rows.contains { !$0.now.values.isEmpty && !$0.before.values.isEmpty }
    }
}

/// "What Changed?": this week's answers for everyone, the first populated week
/// compared free, and multi-week or ongoing comparisons with Piru Pro.
struct DiaryReviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Query(sort: \Appointment.date) private var appointments: [Appointment]
    @Query private var pages: [DiaryPage]
    @AppStorage(.proFirstComparisonWeekKey) private var firstComparisonWeekKey
    @State private var model = DiaryReviewModel()
    @State private var range = DiaryReviewRange.week
    /// Set once the first compared week is on screen for someone on the free tier.
    @State private var owesFirstOffer = false

    private var lastAppointment: Date? {
        appointments.last { $0.date <= .now }?.date
    }

    private var reloadToken: Int {
        var hasher = Hasher()
        hasher.combine(range)
        hasher.combine(lastAppointment)
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(pages.count)
        for page in pages {
            hasher.combine(page.dayKey)
            hasher.combine(page.starting)
            hasher.combine(page.focus)
            hasher.combine(page.energy)
            hasher.combine(page.mood)
            hasher.combine(page.appetite)
            hasher.combine(page.sleep)
            hasher.combine(page.routineReviewed)
            hasher.combine(page.note)
        }
        return hasher.finalize()
    }

    var body: some View {
        let currentWeekKey = DiaryReviewAccess.weekKey()
        let compares = DiaryReviewAccess.allowsComparison(
            range: range,
            isClubOpen: PiruClub.isOpen,
            recordedFirstWeekKey: firstComparisonWeekKey,
            currentWeekKey: currentWeekKey,
        )
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                DiaryRangePicker(
                    ranges: DiaryReviewRange.allCases.filter { $0 != .appointment || lastAppointment != nil },
                    selection: range,
                    isClubOpen: PiruClub.isOpen,
                    choose: choose,
                )
                if let review = model.review {
                    if review.rows.isEmpty {
                        ContentUnavailableView {
                            Label("No Diary entries yet", systemImage: "book.closed")
                        } description: {
                            Text("The Diary is one page a day: a few questions from 1 to 5 and a note. Fill in a few days to compare them here.")
                        } actions: {
                            Button("Open Diary") { navigator.open(.diary, home: .tools) }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.accent)
                        }
                    } else {
                        if !compares { DiaryCompareOffer() }
                        ForEach(review.rows) { DiaryReviewRow(row: $0, now: review.now, before: compares ? review.before : []) }
                        if compares, !review.doseChanges.isEmpty { DiaryDoseChanges(changes: review.doseChanges) }
                        if review.routineNow.total > 0 { DiaryRoutineCount(now: review.routineNow, before: compares ? review.routineBefore : nil) }
                        if !review.notes.isEmpty { DiaryNotes(notes: review.notes) }
                        Text("Counts of your own ratings. A difference between two periods doesn’t show what caused it.")
                            .captionSecondary()
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .navigationTitle("What Changed?")
        .inlineNavigationTitle()
        .task(id: reloadToken) {
            await SubstanceStore.loaded()
            await model.load(days: range.days(since: lastAppointment), container: modelContext.container)
            recordFirstComparisonIfNeeded()
        }
        #if !os(Android)
        .onDisappear {
            guard owesFirstOffer, !Defaults[.proFirstOfferShown] else { return }
            owesFirstOffer = false
            navigator.present(.club(lead: .firstWeek))
        }
        #endif
    }

    private func recordFirstComparisonIfNeeded() {
        guard let review = model.review,
              !PiruClub.isOpen,
              !DemoJournal.shared.isShowing,
              range == .week,
              DiaryReviewAccess.hasPopulatedComparison(review)
        else { return }
        if firstComparisonWeekKey == nil {
            firstComparisonWeekKey = DiaryReviewAccess.weekKey()
        }
        #if !os(Android)
            owesFirstOffer = DiaryReviewAccess.owesFirstOffer(
                standing: PiruClub.standing,
                alreadyShown: Defaults[.proFirstOfferShown],
                hasComparison: true,
                isDemo: false,
                isScreenshotTour: Self.isScreenshotTour,
            )
        #endif
    }

    private static var isScreenshotTour: Bool {
        #if DEBUG
            ScreenshotTour.isRequested
        #else
            false
        #endif
    }

    private func choose(_ chosen: DiaryReviewRange) {
        if chosen == .week || PiruClub.isOpen {
            range = chosen
        } else {
            navigator.present(.club(lead: .comparisons))
        }
    }
}

/// The range control. A system segmented picker holds a title and nothing else, and a
/// range that needs Piru Pro carries its mark before it is tapped.
private struct DiaryRangePicker: View {
    let ranges: [DiaryReviewRange]
    let selection: DiaryReviewRange
    let isClubOpen: Bool
    let choose: (DiaryReviewRange) -> Void

    private enum Metrics {
        static let height: CGFloat = 32
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            segments
            ScrollView(.horizontal) { segments }
                .scrollIndicators(.hidden)
        }
        .background(Color.platformTertiarySystemFill, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Range"))
    }

    private var segments: some View {
        DiaryRangeRow(spacing: Spacing.xxs) {
            ForEach(ranges) { range in
                let isSelected = range == selection
                let needsPro = range != .week && !isClubOpen
                Button { choose(range) } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(range.title)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .fixedSize()
                        if needsPro { ClubMark() }
                    }
                    .padding(.horizontal, Spacing.md)
                    .frame(maxWidth: .infinity, minHeight: Metrics.height)
                    .background(isSelected ? AnyShapeStyle(Theme.cardBackground) : AnyShapeStyle(.clear), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("diaryReview.range.\(range.rawValue)")
            }
        }
        .padding(Spacing.xxs)
    }
}

/// A row that gives each segment its own width and shares the room left over equally between them.
/// Equal columns would clip the longest title while the shortest sat in spare room.
private struct DiaryRangeRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = idealWidth(of: sizes)
        let width = proposal.width.map { $0.isFinite ? max($0, ideal) : ideal } ?? ideal
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let share = max(0, bounds.width - idealWidth(of: sizes)) / CGFloat(max(1, subviews.count))
        var x = bounds.minX
        for (subview, size) in zip(subviews, sizes) {
            let width = size.width + share
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func idealWidth(of sizes: [CGSize]) -> CGFloat {
        sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
    }
}

private struct DiaryCompareOffer: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Button { navigator.present(.club(lead: .comparisons)) } label: {
            HStack {
                Text("Compare with the week before").font(.subheadline.weight(.medium))
                Spacer()
                ClubMark()
            }
            .padding(Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .themeCard()
    }
}

/// One question over both stretches: a dot a day, and the middle of each side.
struct DiaryReviewRow: View {
    let row: DiaryReview.Row
    let now: [String]
    let before: [String]

    private enum Metrics {
        static let chart: CGFloat = 96
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(alignment: .firstTextBaseline) {
                Label { Text(row.question.title) } icon: { Image(systemName: row.question.icon).foregroundStyle(Theme.accent) }
                    .cardTitle()
                Spacer()
                Text(verdict).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
            }
            chart
            HStack {
                if !before.isEmpty { Text("Ratings before: \(row.before.values.count)") }
                Spacer()
                Text("Ratings now: \(row.now.values.count)")
            }
            .captionSecondary()
        }
        .padding(Spacing.xxl)
        .themeCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(row.question.title))
        .accessibilityValue(Text(verdict))
    }

    private var verdict: LocalizedStringKey {
        if before.isEmpty { return row.now.median.map { "Usually \($0.formatted())" } ?? "No answers" }
        return switch row.change {
        case .tooFew: "Too few days to compare"
        case .same: "About the same"
        case .higher: "Higher than before"
        case .lower: "Lower than before"
        }
    }

    private var chart: some View {
        let keys = before + now
        let place = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, $0.offset) })
        return Chart {
            ForEach(before.isEmpty ? [] : row.before.values, id: \.key) { item in
                PointMark(x: .value("Day", place[item.key] ?? 0), y: .value("Answer", item.value))
                    .foregroundStyle(Theme.secondaryLabel.opacity(0.7))
            }
            ForEach(row.now.values, id: \.key) { item in
                PointMark(x: .value("Day", place[item.key] ?? 0), y: .value("Answer", item.value))
                    .foregroundStyle(Theme.accent)
            }
            if !before.isEmpty, let median = row.before.median {
                middle(median, from: 0, to: before.count - 1, Theme.secondaryLabel)
            }
            if let median = row.now.median {
                middle(median, from: before.count, to: keys.count - 1, Theme.accent)
            }
        }
        .chartXScale(domain: -0.5 ... Double(max(1, keys.count)) - 0.5)
        .chartYScale(domain: 0.5 ... 5.5)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [1, 3, 5]) { AxisGridLine(); AxisValueLabel() }
        }
        .frame(height: Metrics.chart)
    }

    private func middle(_ value: Double, from start: Int, to end: Int, _ color: Color) -> some ChartContent {
        RuleMark(xStart: .value("Start", Double(start) - 0.4), xEnd: .value("End", Double(end) + 0.4), y: .value("Middle", value))
            .foregroundStyle(color.opacity(0.5))
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}

private struct DiaryDoseChanges: View {
    let changes: [DiaryReview.DoseChange]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Changes in Your Routine").cardTitle()
            ForEach(changes) { change in
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: SubstanceLibrary.lookup(change.substance)?.displayTitle ?? change.substance).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(verbatim: "\(change.from) → \(change.to)").font(.subheadline)
                    if let day = Diary.day(for: change.key) {
                        Text(day, format: .dateTime.month(.abbreviated).day()).captionSecondary()
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }
}

private struct DiaryRoutineCount: View {
    let now: DiaryReview.Routine
    let before: DiaryReview.Routine?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Routine").cardTitle()
            row("Now", now)
            if let before, before.total > 0 { row("Before", before) }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    private func row(_ title: LocalizedStringKey, _ count: DiaryReview.Routine) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
            Spacer()
            Text("\(count.taken) taken · \(count.skipped) skipped · \(count.missed) missed").font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DiaryNotes: View {
    let notes: [DiaryReview.Day]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Text("Notes").cardTitle()
            ForEach(notes, id: \.key) { note in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if let day = Diary.day(for: note.key) {
                        Text(day, format: .dateTime.weekday(.wide).month(.abbreviated).day()).captionSecondary()
                    }
                    Text(verbatim: note.note).font(.subheadline)
                }
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }
}
