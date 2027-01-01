import SwiftData
import SwiftUI
import WidgetKit

#if canImport(UIKit)
    import UIKit
#endif

/// Thin wrapper that pins the recent-history window before building the screen.
///
/// ``QuickLogView`` holds a `@Query` over `DoseEntry` for its recency-derived
/// surfaces (today's active-percent badges, recent tags/locations). That query
/// must be **bounded**: the full dose table is years of rows the quick-log
/// screen never needs, and loading it on every open would keep the whole
/// history resident and make each consumer pay O(history). A `@Query` predicate can't
/// call `Date.now`/`addingTimeInterval`, so the cutoff is computed here as plain
/// `@State` and handed to the screen, which builds its `@Query` from it in
/// `init`. (Re-initializing the screen with a new cutoff preserves its `@State`
/// — view identity is stable — so even a refreshed cutoff never drops a staged
/// tray; but a sheet is short-lived, so one capture at present is enough.)
struct QuickLogSheet: View {
    var prestagedRoutine: String?
    /// Canonical name of a substance to stage (with its editor open) on present.
    var prefillSubstance: String?
    /// A complete dose for `prefillSubstance` — the box scanner's hand-off.
    var prefillDose: DosePrefill?
    /// The route to stage `prefillSubstance` on, in place of its default.
    var prefillRoute: RouteOfAdministration?

    /// Days of dose history the quick-log surfaces treat as "recent". Must
    /// exceed the longest plausible "still-active PK badge" horizon: a dose
    /// older than this shows no active-percent badge, which is correct — its
    /// body load has long since decayed below the badge's 5% floor. 120 days
    /// clears even long-half-life substances (fluoxetine ≈ 70 days to a 5% load)
    /// with margin, while keeping the resident array small.
    private static let recentWindowDays: TimeInterval = 120

    /// Captured once when the sheet's state first initializes (a fresh sheet per
    /// present), so the window doesn't drift mid-session. A few hours of drift
    /// across a 120-day window is irrelevant, so it never needs refreshing.
    @State private var cutoff = Date.now.addingTimeInterval(-recentWindowDays * 86_400)

    var body: some View {
        QuickLogView(
            prestagedRoutine: prestagedRoutine,
            prefillSubstance: prefillSubstance,
            prefillDose: prefillDose,
            prefillRoute: prefillRoute,
            historyCutoff: cutoff,
        )
    }
}

struct QuickLogView: View {
    /// Stage this routine's items into the tray on open — the landing state
    /// for a routine-reminder notification tap (`piru://quicklog?routine=`).
    var prestagedRoutine: String?

    /// Stage this substance (canonical name) as a draft on open, with its dose
    /// editor expanded on the library's reference dose — the landing state for
    /// the "Log" button on a substance's detail screen
    /// (`piru://quicklog?substance=`).
    var prefillSubstance: String?
    /// With `prefillSubstance`, stage it as this complete dose rather than an
    /// empty draft.
    var prefillDose: DosePrefill?
    /// With `prefillSubstance`, stage it on this route rather than the
    /// substance's default (`piru://quicklog?route=`, dose.wiki's route tab).
    var prefillRoute: RouteOfAdministration?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// Recent dose history only (since ``historyCutoff``), newest-first — every
    /// consumer (`rebuildEntryDerived`, the notification check) relies on the
    /// reverse-chronological order and needs no more than this window. Built in
    /// `init` because a `#Predicate` can't compute the cutoff itself.
    @Query private var allEntries: [DoseEntry]

    @Query private var substanceColors: [SubstanceColor]
    @Query(sort: \DailyDoseItem.sortOrder) private var dailyDoseItems: [DailyDoseItem]
    @Query(sort: [SortDescriptor(\FavoriteSubstance.sortOrder), SortDescriptor(\FavoriteSubstance.createdAt, order: .reverse)]) private var favorites: [FavoriteSubstance]
    @Query private var quickLogDoses: [QuickLogDose]

    @AppStorage(.quickLogFixedOrder) private var quickLogFixedOrder

    @State private var searchText = ""
    @State private var showCustomForm = false
    @State private var showEditSheet = false
    @State private var showScanner = false
    @State private var confirmingDiscard = false
    @State private var isDismissing = false

    /// Staged-but-uncommitted doses. Tapping a chip stages it here; the dock
    /// (the screen's single bottom surface) is the commit surface for one dose
    /// or a whole stack.
    @State private var tray = DoseTrayModel()

    /// The dock is in search mode: field focused, results render inside the
    /// dock sheet. Entered by focusing the dock's pinned field or the tray's
    /// "Add another…"; exits on cancel, on staging a result, or when the dock
    /// is dragged below its tallest detent. Shared with ``QuickLogDock``,
    /// which owns the keyboard focus that drives it.
    @State private var searchActive = false

    /// The dock sheet is mounted for the lifetime of the cover. Requested
    /// from the first body evaluation so it presents *with* the cover's own
    /// transition rather than popping in afterwards.
    @State private var dockPresented = true

    /// Set the instant the tray commits: the sheet is dismissing, so the
    /// revision-keyed derived-cache rebuild — which the commit itself triggers —
    /// would be pure wasted main-thread time during the slide-down.
    @State private var isCommitted = false

    /// Measured height of the cover — bounds the dock's compact detent.
    @State private var containerHeight: CGFloat = 0
    /// The dock's live height, which the cards scroll clear of.
    @State private var dockGeometry = DockSheetGeometry()

    /// Every derived dataset the screen renders lives on this `@Observable`
    /// model, not inline on the view struct. Storing the (array-of-`Substance`)
    /// caches on the value-type view made every `body` pass deep-copy the whole
    /// dataset — `initializeWithCopy` dominated a 784 ms first-render trace; the
    /// reference-typed model drops the view's stored surface to a few flags.
    @State private var content = QuickLogContentModel()

    init(
        prestagedRoutine: String? = nil,
        prefillSubstance: String? = nil,
        prefillDose: DosePrefill? = nil,
        prefillRoute: RouteOfAdministration? = nil,
        historyCutoff: Date,
    ) {
        self.prestagedRoutine = prestagedRoutine
        self.prefillSubstance = prefillSubstance
        self.prefillDose = prefillDose
        self.prefillRoute = prefillRoute
        // The windowed @Query closes over the init parameter — see QuickLogSheet
        // for the cutoff's meaning.
        _allEntries = Query(
            FetchDescriptor(
                predicate: #Predicate<DoseEntry> { $0.timestamp >= historyCutoff },
                sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
            ),
            transaction: Transaction(animation: nil),
        )
    }

    // MARK: - Favorites

    /// Pre-`sortOrder` favorites are all 0 — stamp them with their current
    /// display order (newest first) exactly once, so
    /// reordering has distinct positions to work with.
    private func seedFavoriteOrderIfNeeded() {
        guard favorites.count > 1, favorites.allSatisfy({ $0.sortOrder == 0 }) else { return }
        for (index, favorite) in favorites.sorted(by: { $0.createdAt > $1.createdAt }).enumerated() {
            favorite.sortOrder = index
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            page
                .task {
                    // Wait for the launch prewarm so the card lookups below land on
                    // the warm batch cache instead of cold per-substance SQL (returns
                    // immediately if already loaded; the rebuild is then cheap enough
                    // not to block the present animation).
                    await SubstanceStore.loaded()
                    QuickLogManager.seedIfNeeded(history: allEntries, context: modelContext)
                    seedFavoriteOrderIfNeeded()
                    content.rebuildColorLookup(substanceColors: substanceColors)
                    // Cards first: `rebuildEntryDerived` scopes its per-substance PK
                    // badge work to the *displayed* set (favorites + the 10 recents),
                    // so the card caches must exist before it runs.
                    content.rebuildCards(quickLogDoses: quickLogDoses, favorites: favorites)
                    content.rebuildEntryDerived(allEntries: allEntries, dailyDoseItems: dailyDoseItems)
                    content.markLoaded()
                    if let prestagedRoutine {
                        stageRoutine(named: prestagedRoutine)
                    }
                    if prefillSubstance != nil || prefillDose != nil {
                        await stagePrefill(named: prefillSubstance)
                    }
                    #if DEBUG
                        if let query = ScreenshotTour.takeStagedDockSearch() {
                            stageTopRecent(matching: query)
                        }
                    #endif
                }
                .task(id: quickLogDoses.count) {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                    content.rebuildCards(quickLogDoses: quickLogDoses, favorites: favorites)
                }
                // A logged dose or custom-substance rename changes both cards and
                // history-derived caches — refresh off the body, keyed on the
                // dose-log revision (one observed Int; hashing `allEntries` here
                // would subscribe this body to every field of every entry).
                .task(id: DoseLogService.shared.shownRevision) {
                    guard content.hasLoaded, !isCommitted else { return }
                    content.rebuildCards(quickLogDoses: quickLogDoses, favorites: favorites)
                    content.rebuildEntryDerived(allEntries: allEntries, dailyDoseItems: dailyDoseItems)
                }
                // Renaming or relabeling a custom substance must update Previous
                // Substances cards immediately so they agree with tray warnings.
                .onChange(of: CustomSubstanceStore.shared.revision) {
                    guard content.hasLoaded, !isCommitted else { return }
                    content.rebuildCards(quickLogDoses: quickLogDoses, favorites: favorites)
                    content.rebuildEntryDerived(allEntries: allEntries, dailyDoseItems: dailyDoseItems)
                }
                .onChange(of: substanceColors.count) {
                    content.rebuildColorLookup(substanceColors: substanceColors)
                    content.rebuildCards(quickLogDoses: quickLogDoses, favorites: favorites)
                }
                // Keyed on names, not count — a reorder changes order only.
                .onChange(of: favorites.map(\.substance)) { content.rebuildFavorites(favorites: favorites) }
                // Routine pills depend on the routine rows + daily items; refresh
                // the cache when either is edited (the Manage Routines sheet).
                .onChange(of: routineSignature) { content.rebuildDailyGroups(dailyDoseItems: dailyDoseItems) }
                // The search runs in a leaf, and this body never reads
                // `searchText`'s value — only passes `$searchText` on. One read
                // here re-runs this whole body per keystroke: the toolbar, the
                // routine signature over every My Meds item, and the dock sheet's
                // presentation update.
                .background(QuickLogLibrarySearch(searchText: $searchText, content: content))
                // The guided tour's steps in here: type a name, stage it, close unsaved.
                .background(TourQuickLogDriver(
                    searchText: $searchText,
                    searchActive: $searchActive,
                    isTrayEmpty: { tray.isEmpty },
                    stage: { await stagePrefill(named: $0, focusesAmount: false) },
                    close: dismissQuickLog,
                ))
            #if os(Android)
                .background(QuickLogCombinationObserver(content: content))
            #endif
        }
    }

    private var usesSplitLayout: Bool {
        #if os(macOS)
            true
        #elseif os(iOS)
            horizontalSizeClass == .regular
        #else
            false
        #endif
    }

    /// The screen under the shared data plumbing: in compact width the card list
    /// a detented dock floats over; on wide surfaces (macOS, iPad regular width,
    /// unfolded iPhone Duo) one two-pane layout holding the cards, search, and
    /// staged tray side by side (``QuickLogSplitLayout``).
    @ViewBuilder
    private var page: some View {
        #if os(macOS)
            QuickLogSplitLayout(
                tray: tray,
                content: content,
                searchText: $searchText,
                showCustomForm: $showCustomForm,
                showEditSheet: $showEditSheet,
                showScanner: $showScanner,
                onCommit: commitTray,
            )
        #else
            #if os(iOS)
                if usesSplitLayout {
                    QuickLogSplitLayout(
                        tray: tray,
                        content: content,
                        searchText: $searchText,
                        showCustomForm: $showCustomForm,
                        showEditSheet: $showEditSheet,
                        showScanner: $showScanner,
                        onCommit: commitTray,
                    )
                } else {
                    compactPage
                }
            #else
                compactPage
            #endif
        #endif
    }

    #if !os(macOS)
        private var compactPage: some View {
            ScrollView {
                // The scroll content is a closure-free child, so a re-run of
                // this body doesn't cascade into every card.
                // See ``QuickLogCardList``.
                QuickLogCardList(content: content, tray: tray)
                    .padding(.horizontal)
                    .padding(.top, Spacing.xs)
            }
            // Staging haptics live in a leaf, not this body: reading the tick
            // counters here would re-run the whole `QuickLogView.body` on
            // every stage/increment.
            .modifier(DockClearance(geometry: dockGeometry))
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { dockGeometry.requestMinimize() }
            }
            .background(StagingHaptics(tray: tray))
            #if canImport(UIKit)
                .background(CoverAccessibilityUnmasker())
            #endif
                // With the cover's modal flag cleared (see the unmasker), nothing
                // at the window level masks this content while a sheet is stacked
                // on the dock — VoiceOver could wander into elements the sheet
                // blocks from touch. Hide the cover content whenever a nested
                // sheet is up. (Sheets presented from deep inside the dock — the
                // drink preset manager, find-a-place — are the dock's own overlay
                // problem and don't expose this layer.)
                .accessibilityHidden(showEditSheet || showCustomForm || showScanner || navigator.sheetStack.count > 1)
                .scrollDismissesKeyboard(.interactively)
                .skinBackdrop()
                .navigationTitle("Log")
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        #if os(iOS)
                            // On compact iOS the dock occupies the cover's only
                            // presentation slot: presenting a confirmation dialog
                            // directly on the cover dismisses the dock sheet and
                            // leaves it gone if discard is canceled. Host the
                            // discard dialog on `DockSheetHost` instead.
                            Button {
                                if tray.isEmpty {
                                    dismissQuickLog()
                                } else {
                                    confirmingDiscard = true
                                }
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel(Text("Close"))
                        #else
                            SheetCloseButton(discardTitle: tray.isEmpty ? nil : "Discard Entries") {
                                dismissQuickLog()
                            }
                        #endif
                    }
                    // One standard Edit action, text-labeled per the HIG ("Edit"
                    // is the canonical hard-to-symbolize action) — one sheet for
                    // everything editable here: routines & prescriptions, the
                    // favorites order, and the "Keep Order" toggle. Those are the
                    // owner's own journals' to keep, never a linked profile's.
                    if !directory.showsLinkedProfile {
                        ToolbarItem(placement: .platformTopBarTrailing) {
                            Button("Edit") {
                                showEditSheet = true
                            }
                            .accessibilityLabel("Edit routines and favorites")
                        }
                    }
                }
            #if os(iOS)
                // The staging dock: a native detented sheet over compact covers
                // only (regular width uses ``QuickLogSplitLayout`` instead).
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { newValue in
                    containerHeight = newValue
                }
                .sheet(isPresented: $dockPresented, onDismiss: {
                    if !isCommitted, !isDismissing {
                        dockPresented = true
                    }
                }) {
                    DockSheetHost(
                        tray: tray,
                        content: content,
                        containerHeight: containerHeight,
                        geometry: dockGeometry,
                        searchText: $searchText,
                        searchActive: $searchActive,
                        showCustomForm: $showCustomForm,
                        showEditSheet: $showEditSheet,
                        showScanner: $showScanner,
                        onCommit: commitTray,
                        confirmingDiscard: $confirmingDiscard,
                        onDiscard: dismissQuickLog,
                    )
                }
            #endif
        }
    #endif

    private func dismissQuickLog() {
        isDismissing = true
        navigator.dismiss()
    }

    // MARK: - Daily routine

    /// Cheap change-signature for the group pills' inputs (tiny N), used to
    /// invalidate `cachedDailyGroups` on an in-place edit from the My Meds
    /// hub. Every field the groups copy or group by keys it, since the pills
    /// read value snapshots rather than the live models. The row identity
    /// keys it too, so a med deleted and re-inserted with identical fields (a
    /// restore, an import) still rebuilds the cache off the new rows.
    private var routineSignature: [RoutineSignatureRow] {
        dailyDoseItems.map { item in
            let times = item.reminderTimesMinutes.map(String.init).joined(separator: ",")
            let days = item.frequencyDays.map(String.init).joined(separator: ",")
            let dose = "\(item.substance)|\(item.productName ?? "")|\(item.route.rawValue)|\(item.amount)|\(item.unit)|\(item.isBackgroundMed)"
            let schedule = "\(times)|\(item.isQuiet)|\(item.isAsNeeded)|\(item.maxPerDay ?? -1)|\(item.frequencyRaw)|\(item.frequencyIntervalDays)|\(days)|\(item.startDate.timeIntervalSinceReferenceDate)"
            return RoutineSignatureRow(id: item.persistentModelID, fields: "\(dose)|\(schedule)|\(item.sortOrder)")
        }
    }

    private struct RoutineSignatureRow: Equatable {
        let id: PersistentIdentifier
        let fields: String
    }

    /// The doses of today's journal day, the day My Meds checks slots off on.
    private var todayEntries: [DoseEntry] {
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: .now, boundaryHour: boundaryHour)
        // Newest first, so the scan stops at the first dose before today.
        return Array(allEntries.prefix { $0.journalDay(in: calendar, boundaryHour: boundaryHour) >= today })
    }

    private func stagedQuantity(_ item: DailyDoseItem) -> Int {
        tray.quantity(substance: item.substance, productName: item.productName, route: item.route, amount: item.amount, unit: item.unit)
    }

    /// Stage the named routine's items not yet taken today (idempotent) — the
    /// landing state for a reminder-notification tap. With every one taken,
    /// quick log opens with nothing new staged.
    private func stageRoutine(named name: String) {
        // `name` is a MedTimeGroup slug ("morning") from a reminder deep link.
        guard let group = MedTimeGroup(slug: name) else { return }
        let items = MedTimeGroup.membersToStage(of: group, items: dailyDoseItems, todayEntries: todayEntries)
        guard !items.isEmpty else { return }
        withAnimation(.snappy) {
            for item in items where stagedQuantity(item) == 0 {
                stageDailyItem(item)
            }
        }
    }

    /// Stage what the opener already knows. The tray-wide fields come first —
    /// time, stomach and tags belong to the tray, so they apply even when
    /// `name` resolves to nothing. Then `name` stages as a complete dose when
    /// an amount is known (a scanned box, a link, the Start Dose Log action),
    /// else as a draft — the path a search hit takes ("Add & edit"): the
    /// reference dose for the route is seeded and the editor opens, so the
    /// sheet lands on the dose the user came to enter rather than on the card
    /// list. A brand typed as the name stays on the row as its product, the way
    /// the search row keeps it. No row for an unknown name.
    /// `focusesAmount` off keeps the keyboard down, for the guided tour, whose
    /// card would sit under it.
    private func stagePrefill(named name: String?, focusesAmount: Bool = true) async {
        if let time = prefillDose?.time {
            tray.time = .custom(time)
        }
        if let meal = prefillDose?.meal {
            tray.meal = meal
        }
        if let tags = prefillDose?.tags {
            tray.tags.formUnion(tags)
        }
        guard let name else { return }
        if let combination = CustomSubstanceStore.shared.combination(named: name) {
            // A combination stages one row per component; the amount counts
            // units of the product (two co-codamol), never milligrams — or,
            // for a liquid, milliliters of it. A liquid opened with no amount
            // lands on its volume field.
            withAnimation(.snappy) {
                if combination.isLiquidCombination {
                    let volume = CombinationComponent.volumeML(for: prefillDose?.amount)
                    tray.stage(combination: combination, volumeML: volume, colorLookup: content.cachedColorLookup)
                    if prefillDose?.amount == nil { tray.openVolume(ofCombination: combination.name) }
                } else if combination.isWeightCombination {
                    let weight = CombinationComponent.measuredAmount(for: prefillDose?.amount)
                    tray.stage(combination: combination, measuredQuantity: weight, colorLookup: content.cachedColorLookup)
                    if prefillDose?.amount == nil { tray.openVolume(ofCombination: combination.name) }
                } else {
                    let quantity = CombinationComponent.units(for: prefillDose?.amount)
                    tray.stage(combination: combination, quantity: quantity, colorLookup: content.cachedColorLookup)
                }
                if let note = prefillDose?.note {
                    for index in tray.staged.indices where tray.staged[index].combinationName == combination.name {
                        tray.staged[index].note = note
                    }
                }
            }
            return
        }
        guard let named = await SubstanceLibrary.resolveNamed(name) else { return }
        let substance = named.substance
        let route = prefillRoute ?? named.esterRoute ?? substance.defaultRoute
        let unit = prefillDose?.unit ?? substance.unit(for: route, saltForm: named.saltForm)
        let productName = prefillDose?.productName ?? named.productName
        let tint = SubstancePalette.tint(for: substance.name, tintMap: content.cachedColorLookup)
        withAnimation(.snappy) {
            if let amount = prefillDose?.amount {
                tray.stage(
                    substance: substance.name,
                    route: route,
                    amount: amount,
                    unit: unit,
                    tint: tint,
                    librarySubstance: substance,
                    productName: productName,
                    saltForm: named.saltForm,
                )
            } else {
                tray.stageDraft(
                    substance: substance.name,
                    route: route,
                    unit: unit,
                    tint: tint,
                    librarySubstance: substance,
                    productName: productName,
                    saltForm: named.saltForm,
                    focusesAmount: focusesAmount,
                )
            }
            if let note = prefillDose?.note,
               let index = tray.staged.lastIndex(where: { $0.substanceName == substance.name && $0.route == route }) {
                tray.staged[index].note = note
            }
        }
    }

    #if DEBUG
        /// The screenshot tour's dock search: stages the recent card `query`
        /// finds the way tapping its search row does (its newest chip, its
        /// product), opens the row's editor as finishing a search does, and
        /// leaves the query in the field.
        private func stageTopRecent(matching query: String) {
            let needle = query.lowercased()
            guard let card = content.cachedCards.first(where: { card in
                card.substanceName.lowercased().contains(needle)
                    || card.title?.lowercased().contains(needle) == true
                    || card.productName?.lowercased().contains(needle) == true
            }), let group = card.routes.first, let chip = group.doses.first else {
                print("ScreenshotTour: no recent card matches '\(query)'")
                return
            }
            withAnimation(.snappy) {
                tray.stage(
                    substance: card.substanceName,
                    route: group.route,
                    amount: chip.amount,
                    unit: chip.unit,
                    tint: card.tint,
                    librarySubstance: group.librarySubstance,
                    productName: group.stageProductName,
                )
                if let newest = tray.staged.last {
                    tray.expandedItemIDs = [newest.id]
                }
            }
            searchText = query
        }
    #endif

    private func stageDailyItem(_ item: DailyDoseItem) {
        tray.stage(dailyItem: item, colorLookup: content.cachedColorLookup)
    }

    // MARK: - Actions

    /// Commit every staged dose at the tray's shared time, stamping the
    /// tray-wide tags and location. One entry per staged item — a count of
    /// 2 × 150 mg commits as a single 300 mg entry, which is PK-equivalent
    /// under linear superposition.
    private func commitTray() {
        guard tray.isCommittable else { return }
        isCommitted = true

        // Snapshot everything the writes need *before* dismissing. The view's
        // `@State` tray and `@Query` results start tearing down the instant we
        // dismiss, so reading them inside the deferred block would be racy.
        let stagedItems = tray.staged
        let timeSpan = tray.time.resolvedSpan()
        let sharedTime = timeSpan.start
        let sharedEndTime = timeSpan.end
        let tags = Array(tray.tags)
        let location = tray.location
        let meal = tray.meal
        let fixedOrder = quickLogFixedOrder
        let context = modelContext
        let recentEntries = Array(allEntries)
        let colors = Array(substanceColors)
        let recipientID = tray.takeRecipient()
        // Who is in the live session now, not when the sheet opened: a session can end while it is open.
        tray.inSession = TrayCompanions.inSession(at: tray.time, context: context)
        // The With chip shows only while the doses go into the journal on screen (no recipient);
        // picks made before For named someone else were hidden, even if that journal can't be opened.
        let together = recipientID == nil ? tray.takeTogether() : []

        // The success haptic + dismiss fire *first*, on this runloop, so the
        // sheet starts sliding away immediately. (Haptic played directly
        // because the sheet tears down before a `sensoryFeedback` trigger
        // would fire.) Quick-log completes a flow, so clear the whole chain.
        PlatformHaptics.success()
        navigator.dismissAll()

        // Tier 1 — next runloop tick: the work that makes the dose *appear*
        // and persist (inserts, session assignment, color, active-session
        // update, one save). Deferred a tick so it doesn't block the
        // dismissal's first frame, but kept prompt so the journal behind the
        // sheet shows the dose as the sheet slides away — no pop-in.
        Task {
            // The For chip's choice, or the journal on screen. Someone else's
            // doses join a session linked to the live one here.
            let recipient = recipientID.flatMap { DoseRecipient.other($0) }
                ?? .active(context: context, colors: colors, recentEntries: recentEntries)
            // Only a session this device may change takes the link: in a linked profile, the owner's own.
            let liveSession = recipient.isActive
                ? nil : ActiveSessionManager.shared.liveSession(in: context).flatMap { $0.isEditableHere ? $0 : nil }
            var batch: [(entry: DoseEntry, substance: Substance?)] = []
            var curation: [QuickLogManager.LoggedDose] = []

            for item in stagedItems {
                let entry = item.makeEntry(
                    timestamp: sharedTime,
                    endTime: sharedEndTime,
                    tags: tags,
                    meal: meal,
                    location: location,
                )
                batch.append((entry, item.librarySubstance))

                // Record each component's chip amount (not the merged total) so
                // the curated list floats the chips the user actually tapped,
                // without minting a chip for every sum. Daily routine items keep
                // their own surface and don't mint quick-log chips; an unknown
                // amount tapped no chip and mints none, unless it was taken by
                // level ("Usual vape"). A combination product's components mint
                // none either: the product has its own card.
                if !item.isFromDailySet, !item.isUnknownAmount || item.relativeAmount != nil, item.combinationName == nil {
                    for component in item.components {
                        curation.append(QuickLogManager.LoggedDose(item, amount: component.amount))
                    }
                }
            }

            let createdEntries = batch.map(\.entry)
            recipient.log(
                batch,
                liveSession: liveSession,
                together: recipient.isActive ? together : [],
                beforeSave: {
                    // Curated-list maintenance is a site-specific immediate bit
                    // (it records the chips the user actually tapped), kept
                    // prompt so a reopened tray reflects them right away.
                    // Mutations only — the batch's single save commits doses
                    // and chips together, so the per-save `@Query` invalidation
                    // storm fires once, not twice.
                    QuickLogManager.record(curation, fixedOrder: fixedOrder, context: recipient.context, save: false)
                },
                // Tier 2 — after the dismissal animation: the wellness
                // notifications; running them now would drop frames during the
                // slide-down, and none of it is visible until the next
                // quick-log open or a widget refresh.
                deferredBookkeeping: {
                    for entry in createdEntries {
                        DoseNotificationManager.doseLogged(entry: entry, recentEntries: recipient.recentEntries)
                    }
                },
            )
        }
    }
}

#if os(Android)
    private struct QuickLogCombinationObserver: View {
        let content: QuickLogContentModel

        var body: some View {
            Color.clear
                .onChange(of: CustomSubstanceStore.shared.all.contains(where: \.isCombination)) {
                    content.refreshJournalEmptiness()
                }
        }
    }

    private struct AndroidQuickLogDockLayout<Dock: View>: ViewModifier {
        let quickLogContent: QuickLogContentModel
        let tray: DoseTrayModel
        @Binding var searchActive: Bool
        let containerHeight: CGFloat
        @ViewBuilder let dock: () -> Dock

        func body(content: Content) -> some View {
            let isExpanded = searchActive || !tray.expandedItemIDs.isEmpty
            let height = containerHeight > 0 ? containerHeight : 800
            let compactHeight = tray.isEmpty ? 104 : height * 0.62
            let edge: VerticalEdge = quickLogContent.isJournalEmpty ? .top : .bottom

            content.androidSafeAreaInset(edge: edge, spacing: 0, fillsAvailableHeight: isExpanded) {
                dock()
                    .frame(maxWidth: .infinity)
                    .frame(height: isExpanded ? nil : compactHeight)
                    .frame(maxHeight: isExpanded ? .infinity : nil)
                    .animation(.snappy, value: isExpanded)
                    .background {
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .fill(.regularMaterial)
                            .shadow(color: .black.opacity(0.14), radius: 16, y: 2)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
            }
        }
    }
#endif

/// Runs the guided tour's steps in the quick log (``GuidedTour/QuickLogCommand``):
/// types the sample's name into the search and stages it, stages it straight
/// away on a step returned to, or closes the quick log without saving.
private struct TourQuickLogDriver: View {
    @Binding var searchText: String
    @Binding var searchActive: Bool
    let isTrayEmpty: () -> Bool
    let stage: (String) async -> Void
    let close: () -> Void

    @State private var tour = GuidedTour.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Timing {
        static let keystroke: Duration = .milliseconds(55)
        static let onMatch: Duration = .milliseconds(700)
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: tour.quickLogCommand?.id) {
                guard let command = tour.quickLogCommand, let action = tour.claim(command) else { return }
                switch action {
                case let .type(name):
                    if !reduceMotion {
                        let shown = SubstanceLibrary.lookup(name.lowercased())?.displayTitle ?? name
                        searchActive = true
                        for count in 1 ... shown.count {
                            searchText = String(shown.prefix(count))
                            try? await Task.sleep(for: Timing.keystroke)
                            guard !Task.isCancelled else { return }
                        }
                        try? await Task.sleep(for: Timing.onMatch)
                        guard !Task.isCancelled else { return }
                    }
                    await stageOnce(name)
                case let .stage(name):
                    await stageOnce(name)
                case .close:
                    close()
                }
            }
    }

    private func stageOnce(_ name: String) async {
        searchText = ""
        searchActive = false
        if isTrayEmpty() { await stage(name) }
    }
}
