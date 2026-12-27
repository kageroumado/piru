import os
import SwiftData
import SwiftUI
import TipKit

struct EntryListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList
    /// Bubble heights grow with the text size, so a change re-lays the strip.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``); reading it subscribes this view to the revision.
    /// Never an unbounded `@Query` here: that re-fetches and re-sorts the
    /// whole log on the main actor after every save.
    private var entries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }

    @Query private var substanceColors: [SubstanceColor]

    @Binding var searchText: String

    /// When embedded in the Search tab: drop the "Journal" header + filter bar,
    /// showing only the (recent / searched) entries.
    var isSearchSurface = false

    /// Search-surface only: invoked from the empty-results state to offer
    /// searching the Library instead when a query finds no journal entries.
    var onSwitchToLibrary: (() -> Void)?

    @AppStorage("journalGrouping", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var chosenGrouping: JournalGrouping = .timeline

    /// The grouping on screen. Search always lists entries by day: a search asks
    /// when something was taken, and the answer is a row with a date on it.
    private var grouping: JournalGrouping {
        isSearchSurface ? .byDay : chosenGrouping
    }
    @AppStorage("journalGroupKey", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var groupKey: JournalGroupKey = .substance

    /// Settings ▸ Journal's Day Starts At hour (`Calendar.journalDay`). Observed
    /// on the view itself, never through `TimelinePreferences`: on Android a
    /// wrapper nested in a DynamicProperty is read but not observed, so a change
    /// made in Settings would not re-group the Journal until relaunch.
    @AppStorage(Calendar.dayBoundaryHourKey, store: UserDefaults(suiteName: AppIdentity.appGroup)) private var dayBoundaryHour = 4
    /// Settings ▸ Journal ▸ Hidden Classes. On the view for the same reason.
    @AppStorage(JournalVisibility.hidesSupplementsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesSupplements = false
    @AppStorage(JournalVisibility.hidesMedsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesMeds = false
    @AppStorage(TimelineVisibility.hiddenSubstancesKey, store: UserDefaults(suiteName: TimelineVisibility.suite)) private var hiddenTimelineRaw = ""

    /// The classes kept out of the list. Search still finds them: a search
    /// asks when something was taken, hidden or not.
    private var hiddenCategories: Set<SubstanceCategory> {
        isSearchSurface ? [] : JournalVisibility.hiddenCategories(supplements: hidesSupplements, meds: hidesMeds)
    }

    private var hiddenTimelineSubstances: Set<String> {
        TimelineVisibility.decode(hiddenTimelineRaw)
    }
    @State private var showingCalendar = false
    @State private var showingSubstances = false

    /// Rename / Move Doses / Share targets set from a session card's context
    /// menu; the matching alert and sheets hang off the list.
    @State private var cardActions = SessionCardActionModel()

    /// Runs once per process, ahead of the first `@AppStorage` read above — a
    /// raw value the enum no longer has would otherwise silently read as Days.
    private static let persistedGroupingMigrated: Void = {
        if let defaults = UserDefaults(suiteName: AppIdentity.appGroup) {
            JournalGroupingMigration.migrate(in: defaults)
        }
    }()

    init(searchText: Binding<String>, isSearchSurface: Bool = false, onSwitchToLibrary: (() -> Void)? = nil) {
        _ = Self.persistedGroupingMigrated
        _searchText = searchText
        self.isSearchSurface = isSearchSurface
        // The Journal shares its filters with the Timeline screen it opens;
        // Search filters nothing.
        _model = State(initialValue: JournalModel(filters: isSearchSurface ? JournalFilters() : .shared))
        self.onSwitchToLibrary = onSwitchToLibrary
    }

    /// The Timeline grouping's day layouts — built lazily, only while that
    /// grouping is selected. Shares the zoom preference with the pushed
    /// timeline screen.
    @State private var timelineModel = UnifiedTimelineModel()
    /// Advanced by ``TimelineClockTick`` so the strip's "now" follows the clock.
    @State private var clockTick = 0
    /// Set once the first built strip has been scrolled to Now, so later
    /// rebuilds leave the reader where they scrolled.
    /// A derive the background refused to run, owed at the next activation.
    @State private var derivesWhenActive = false
    @State private var hasOpenedAtNow = false
    /// When the strip opened at Now. The pinned header can still settle
    /// (a tip banner, the filter bar) in the moment after, and the strip
    /// opens at Now again then (``openingSettleWindow``).
    @State private var openedAtNowAt: Date?
    @State private var viewportHeight = TimelineViewportHeight()
    /// The pinned My Meds card's fold, moved by the timeline's scrolling and
    /// read only by the card, so a scroll tick never re-evaluates this body.
    @State private var headerFold = JournalHeaderFold()
    /// Shared across both halves of a split Now slice so expanding a compound
    /// bubble shifts both halves identically.
    @State private var compoundExpansion = TimelineCompoundExpansion()

    /// The strip's display options plus the day cards' redose stacking, read
    /// live from the app-group defaults the rest of the app writes.
    private var prefs = TimelinePreferences()

    /// Surface the live session as a hero card atop the Journal. Independent of
    /// the tag/category filters — "what's active right now" is a status banner,
    /// not part of the filtered history. The Timeline grouping already opens on
    /// the live strip, which carries the same doses and phases, so the card is
    /// omitted there rather than shown twice.
    private var showActiveHero: Bool {
        !isSearchSurface && grouping != .timeline && ActiveSessionManager.shared.hasActiveSession
    }

    /// The day-list card representing the currently-active session — the cluster
    /// the user is in right now, matched by the *most-recent* active dose. (Using
    /// the latest rather than the earliest keeps the badge on the real current
    /// session even when an older long-acting dose in a separate, overlapping
    /// session is still pharmacologically active.) The day list badges this
    /// card's row as "Active".
    private func activeSessionCard(states: [ActiveSubstanceState]) -> SessionCard? {
        guard showActiveHero, let anchor = states.map(\.doseTimestamp).max() else { return nil }
        for day in model.sessionDays {
            for card in day.sessions
                where card.doseTimestamps.contains(where: { abs($0.timeIntervalSince(anchor)) < 1 }) {
                return card
            }
        }
        return nil
    }

    // MARK: - Derived State

    /// All journal state that isn't a persisted preference — the grouped
    /// buckets, color map, category facets, tag list, the funnel's facet
    /// selection, and which Grouped sections are folded shut — lives in this
    /// observable model so recomputation happens off `body` and the view diffs a
    /// single source of truth.
    @State private var model: JournalModel

    /// Content fingerprint of the color assignments. Drives the recolor derive
    /// on *edits*, not just adds and removes: recoloring an existing substance
    /// mutates its `SubstanceColor` row in place, so the count is unchanged and
    /// a count-only watch would leave the Day cards' baked-in tints stale.
    /// Hashing substance + tint closes that gap.
    private var colorSignature: Int {
        var hasher = Hasher()
        for color in substanceColors {
            hasher.combine(color.substance)
            hasher.combine(color.tint)
        }
        return hasher.finalize()
    }

    /// Resolve derived data + regroup — entries or colors changed. The derive
    /// awaits the off-main substance batch cache and resolves the visible window
    /// first (painting via `onPrefixReady`) before the tail, so a long history
    /// never blocks the first frame. `animated` slides a freshly-logged session
    /// in; the initial appear paints without animation.
    ///
    /// The derive reads the journal store in the App Group, and a read still open when iOS
    /// suspends the app is a `0xdead10cc` kill. In the background it runs only under background
    /// time of its own and stops when iOS takes that time back; refused or stopped, it answers
    /// `false` and runs again when the app becomes active.
    @discardableResult
    private func rebuildAll(animated: Bool) async -> Bool {
        guard DatabaseSuspension.inBackground else {
            await derive(animated: animated)
            return true
        }
        let cutOff = TaskCutOff()
        guard let activity = await BackgroundActivity.begin(
            "Journal derive in the background", expired: { cutOff.cancel() },
        ) else {
            derivesWhenActive = true
            return false
        }
        defer { activity.end() }
        let work = Task(name: "Journal derive in the background") { await derive(animated: animated) }
        cutOff.hold(work)
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !work.isCancelled else {
            derivesWhenActive = true
            return false
        }
        return true
    }

    private func derive(animated: Bool) async {
        model.refreshColorMap(substanceColors)
        await model.rebuildDerived(entries: entries, colors: substanceColors) {
            applyRegroup(animated: animated)
        }
        applyRegroup(animated: animated)
    }

    private func applyRegroup(animated: Bool) {
        if animated {
            withAnimation(.smooth(duration: 0.35)) { regroup() }
        } else {
            regroup()
        }
    }

    /// A filter / search / grouping change: collapse the Day window back to the
    /// first page (a fresh result should start at the top) and re-bucket.
    private func resetWindowAndRegroup() {
        model.resetSessionWindow()
        regroup()
    }

    /// Sentinel-driven: pull in the next page of older sessions, then re-bucket
    /// with the wider window.
    private func loadMoreSessions() {
        model.growSessionWindow()
        regroup()
    }

    /// Re-bucket for the current filter/grouping selection — no re-resolve.
    private func regroup() {
        model.setHiddenCategories(hiddenCategories, entries: entries)
        model.regroup(
            entries: entries,
            grouping: grouping,
            groupKey: groupKey,
            searchText: searchText,
            stackRedoses: prefs.stackRedoses,
            revision: DoseLogService.shared.shownRevision,
            dayBoundaryHour: dayBoundaryHour,
            hiddenTimelineSubstances: hiddenTimelineSubstances,
        )
    }

    // MARK: - Body

    var body: some View {
        ScrollViewReader { proxy in
            list(proxy: proxy)
        }
    }

    private func list(proxy: ScrollViewProxy) -> some View {
        // Resolve the active states and the active session's card id *once*
        // per body pass — building the states runs a substance resolve per
        // active dose, and the card lookup scans sessionDays × sessions ×
        // entries; the hero card and the day list's "Active" badge share them.
        let activeStates = isSearchSurface ? [] : ActiveSessionManager.shared.activeSubstanceStates
        let activeID = activeSessionCard(states: activeStates)?.id
        return container {
            rows(activeStates: activeStates, activeID: activeID)
        }
        .drivesHeaderFold(pinsHeader ? headerFold : nil)
        .id(listIdentity)
        // Held once the strip has opened at Now: the split it sets cuts the Now
        // slice, and the pinned header folding or the tab bar minimizing
        // mid-scroll would otherwise move the cut and jump the rows under the
        // finger.
        .onGeometryChange(for: CGFloat.self) { TimelineViewportHeight.visible(in: $0) } action: { height in
            if !hasOpenedAtNow {
                viewportHeight.value = height
            } else {
                reopenAtNowIfHeaderSettled(height: height, proxy: proxy)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { pinnedHeader }
        .environment(\.timelineCompoundExpansion, compoundExpansion)
        .themedPage()
        .appNavigationBar("Journal", enabled: !isSearchSurface, showsOverflow: false)
        .journalProfileSubtitle(enabled: !isSearchSurface)
        .toolbar {
            // One glass group: the funnel menu shapes what the list shows (the
            // Timeline's display options, then the filters), the profile avatar
            // sits as its own circular trailing control, and the ellipsis
            // holds everything else (grouping thumbnails, Jump to Date,
            // Settings, Help).
            if !isSearchSurface {
                #if !os(Android)
                    DiaryToolbarItem()
                    #if os(iOS)
                        .staysBesideTitle()
                    #endif
                #endif
                ToolbarItem(placement: .platformTopBarTrailing) {
                    JournalFilterMenu(
                        model: model,
                        filters: model.filters,
                        onShowSubstances: { showingSubstances = true },
                    ) {
                        if grouping == .timeline {
                            TimelineOptionsMenuContent(
                                zoom: prefs.$zoom,
                                compressGaps: prefs.$compressGaps,
                                pkCurves: prefs.$pkCurves,
                                curveScale: prefs.$curveScale,
                                showsAxis: prefs.$showsAxis,
                                bubbleStyle: prefs.$bubbleStyle,
                            )
                        }
                    }
                }
                // With a filter on, the menu is a styled control, which a vertical
                // bar would otherwise leave out.
                #if os(iOS)
                .fitsVerticalBar()
                #endif
                ProfileToolbarItem(leadingGap: true)
                ToolbarItem(placement: .platformTopBarTrailing) {
                    JournalOptionsButton(grouping: $chosenGrouping, groupKey: $groupKey) { showingCalendar = true }
                }
            }
        }
        .overlay {
            // Gate the empty state on the first derive having finished: on a
            // cold launch the initial rebuild awaits the substance-store
            // warm-up, and flashing "No Entries" at a user who has entries
            // reads as a blink of data loss. Until then, a spinner.
            if model.filtered.isEmpty {
                if model.hasDerivedOnce {
                    emptyState
                } else {
                    ProgressView()
                }
            }
        }
        // Single derive driver: runs once on appear (paints fast, no animation)
        // and re-runs whenever the dose log commits a change (an edit / add /
        // delete — every mutation path bumps `DoseLogService.shownRevision`),
        // debouncing briefly and animating the diff in. Keying off the one
        // observed Int — instead of hashing every entry's fields in `body` —
        // keeps this view from subscribing to every property of every dose.
        // The model's generation guard makes a newer run supersede an in-flight
        // one, so the overlap on first appear can't corrupt state.
        .refreshesSharedSessionMarks()
        .task(id: DoseLogService.shared.shownRevision) {
            // A `.task(id:)` also fires on re-appearance (a tab switch, a
            // pop back) with the id unchanged; the derived data is still
            // current then, and re-deriving it costs a ~400 ms hang.
            let revision = DoseLogService.shared.shownRevision
            if model.isDerived(atLogRevision: revision) { return }
            let isFirst = !model.hasStartedLoading
            model.hasStartedLoading = true
            // A Journal made after another has derived this store (the Search
            // tab's, or every Journal once a chosen skin re-creates the app's
            // root) starts from what that one resolved; when it is current,
            // only the buckets are left to build.
            if isFirst, model.takeOver(in: modelContext, revision: revision, colors: substanceColors) {
                model.refreshColorMap(substanceColors)
                applyRegroup(animated: false)
                return
            }
            if !isFirst {
                // Animate the diff so a newly-logged session slides in and pushes
                // the others down instead of snapping.
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard await rebuildAll(animated: !isFirst), !Task.isCancelled else { return }
            model.markDerived(logRevision: revision)
            model.handOver(in: modelContext)
        }
        // Debounce the search filter: re-filtering the whole history runs on the
        // main actor, so doing it on every keystroke stalled typing. An empty
        // query (clearing search) regroups immediately. The `.task(id:)` cancels
        // the prior pending filter when the text changes again.
        .task(id: searchText) {
            // First appear: the derive task owns the initial regroup, and it
            // regroups with the live `searchText` when it lands — bucketing
            // now would run against an empty `derived`. A pop back from a
            // session re-fires this with the text unchanged, and resetting the
            // Day window then would cut the list back to its first page under
            // a reader scrolled into older sessions.
            guard model.hasDerivedOnce, searchText != model.groupedSearchText else { return }
            if !searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            resetWindowAndRegroup()
        }
        .onChange(of: grouping) {
            headerFold.reset()
            resetWindowAndRegroup()
        }
        .onChange(of: groupKey) { resetWindowAndRegroup() }
        .onChange(of: model.filters.signature) { resetWindowAndRegroup() }
        .onChange(of: dayBoundaryHour) { regroup() }
        .onChange(of: hiddenCategories) { resetWindowAndRegroup() }
        .onChange(of: hiddenTimelineRaw) { regroup() }
        // The Timeline grouping's layouts. Waits a beat so the filter/search
        // regroup above lands first — the timeline renders `model.filtered`
        // whenever a filter or search is active, the raw log otherwise.
        .task(id: timelineRebuildKey) {
            guard grouping == .timeline else { return }
            let hidden = hiddenCategories
            let hiddenCurves = hiddenTimelineSubstances
            let options = UnifiedTimelineModel.Options(
                zoom: prefs.zoom,
                compressGaps: prefs.compressGaps,
                pkCurves: prefs.pkCurves,
                curveScale: prefs.curveScale,
                showsAxis: prefs.showsAxis,
                bubbleStyle: prefs.bubbleStyle,
                showsVitals: prefs.showsVitals,
            )
            let cacheable = !isSearchSurface && !model.filters.hasActiveFilters && searchText.isEmpty && hidden.isEmpty && hiddenCurves.isEmpty
            // The launch cache first, keyed off the store's identity, so a
            // hit paints without reading `entries` (materializing the
            // whole log on the main actor).
            if cacheable, timelineModel.days.isEmpty,
               await timelineModel.restoreCached(
                   container: modelContext.container,
                   revision: timelineRebuildKey.hashValue,
                   options: options,
               ) {
                return
            }
            // The search surface keys this on the query text; a longer
            // debounce there builds the strip once after typing pauses
            // instead of once per keystroke.
            try? await Task.sleep(for: .milliseconds(isSearchSurface ? 600 : 200))
            guard !Task.isCancelled else { return }
            let isFiltered = model.filters.hasActiveFilters || !searchText.isEmpty
            // Re-filter against this revision's doses first: a filter result
            // left from before the commit can hold a dose it deleted.
            if isFiltered { regroup() }
            let source = isFiltered ? model.filtered : entries
            await timelineModel.rebuild(
                entries: source,
                colors: substanceColors,
                colorMap: substanceColors.colorMap,
                revision: timelineRebuildKey.hashValue,
                options: options,
                hiding: hidden,
                hidingCurves: hiddenCurves,
                cacheable: cacheable,
            )
        }
        .timelineClockTick($clockTick)
        .onChange(of: timelineModel.days.isEmpty) { _, isEmpty in
            guard !isEmpty, !hasOpenedAtNow, grouping == .timeline, !isSearchSurface else { return }
            hasOpenedAtNow = true
            openedAtNowAt = .now
            let viewport = viewportHeight.value
            let split = TimelineOpeningTarget.split(timelineModel.days, viewportHeight: viewport)
            let dayCount = timelineModel.days.count
            let cut = split.map { "\($0.y) pt" } ?? "none"
            Logger.timeline.debug("Journal strip opens: viewport \(viewport, privacy: .public) pt, \(dayCount, privacy: .public) days, cut \(cut, privacy: .public)")
            if split != nil {
                proxy.scrollTo(TimelineOpeningTarget.nowRowID, anchor: .top)
                // The card opens full: a Mac moves the fold on a phaseless
                // scroll, and this one lands after the scroll's offset change.
                Task { headerFold.reset() }
            }
        }
        .onChange(of: timelineModel.builtPreferences) { old, _ in
            // A display option re-laid the strip and moved Now on it: open at
            // Now again, as on first appearance.
            guard old != nil, hasOpenedAtNow, grouping == .timeline, !isSearchSurface,
                  TimelineOpeningTarget.split(timelineModel.days, viewportHeight: viewportHeight.value) != nil
            else { return }
            proxy.scrollTo(TimelineOpeningTarget.nowRowID, anchor: .top)
        }
        .onChange(of: colorSignature) {
            Task {
                await rebuildAll(animated: true)
                model.handOver(in: modelContext)
            }
        }
        .onChange(of: CustomSubstanceStore.shared.revision) {
            Task {
                await rebuildAll(animated: false)
                model.handOver(in: modelContext)
            }
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active, derivesWhenActive else { return }
            derivesWhenActive = false
            Task(name: "Journal derive held back in the background") {
                let revision = DoseLogService.shared.shownRevision
                guard await rebuildAll(animated: false) else { return }
                model.markDerived(logRevision: revision)
                model.handOver(in: modelContext)
            }
        }
        .onChange(of: resolutionSignature) {
            Task(name: "Journal derive under new surroundings") {
                await rebuildAll(animated: false)
                model.handOver(in: modelContext)
            }
        }
        .sheet(isPresented: $showingCalendar) {
            calendarSheet(proxy: proxy)
                .presentationDetents([.medium])
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $showingSubstances) {
            @Bindable var filters = model.filters
            SubstanceFilterSheet(substances: model.substances, selection: $filters.substances)
        }
        .sessionCardActions(cardActions, colors: substanceColors)
    }

    /// How long after opening at Now a change in the pinned header's height
    /// opens the strip at Now again: long enough for a banner that lands
    /// after the first strip, short of a reader's first scroll.
    private static let openingSettleWindow: TimeInterval = 1

    /// The strip opened at Now on a viewport whose pinned header was still
    /// settling: a tip banner landing a moment later grows the header over
    /// the rows. Within ``openingSettleWindow`` of opening, a header that grew
    /// opens the strip at Now again; one that shrank is the card folding
    /// under a reader's scroll, which is left alone. The held
    /// ``viewportHeight`` stays as it was, so the cut the rows were drawn at
    /// stays too and nothing under it jumps.
    private func reopenAtNowIfHeaderSettled(height: CGFloat, proxy: ScrollViewProxy) {
        guard let openedAtNowAt, Date.now.timeIntervalSince(openedAtNowAt) < Self.openingSettleWindow,
              height < viewportHeight.value - 1, grouping == .timeline, !isSearchSurface
        else { return }
        let viewport = viewportHeight.value
        let split = TimelineOpeningTarget.split(timelineModel.days, viewportHeight: viewport)
        let cut = split.map { "\($0.y) pt" } ?? "none"
        Logger.timeline.debug("Journal strip header settled: viewport \(viewport, privacy: .public) → \(height, privacy: .public) pt, cut \(cut, privacy: .public)")
        guard split != nil else { return }
        proxy.scrollTo(TimelineOpeningTarget.nowRowID, anchor: .top)
    }

    /// Over the timeline, the filter bar and My Meds stay pinned under the
    /// navigation bar while the strip scrolls beneath them, the way Calendar
    /// pins its all-day events over the hours: the strip opens at Now, and
    /// the projected hours above Now would otherwise push the card off the
    /// first screen. The day list keeps them as its first rows.
    private var pinsHeader: Bool {
        grouping == .timeline && !isSearchSurface
    }

    @ViewBuilder
    private var pinnedHeader: some View {
        if pinsHeader {
            VStack(spacing: 0) {
                if model.filters.hasActiveFilters {
                    filterBar
                }
                TimelineCurvesTipBanner(
                    hasEntries: !entries.isEmpty,
                    pkCurves: prefs.$pkCurves,
                    showsAxis: prefs.$showsAxis,
                )
                MyMedsCard(substanceColors: substanceColors, fold: headerFold)
                    .ownRecordsOnly()
                    .rebuildsEachJournalDay()
                    .padding(.rowStandard)
            }
        }
    }

    private var filterBar: some View {
        JournalActiveFilterBar(filters: model.filters)
    }

    /// The Journal's rows, shared by both containers.
    @ViewBuilder
    private func rows(activeStates: [ActiveSubstanceState], activeID: UUID?) -> some View {
        // Active-filter summary — the funnel's accent fill alone says *that*
        // something is filtered; this strip says *what*, chip-per-value, each
        // removable in place. It only exists while filtering, so the common
        // (unfiltered) case pays no standing row for it. Over the timeline it
        // is pinned instead (``pinnedHeader``).
        if !isSearchSurface, !pinsHeader, model.filters.hasActiveFilters {
            filterBar
                .listRowInsets(.rowFlush)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }

        if !isSearchSurface {
            ShareArrivedBanner()
                .listRowInsets(.rowStandard)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }

        if !isSearchSurface {
            TogetherQuestionBanner()
                .listRowInsets(.rowStandard)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }

        // The daily meds front door — today's checklist, tap to log.
        // Renders nothing while the
        // user has no meds, so a recreational-only journal never sees it.
        if !isSearchSurface, !pinsHeader {
            MyMedsCard(substanceColors: substanceColors)
                .ownRecordsOnly()
                .rebuildsEachJournalDay()
                .listRowInsets(.rowStandard)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }

        // The state card: what's active right now, as a compact live
        // status (dose · ROA · phase · countdown). Tapping opens the Timeline
        // at Now, under the Journal's filters. The feed reads plan (My Meds)
        // → state (Active Now) → log (History).
        if showActiveHero {
            ActiveNowCard(
                states: activeStates,
                entries: entries,
                colors: substanceColors,
                colorMap: model.colorMap,
                onTap: {
                    navigator.openRecord(.timeline, besideList: opensRecordsBesideList)
                },
            )
            .listRowInsets(.rowStandard)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        // No "History" label — the plan/state cards sit above, and the
        // dated day headers below (Today, Yesterday, July 20…) already
        // read as the record.

        // Main content
        switch grouping {
        case .byDay: sessionGroupedContent(activeID: activeID)
        case .timeline: timelineContent
        case .grouped:
            switch groupKey {
            case .substance: JournalSubstanceSections(model: model)
            case .category: JournalCategorySections(model: model)
            }
        }
    }

    /// The Timeline grouping keeps its 400-odd day slices in a `List`, whose
    /// collection view recycles the cells that scroll away. The Days and
    /// Grouped views show a windowed dozen rows, so they sit in one lazy
    /// stack instead: one hosting view and one layout pass for the visible
    /// rows, where a `List` gives every cell its own.
    @ViewBuilder
    private func container(@ViewBuilder content: () -> some View) -> some View {
        if grouping == .timeline {
            List {
                content()
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            #if canImport(UIKit)
                .listSectionSpacing(.custom(2))
            #endif
        } else {
            ScrollView {
                LazyVStack(spacing: Spacing.xl) {
                    content()
                }
                .padding(.horizontal, Spacing.xxl)
            }
        }
    }

    /// The List is recreated (scroll reset, fresh rows) when the view changes;
    /// the Grouped key is part of that identity, the other views ignore it.
    private var listIdentity: String {
        grouping == .grouped ? "\(grouping.rawValue)|\(groupKey.rawValue)" : grouping.rawValue
    }

    private var timelineRebuildKey: String {
        "\(grouping.rawValue)|\(DoseLogService.shared.shownRevision)|\(CustomSubstanceStore.shared.revision)|\(prefs.layoutSignature)|\(dayBoundaryHour)|\(dynamicTypeSize)|\(searchText)|\(model.filters.signature)|\(hidesSupplements)|\(hidesMeds)|\(hiddenTimelineRaw)|\(clockTick)|\(resolutionSignature)"
    }

    /// What every title, curve label and dose intensity was resolved under
    /// besides the log, the colors and the custom substances
    /// (``JournalModel/Surroundings``), read from the observed state each part
    /// lives in, so a change to any of them re-runs this body and starts a
    /// derive and a strip rebuild: the body weight, the source order, Library
    /// Mode (a substance's name or its local brand) and the custom units. The
    /// English-names and language switches rebuild the whole tab tree
    /// (`ContentView`'s `RootIdentity`), and with it this view.
    private var resolutionSignature: String {
        let profile = UserProfileStore.shared
        let sources = SubstanceStore.shared.enabledSourceOrder.joined(separator: ",")
        return "\(profile.effectiveWeightKg)|\(sources)|\(profile.libraryMode.rawValue)|\(CustomUnitStore.shared.signature)"
    }

    /// The Timeline grouping rendered as list rows — the same continuous
    /// strip the pushed timeline screen draws (day pills float over each
    /// slice), under the pinned meds card; the strip's display options live
    /// in the toolbar's ``JournalFilterMenu``. The slice holding Now is drawn
    /// as two rows cut above Now, so the list can open at Now
    /// (``TimelineOpeningTarget/split(_:viewportHeight:)``); each row renders
    /// only its own vertical band (`yRange`), sized to that exact band.
    private var timelineContent: some View {
        let split = isSearchSurface ? nil : TimelineOpeningTarget.split(timelineModel.days, viewportHeight: viewportHeight.value)
        return ForEach(timelineModel.days) { day in
            if let split, split.id == day.id, split.y > 0, split.y < day.totalHeight {
                timelineRow(day, yRange: 0 ..< split.y)
                    .id(day.date)
                timelineRow(day, yRange: split.y ..< day.totalHeight)
                    .id(TimelineOpeningTarget.nowRowID)
            } else {
                timelineRow(day)
                    .id(day.date)
            }
        }
    }

    private func timelineRow(_ day: TimelineDayLayout, yRange: Range<CGFloat>? = nil) -> some View {
        TimelineDayContent(day: day, yRange: yRange)
            .equatable()
            .listRowInsets(.rowFlush)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Scroll the day list to the selected calendar date. Switches to the Days
    /// grouping if needed (the Timeline grouping scrolls in place), then
    /// targets the nearest rendered day at or before the tapped date (the
    /// list is newest-first), falling back to the oldest.
    private func jump(to date: Date, proxy: ScrollViewProxy) {
        if grouping == .timeline {
            let target = Calendar.current.startOfDay(for: date)
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard let day = timelineModel.days.first(where: { $0.date <= target })
                    ?? timelineModel.days.last else { return }
                withAnimation {
                    proxy.scrollTo(day.date, anchor: .top)
                }
            }
            return
        }
        if grouping != .byDay {
            chosenGrouping = .byDay
            regroup()
        }
        let target = Calendar.current.startOfDay(for: date)
        // The Day list is windowed, so an older target may not be built yet —
        // grow the window page by page until it reaches back past the target
        // (or the whole history is materialized). A deliberate calendar jump can
        // afford the rebuilds; everyday scrolling never hits this.
        while model.hasMoreSessions, (model.sessionDays.last?.date ?? .distantFuture) > target {
            model.growSessionWindow()
            regroup()
        }
        // Only days that actually put rows on screen are valid scroll targets —
        // a day holding just the (excluded) live session renders nothing.
        let activeID = activeSessionCard(states: ActiveSessionManager.shared.activeSubstanceStates)?.id
        let rendered = model.sessionDays.filter { day in day.sessions.contains { $0.id != activeID } }
        guard let day = rendered.first(where: { $0.date <= target }) ?? rendered.last else { return }
        // Let the sheet dismissal (and a possible grouping switch, which
        // recreates the List via `.id(grouping)`) settle before scrolling.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation {
                proxy.scrollTo(day.id, anchor: .top)
            }
        }
    }

    // MARK: - Session Grouped Content

    /// Sessions grouped under day headers — the Journal's primary view. Each day
    /// is a `Section`; its rows are the sessions that started that day, newest
    /// first. A maintenance session (only background meds) renders as a compact
    /// row; everything else is a full card with a mini per-session timeline.
    @ViewBuilder
    private func sessionGroupedContent(activeID: UUID?) -> some View {
        JournalDaySections(
            days: model.sessionDays,
            colorMap: model.colorMap,
            activeID: activeID,
            actions: cardActions,
        )
        // Load-more sentinel: when the last built day scrolls into view, pull
        // in the next page of older sessions. Removed once the whole history
        // is materialized (`hasMoreSessions == false`).
        if model.hasMoreSessions {
            Color.clear
                .frame(height: 1)
                .listRowInsets(.rowFlush)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .onAppear { loadMoreSessions() }
        }
    }

    // MARK: - Empty State

    /// The list is empty only because Hidden Classes hides what was logged.
    /// Read only while the empty state shows.
    private var hidesEveryEntry: Bool {
        !hiddenCategories.isEmpty && !entries.isEmpty
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                searchText.isEmpty && !model.filters.hasActiveFilters ? "No Entries" : "No Results",
                systemImage: searchText.isEmpty && !model.filters.hasActiveFilters ? "pill" : "magnifyingglass",
            )
        } description: {
            Text(
                model.filters.hasActiveFilters ? "Try adjusting your filters." :
                    !searchText.isEmpty ? "Try a different search term." :
                    hidesEveryEntry ? "Every entry is in a class hidden in Settings ▸ Journal." :
                    "Tap + to log your first entry.",
            )
        } actions: {
            if isSearchSurface, !searchText.isEmpty, let onSwitchToLibrary {
                Button("Search Library instead", action: onSwitchToLibrary)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Calendar Sheet

    private func calendarSheet(proxy: ScrollViewProxy) -> some View {
        NavigationStack {
            JournalCalendarView(
                entries: entries,
                hiddenCategories: hiddenCategories,
                onSelectDate: { date in
                    showingCalendar = false
                    jump(to: date, proxy: proxy)
                },
            )
            .navigationTitle("Jump to Date")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { showingCalendar = false } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
    }
}

// MARK: - Toolbar Menus

/// The rows of the Journal options popover that act *after* it closes. A sheet
/// can't be presented while the popover is still up (the root is already
/// presenting), so the popover records the choice, dismisses, and the button
/// fires it once the dismissal settles.
enum JournalMenuAction {
    case jumpToDate
    case myMeds
    case skins
    case settings
    case help
}

private struct TimelineCurvesTipBanner: View {
    let hasEntries: Bool
    @Binding var pkCurves: Bool
    @Binding var showsAxis: Bool

    @State private var tips = ContextualTipStore.shared

    var body: some View {
        if tips.shouldShowTimelineCurves(
            isTimelineGrouping: true,
            hasEntries: hasEntries,
            pkCurvesEnabled: pkCurves,
            showsAxis: showsAxis,
        ) {
            ContextualTipBanner(
                tip: .timelineCurves,
                onAction: {
                    pkCurves = true
                    showsAxis = true
                    tips.dismiss(.timelineCurves)
                },
                onDismiss: {
                    tips.dismiss(.timelineCurves)
                },
            )
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.md)
            .themeCard()
            .padding(.rowStandard)
        }
    }
}
