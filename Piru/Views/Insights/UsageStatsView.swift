import SwiftData
import SwiftUI

/// Insights → Usage. A thin coordinator: it owns the time range, the metric
/// lens, the substance filter, and the analytics model, and draws the sections
/// the user's ``UsageLayout`` shows, group by group, through
/// ``UsageSectionView``.
///
/// The controls live in one toolbar filter menu rather than inline above the
/// charts, so the screen leads with data. Each section that has churning UI
/// state (the heatmap's day/category selection, the trend legend, a picked
/// substance) owns that state itself, so a tap in one section doesn't
/// re-evaluate the others.
struct UsageStatsView: View {
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query private var substanceColors: [SubstanceColor]
    /// Settings ▸ Journal ▸ Hide Meds & Other Classes: the med classes the
    /// Journal hides, Usage leaves out of its counts. On the view, as in the
    /// Journal, so Android observes it.
    @AppStorage(JournalVisibility.hidesMedsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesMeds = false
    /// Whether Apple Health is switched on for sessions: Heart rate after a
    /// dose reads Health only then.
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore) private var showsVitals = false

    @State private var model = UsageAnalyticsModel()
    @State private var heart = UsageHeartModel()
    @State private var layoutStore = UsageLayoutStore.shared
    @State private var range: UsageTimeRange = .opening
    /// Entries vs common-dose units: one global lens for every card that has
    /// one. Common doses by default: it weighs each dose by its typical size,
    /// the more representative view.
    @State private var metric: UsageRankMetric = .commonDoses
    /// Canonical names to include; empty means every substance. Lets the user
    /// mute a substance that dominates the stats (the "2-MMC swamps everything"
    /// report) and read the rest. Edited in ``SubstanceFilterSheet``.
    @State private var selectedSubstances: Set<String> = []
    @State private var showingSubstanceSheet = false
    @State private var showingSectionsEditor = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Spacing.xxl) {
                if allEntries.isEmpty {
                    ContentUnavailableView(
                        "No Logged Entries",
                        systemImage: "chart.bar",
                        description: Text("Log some entries to see usage stats."),
                    )
                    .padding(.top, 40)
                } else if let result = model.result {
                    if result.isEmpty {
                        emptyRange
                    } else {
                        sections(result)
                    }
                } else {
                    ProgressView()
                        .padding(.top, 60)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 40)
        }
        .skinBackdrop()
        .toolbar {
            if !allEntries.isEmpty {
                ToolbarItem(placement: .platformTopBarTrailing) { filterMenu }
            }
        }
        .sheet(isPresented: $showingSubstanceSheet) {
            SubstanceFilterSheet(substances: model.allSubstances, selection: $selectedSubstances)
        }
        .sheet(isPresented: $showingSectionsEditor) {
            UsageSectionsEditor(unfilled: unfilledSections)
        }
        .task(id: refreshToken) {
            await SubstanceStore.shared.ensureAllLoaded()
            await model.refresh(
                entries: allEntries, colors: substanceColors,
                range: range, substanceFilter: selectedSubstances,
                leavingOut: JournalVisibility.leftOutOfUsage(hidingMeds: hidesMeds),
                sections: layoutStore.layout.shown, context: modelContext,
            )
            await loadHeart()
        }
        #if DEBUG
        .task {
            range = ScreenshotTour.takeStagedChart(\.usageRange) ?? range
            metric = ScreenshotTour.takeStagedChart(\.usageMetric) ?? metric
            selectedSubstances = ScreenshotTour.takeStagedChart(\.usageSubstances) ?? selectedSubstances
            showingSectionsEditor = ScreenshotTour.takeStagedChart(\.usageEditsSections) ?? showingSectionsEditor
        }
        #endif
    }

    /// One token covering every input that changes the aggregation — the
    /// dose-log revision, colors, range, the substance filter, and the Hide
    /// Meds switch — so any of them re-runs the (internally memoized) refresh.
    /// The metric lens is deliberately absent: it only re-labels
    /// already-computed numbers, so it never triggers a recompute.
    private var refreshToken: Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(ColorsFingerprint.make(substanceColors))
        hasher.combine(range)
        hasher.combine(selectedSubstances.sorted().joined(separator: "\u{1}"))
        hasher.combine(hidesMeds)
        hasher.combine(layoutStore.layout.shown)
        hasher.combine(showsVitals)
        return hasher.finalize()
    }

    /// Reads heart rate for the range the model just finished, when its
    /// section is shown and Apple Health is on.
    private func loadHeart() async {
        guard let result = model.result, !Task.isCancelled else { return }
        let bounds = result.timeAxis
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(bounds)
        hasher.combine(showsVitals)
        await heart.load(
            entries: allEntries, rowIndices: model.rowIndices, bounds: bounds,
            isOn: layoutStore.layout.shown.contains(.heart) && HealthKitVitals.shared.isOn(overlay: showsVitals),
            key: hasher.finalize(),
        )
    }

    /// The heart rows of the substances the filter keeps.
    private func heartRows(_ result: UsageAnalyticsResult) -> [UsageHeartRow] {
        guard !selectedSubstances.isEmpty else { return heart.rows }
        return heart.rows.filter { row in
            result.substances.indices.contains(row.substanceIndex)
                && selectedSubstances.contains(result.substances[row.substanceIndex].name)
        }
    }

    private func context(_ result: UsageAnalyticsResult) -> UsageSectionContext {
        UsageSectionContext(
            result: result, insights: model.insights, colorMap: model.colorMap,
            metric: metric, heartRows: heartRows(result), heartDays: heart.days,
        )
    }

    /// Shown sections the range can't fill, for Edit Sections to explain.
    private var unfilledSections: Set<UsageSectionID> {
        guard let result = model.result else { return [] }
        let context = context(result)
        return layoutStore.layout.shown.filter { !context.fills($0) }
    }

    // MARK: - Toolbar filter

    private var filterMenu: some View {
        InsightsFilterMenu(
            range: $range,
            selectedCount: selectedSubstances.count,
            offersSubstances: model.allSubstances.count > 1,
            showSubstances: { showingSubstanceSheet = true },
        ) {
            Picker("Measure", selection: $metric) {
                Text("Common doses").tag(UsageRankMetric.commonDoses)
                Text("Entries").tag(UsageRankMetric.entries)
            }
            Button {
                showingSectionsEditor = true
            } label: {
                Text(verbatim: String(localized: "Edit Sections") + "\u{2026}")
            }
        }
    }

    /// With a substance filter on, the filter is why the range is empty, so
    /// the line names it; a longer range is the answer only without one.
    private var emptyRange: some View {
        ContentUnavailableView(
            "Nothing in This Range",
            systemImage: "calendar",
            description: selectedSubstances.isEmpty
                ? Text("Pick a longer time range to see your history.")
                : Text("No entries match the substance filter in this range."),
        )
        .padding(.top, 40)
    }

    @ViewBuilder
    private func sections(_ result: UsageAnalyticsResult) -> some View {
        let context = context(result)
        let layout = layoutStore.layout
        ForEach(UsageSectionGroup.allCases) { group in
            UsageGroupView(group: group, sections: layout.shown(in: group), context: context)
        }
        Button {
            showingSectionsEditor = true
        } label: {
            Text("Edit Sections")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
