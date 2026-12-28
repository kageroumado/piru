import OSLog
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

// MARK: - Dock Sheet

/// The staging dock — a native detented sheet presented over the quick-log
/// cover (the Apple Maps model: browse list behind, resizable dock on top).
///
/// One search bar is pinned at the top in every detent so it keeps a single
/// view identity as the sheet resizes. Beneath it the content composes rather
/// than swaps: search results (or browse suggestions) appear above the staged
/// list, which never disappears while searching; the shared chips + Log
/// button stay pinned to the sheet's bottom edge whenever something is
/// staged. The sheet is never dismissible (it's the staging basket, not a
/// throwaway sheet); it collapses to its smallest detent instead.
///
/// Detents are dynamic: with an empty tray the dock rests at the bare search
/// pill; once doses are staged the smallest detent becomes a *fit-to-content*
/// compact height (collapsed rows + Log button, measured live). Dragging down
/// to compact collapses every inline editor; dragging back up restores them.
///
/// State ownership: the tray, content caches, and search text live on
/// `QuickLogView` (browse-list taps stage into the same tray). The dock owns
/// only what's local to its surface — keyboard focus and the detent
/// transitions.
struct QuickLogDock: View {
    var tray: DoseTrayModel
    @Bindable var content: QuickLogContentModel
    /// Height of the quick-log cover — caps the compact detent so a tall
    /// stack never pushes it past medium.
    var containerHeight: CGFloat
    /// Live sheet geometry, owned by the cover, which clears the cards behind
    /// the dock by its height. An `@Observable` box so per-frame drag updates
    /// don't re-evaluate this whole body (see ``DockSheetGeometry``).
    let geometry: DockSheetGeometry
    @Binding var searchText: String
    @Binding var searchActive: Bool
    @Binding var detent: PresentationDetent
    @Binding var detents: Set<PresentationDetent>

    let onCreateCustom: () -> Void
    var onScan: (() -> Void)?
    let onCommit: () -> Void

    @FocusState private var searchFocused: Bool

    /// The bare (Maps collapsed-pill) face: nothing but the floating search
    /// pill. Driven by the *live* sheet height, not the settled detent, so the
    /// content morphs pill → surface continuously while the user drags — but
    /// only for an empty tray: with doses staged the smallest detent is the
    /// fit-to-content compact face, so heights in the bare zone are transient
    /// (the presentation animation, a rubber-band squeeze) and the content
    /// must stay put. That emptiness gate is also what stops the one-frame
    /// content pop-in when the dock mounts with a routine already prestaged
    /// (geometry reports 0 on the first pass).
    private var isBare: Bool {
        tray.isEmpty && geometry.isHeightBare
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // MARK: Compact-detent measurements

    /// Rendered height of the pinned commit bar (chips + Log button + any
    /// open panel).
    @State private var commitBarHeight: CGFloat = 0
    /// The detent machine's mutable registers + UIKit handles, boxed in a
    /// plain (non-observable) class on purpose: nothing in this body renders
    /// from them, and as individual `@State`s every transition's bookkeeping
    /// writes re-ran the whole dock body several times per move. See
    /// ``DockDetentBookkeeping``.
    @State private var bookkeeping = DockDetentBookkeeping()
    /// The dock is animating down to the bare pill after its content emptied
    /// (last dose deleted, search canceled with nothing staged). While set,
    /// the browse suggestions stay unmounted: the shrink passes through
    /// "empty tray, still tall" — exactly the resting *browse* shape — and
    /// letting the family pills pop in for those few frames read as a flash
    /// of the search state. Cleared on reaching bare, or by any move that
    /// isn't headed there (the user grabbing the sheet mid-shrink).
    @State private var awaitingBareCollapse = false
    /// Rows staged while the dock sits at its compact detent, withheld from
    /// the staged card until the sheet has finished growing. The sheet resize
    /// and a SwiftUI row insertion are two separate animations — composed,
    /// they see-saw the bottom-pinned commit bar (down as the taller content
    /// lays out, back up as the platter catches up). Keeping the list
    /// unchanged while the sheet grows leaves the bar genuinely stationary
    /// (its anchor, the sheet's bottom edge, never moves); the new row then
    /// fades into the space the resize opened up.
    @State private var unrevealedItemIDs: Set<UUID> = []
    /// Estimated height of the staged card with every row collapsed, reported
    /// by ``TrayDerivedObserver`` — mirrored into local state so
    /// ``compactHeightValue`` never reads `tray.staged` from this body (a
    /// whole-array dependency would re-run it on every amount keystroke).
    @State private var stagedCardEstimate: CGFloat = 0

    var body: some View {
        // The probe hangs off `dockContent` as a background, never as a sibling
        // in a `ZStack`: a `ZStack` takes the union of its children, and the
        // probe deliberately ignores the bottom container and keyboard regions,
        // so the stack would come out taller than the sheet proposed. SwiftUI
        // centers an oversize view rather than clipping it, lifting the whole
        // content column by half the overflow (~17pt with a 34pt home indicator,
        // unbounded with a stale keyboard layout guide). A background is sized by
        // its primary content and never pushes the host around, while
        // `ignoresSafeArea` inside it still lets the probe extend past the insets.
        dockContent
            .background(alignment: .top) { proposalProbe }
    }

    private var proposalProbe: some View {
        Color.clear
            .ignoresSafeArea([.container, .keyboard], edges: .bottom)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { newValue in
                geometry.update(height: newValue)
            }
    }

    private var dockContent: some View {
        dockLayout
            .onChange(of: searchFocused) { handleSearchFocusChanged() }
            // External exits (staging a result, the browse list's cancel) flip
            // `searchActive` off — release focus and settle onto the right detent.
            .onChange(of: searchActive) { handleSearchActiveChanged() }
            .onChange(of: detent) { oldValue, newValue in
                detentChanged(from: oldValue, to: newValue)
            }
            // A first staged dose (from the browse list behind, at peek) grows
            // the dock just enough to show the collapsed tray + Log button.
            // Staging *another* dose while the dock rests at compact sequences
            // the same move: sheet first (list unchanged, bar stationary), then
            // the new row fades into the opened space — see ``unrevealedItemIDs``.
            .onChange(of: tray.stageTick) { handleStaged() }
            // A draft staged for editing (search result, routine deep link)
            // needs the editor visible — compact can't show it.
            .onChange(of: tray.expandedItemIDs) {
                handleExpandedItemsChanged()
                scheduleFitCheck()
            }
            .onChange(of: tray.isEmpty) { handleTrayEmptinessChanged() }
            .onChange(of: isBare) {
                if isBare { awaitingBareCollapse = false }
            }
            // Keep the fit-to-content detent tracking its content: row heights,
            // the commit bar (panels opening), and staging changes all funnel
            // into this one value.
            .onChange(of: compactHeightValue) { handleCompactHeightChanged() }
            // The bar grows when warnings arrive, which can push an open
            // editor's last rows under it.
            .onChange(of: commitBarHeight) { scheduleFitCheck() }
            .onChange(of: geometry.minimizeRequests) { minimizeToSummary() }
            // Re-apply the detent set on return to the foreground.
            // ``SheetHostBox`` makes the controller handle re-resolve itself;
            // this makes the sheet act on it. A dock backgrounded a while can
            // rest at a height its detents no longer describe (the Log button
            // below the visible area until dragged), and re-applying them tells
            // it to settle. A no-op when nothing drifted.
            .onChange(of: scenePhase) {
                guard scenePhase == .active else { return }
                refreshDetents()
            }
            // A routine prestaged before the sheet mounted (notification deep
            // link) should land already showing the tray.
            .onAppear(perform: handleAppear)
            .onChange(of: containerHeight) { oldHeight, newHeight in
                guard oldHeight == 0, newHeight > 0, tray.isEmpty else { return }
                scheduleEmptyPeekSettle()
            }
            .onChange(of: content.hasLoaded) { _, loaded in
                guard loaded, tray.isEmpty else { return }
                scheduleEmptyPeekSettle()
            }
            .task { await content.loadBrowseFamilies() }
    }

    private var dockLayout: some View {
        VStack(spacing: 0) {
            // The search bar keeps one identity in every dock state, pinned to
            // the top a fixed 16pt below the grabber. Never center the bare pill
            // with a measured top padding: that reads the live sheet height,
            // which an orphaned keyboard (left by an app switch clobbering the
            // shared keyboard) inflates via the keyboard layout guide, drifting
            // the pill up and cropping it. The peek detent is sized
            // (``peekHeight``) so the pinned pill and the fixed ``bareFloat`` gap
            // below read as a floating bar.
            DockSearchBar(
                searchText: $searchText,
                searchActive: searchActive,
                searchFocused: $searchFocused,
                onScan: onScan.map { scan in
                    {
                        searchFocused = false
                        scan()
                    }
                },
                onCancel: cancelSearch,
            )
            .tourAnchor(.quickLogSearch)
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.sm)

            ScrollView {
                DockMiddleContent(
                    isBare: isBare,
                    searchActive: searchActive,
                    searchText: searchText,
                    tray: tray,
                    content: content,
                    families: content.browseFamilies,
                    selectedFamilyID: $content.selectedFamilyID,
                    browseResults: $content.browseResults,
                    unrevealedItemIDs: unrevealedItemIDs,
                    awaitingBareCollapse: awaitingBareCollapse,
                    onCreateCustom: {
                        // Release focus before presenting — restoring focus
                        // mid-transition on dismiss caused the SheetBridge
                        // exclusivity crash (builds 13/14).
                        searchFocused = false
                        onCreateCustom()
                    },
                    onDidStage: finishStagingFromSearch,
                    onShowTray: cancelSearch,
                )
                .padding(.horizontal, Spacing.xxl)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.xxxl)
            }
            // Maps behavior: dragging up inside the dock resizes it first;
            // content scrolls only at the tallest detent. At accessibility
            // sizes a staged card can outgrow the compact detent, so the
            // content scrolls there too rather than sit under the commit bar.
            // A stack taller than the compact cap scrolls in place too, or its
            // last rows sit under the warnings until the dock is dragged full.
            // An open editor taller than its region scrolls too, wherever the
            // dock rests, or its last rows sit under the bar out of reach.
            .scrollDisabled(
                detent != .large && !dynamicTypeSize.isAccessibilitySize
                    && !geometry.compactOverflows && !geometry.contentOverflows,
            )
            // `containerSize` is what the insets leave free, and the commit bar is
            // one of them, so content that reaches under the bar counts as
            // overflow. Adding the insets again would count the bar twice. See
            // ``scheduleFitCheck()``.
            .onScrollGeometryChange(for: Bool.self) { scroll in
                scroll.contentSize.height > scroll.containerSize.height + 1
            } action: { _, overflows in
                geometry.setRegionOverflows(overflows)
            }
            // An open editor that gains rows (a drink measured by volume, a
            // note) can outgrow the region it fitted when it opened.
            .onScrollGeometryChange(for: CGFloat.self) { scroll in
                scroll.contentSize.height.rounded()
            } action: { oldHeight, newHeight in
                if newHeight > oldHeight { scheduleFitCheck() }
            }
            .scrollDismissesKeyboard(.interactively)
            // Soft, never hard: the hard style backs the bar with its own
            // darker band and a dividing line even at rest, so the chips and
            // the Log button read as sitting on a second surface. The soft
            // effect blurs only content that has actually scrolled beneath.
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            // The bar is mounted always but shown only with doses staged and
            // no search running; its edge effect goes with it, or the rows
            // behind the invisible bar read as blurred and cut off.
            .scrollEdgeEffectHidden(tray.isEmpty || searchActive, for: .bottom)
            .safeAreaBar(edge: .bottom) {
                DockCommitBarArea(
                    tray: tray,
                    content: content,
                    isBare: isBare,
                    searchActive: searchActive,
                    commitBarHeight: $commitBarHeight,
                    onCommit: onCommit,
                )
            }
            // The bar above never unmounts (see ``DockCommitBarArea``), so its
            // safe-area inset becomes the scroll region's *minimum* height —
            // taller than the whole bare pill. Left unchecked, that minimum
            // wedges the sheet's shrink to peek: UIKit can't compress the
            // content (it squishes the platter with a scale transform
            // instead) and the proposal never reaches the bare zone, so
            // ``isBare`` never flips back after the last dose is deleted.
            // A frame with *both* bounds sizes to the clamped proposal,
            // ignoring the child's minimum — the scroll region then tracks
            // whatever height the sheet actually proposes, and the hidden
            // bar just overflows out of sight at the small detents.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        }
        // Fill the sheet and pin to its top edge, in every face. The system
        // sheet's glass platter is the dock's surface throughout (we draw no
        // chrome of our own), so the search bar sits one constant 16pt below
        // the platter. Measured, the bar's top sits 14.2pt below the sheet's at
        // the bare pill (drawn scaled 0.888), 15.4 at medium (0.964) and 16.0
        // unscaled at large; a negative value means the field has climbed out
        // of its platter.
        //
        // Never drop the region to an intrinsic height while ``isBare``: a
        // measured value would then decide the shape of the region the same
        // measurement is taken from (height → flag → layout → height).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The summary replaces the whole face at the peek height with doses
        // staged, drawn where the search pill sits; the face underneath keeps
        // its layout, so the swap moves nothing.
        .opacity(isSummary ? 0 : 1)
        .allowsHitTesting(!isSummary)
        .accessibilityHidden(isSummary)
        .overlay(alignment: .top) {
            if isSummary {
                DockSummaryBar(tray: tray, onExpand: expandFromSummary, onCommit: onCommit)
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.top, Spacing.xxl)
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: isSummary)
        // At the small detents the sheet is barely taller than the
        // home-indicator inset, so the content claims it rather than being
        // squeezed above it. Keyed on the tray being empty, not on ``isBare``:
        // the inset only needs respecting when there is a bottom-pinned commit
        // bar to keep clear of it, and that depends on the tray alone. Keying
        // it on the measured flag put the second half of the layout feedback
        // loop here.
        .ignoresSafeArea(.container, edges: tray.isEmpty ? .bottom : [])
        // The dock does NOT keyboard-avoid: the chips + Log bar stay pinned
        // to the sheet's bottom and the keyboard slides over them. Avoidance
        // shoved the whole bottom half upward mid-transition — half the views
        // riding the keyboard animation, half staged — which read as chaos.
        // Search results live at the top, so nothing needed is hidden.
        .ignoresSafeArea(.keyboard)
        // The dose fields use the decimal pad, which has no return key: a tap
        // anywhere outside the focused field puts the keyboard down, via the
        // window-level recognizer the root installs (``View/dismissesKeyboardOnTap()``),
        // which is what catches taps in the sheet's large empty area, not just
        // within the laid-out content. Drag/scroll dismissal still applies too.
        //
        // The staged-array read (collapsed-card estimate) lives in this
        // zero-size leaf, not in this body — otherwise every amount keystroke
        // in a staged editor would re-run the whole dock.
        .background {
            TrayDerivedObserver(
                tray: tray,
                onStagedEstimate: { newValue in
                    if newValue != stagedCardEstimate { stagedCardEstimate = newValue }
                },
            )
        }
        #if canImport(UIKit)
        .background {
            SheetHostProbe(box: bookkeeping.host, onHostSettled: scheduleEmptyPeekSettle)
        }
        #endif
        // The empty⇄staged face swap mounts and unmounts dock content with no
        // animation: the sheet's detent change is the one animated element, and
        // the content, laid out at its final frame, rides under the growing
        // platter like a native sheet. Without this the call sites'
        // `withAnimation` plays the staged card as a scale-from-center bloom
        // inside the resize. Scoped to the emptiness flip only, so adding to or
        // removing from a visible staged list keeps the callers' animation and
        // the card grows in step with the sheet. Sits inside the isBare
        // animation below so it wins when both change (staging the first dose
        // from the bare pill).
        .transaction(value: tray.isEmpty) { $0.animation = nil }
        .animation(.snappy, value: isBare)
        // Presentation configuration (detents, clear background, background
        // interaction) is applied by `DockSheetHost` at the sheet closure's
        // root — attached in here it competes with the nested `.sheet`/
        // `.fullScreenCover` wrappers layered on top of this view. The
        // onChange/onAppear behavior handlers live on `dockContent`.
    }

    /// Doses staged and the sheet down at the peek height: the summary face.
    private var isSummary: Bool {
        !tray.isEmpty && geometry.isHeightBare
    }

    private func expandFromSummary() {
        guard let compactDetent = bookkeeping.compactDetent else { return }
        driver.moveDetent(to: compactDetent, height: bookkeeping.compactValue)
    }

    /// Scrolling the cards behind a resting compact tray folds it to the
    /// summary, the way Safari's toolbar minimizes, so the cards it covered
    /// come into reach. An open editor or search keeps the dock where it is.
    private func minimizeToSummary() {
        guard !tray.isEmpty, !searchActive, tray.expandedItemIDs.isEmpty,
              let compactDetent = bookkeeping.compactDetent, detent == compactDetent
        else { return }
        driver.moveDetent(to: QuickLogDockMetrics.peekDetent)
    }

    private func handleSearchFocusChanged() {
        if searchFocused {
            withAnimation(.snappy) { searchActive = true }
            // Always the full height: the keyboard covers the lower half of
            // the sheet, and UIKit auto-expands a keyboard-covered sheet to
            // its largest detent anyway.
            driver.moveDetent(to: .large)
        } else if searchText.isEmpty, searchActive {
            withAnimation(.snappy) { searchActive = false }
        }
    }

    private func handleSearchActiveChanged() {
        guard !searchActive else { return }
        searchFocused = false
        content.clearBrowseSelection()
        if tray.isEmpty { awaitingBareCollapse = true }
        withAnimation(.snappy) { settleDetent() }
    }

    /// Grow an open editor's dock from `.medium` to `.large` when the editor
    /// and the commit bar don't both fit — the bar's warning lines arriving
    /// after the row opened, say — so the editor never opens with its last rows
    /// under the bar. Armed only by what the dock changes itself (a row
    /// opening or growing, the bar re-measuring), never by a drag, so pulling the dock
    /// back down to `.medium` sticks; the content scrolls there instead.
    ///
    /// Checked once the sheet has settled. The overflow flips twice in the half
    /// second an editor takes to open (the scroll region is measured after the
    /// sheet, the commit bar after that), so an earlier look sends an editor
    /// that fits to `.large`.
    private func scheduleFitCheck() {
        bookkeeping.fitCheckGeneration &+= 1
        let generation = bookkeeping.fitCheckGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard generation == bookkeeping.fitCheckGeneration,
                  detent == .medium, !searchActive, !tray.expandedItemIDs.isEmpty,
                  geometry.contentOverflows
            else { return }
            driver.moveDetent(to: .large)
        }
    }

    private func handleExpandedItemsChanged() {
        geometry.setHasOpenEditor(!tray.expandedItemIDs.isEmpty)
        guard !tray.isEmpty else { return }
        if !tray.expandedItemIDs.isEmpty {
            guard detent == QuickLogDockMetrics.peekDetent || detent == bookkeeping.compactDetent else { return }
            // Through the shared refresh, not a bare `.medium` move: an expansion
            // that arrives in the same transaction as the staging (the sliders
            // pill, a library card) races the staging handlers, and only one
            // ``DockSheetDriver/applyDetents(_:selecting:height:onSettled:)`` wins — so every contender must resolve `.medium`.
            refreshDetents()
        } else if !searchActive, detent == .medium || detent == .large {
            refreshDetents(settleWhenCollapsed: true)
        }
    }

    private func handleTrayEmptinessChanged() {
        let shouldCollapse = tray.isEmpty && !searchActive
        awaitingBareCollapse = shouldCollapse && detent != QuickLogDockMetrics.peekDetent
        if tray.isEmpty { unrevealedItemIDs.removeAll() }
        refreshDetents(collapseIfEmpty: shouldCollapse)
    }

    private func handleAppear() {
        geometry.setHasOpenEditor(!tray.expandedItemIDs.isEmpty)
        guard !tray.isEmpty else {
            scheduleEmptyPeekSettle()
            return
        }
        refreshDetents()
        if tray.expandedItemIDs.isEmpty, let compactDetent = bookkeeping.compactDetent {
            detent = compactDetent
        } else {
            detent = prefersLargeForExpandedEditor ? .large : .medium
            if detent == .medium { scheduleFitCheck() }
        }
    }

    /// Re-validates the empty-tray peek detent once the cover's presentation
    /// transition and bottom safe-area insets settle, so UIKit never leaves the
    /// bare search pill parked over the home indicator on compact screens.
    private func scheduleEmptyPeekSettle() {
        guard tray.isEmpty, !searchActive, detent == QuickLogDockMetrics.peekDetent else { return }
        #if canImport(UIKit)
            bookkeeping.peekSettleGeneration &+= 1
            let generation = bookkeeping.peekSettleGeneration
            let revalidate: @MainActor () -> Void = {
                guard generation == bookkeeping.peekSettleGeneration,
                      tray.isEmpty, !searchActive, detent == QuickLogDockMetrics.peekDetent,
                      geometry.isHeightBare,
                      let sheet = bookkeeping.host.sheetController
                else { return }
                let isDragging = sheet.presentedView?.gestureRecognizers?.contains {
                    $0.state == .began || $0.state == .changed
                } ?? false
                guard !isDragging else { return }
                sheet.invalidateDetents()
                guard bookkeeping.host.isPeekClipped(minimumVisibleHeight: QuickLogDockMetrics.peekHeight) else { return }
                if let peekID = driver.memberIdentifier(height: QuickLogDockMetrics.peekHeight, in: sheet) {
                    let currentDetents = sheet.detents
                    sheet.animateChanges {
                        sheet.detents = currentDetents
                        sheet.selectedDetentIdentifier = peekID
                        sheet.invalidateDetents()
                        sheet.containerView?.setNeedsLayout()
                        sheet.containerView?.layoutIfNeeded()
                    }
                } else {
                    refreshDetents(collapseIfEmpty: true)
                }
            }
            let coordinator = bookkeeping.host.viewController?.transitionCoordinator
                ?? bookkeeping.host.viewController?.presentingViewController?.transitionCoordinator
            if let coordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    Task { @MainActor in
                        await Task.yield()
                        revalidate()
                    }
                }
            } else {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    revalidate()
                }
            }
        #endif
    }

    // MARK: Detents

    /// The body-observable trigger for detent refreshes, built from the
    /// observer-mirrored ``stagedCardEstimate`` so this body never reads
    /// `tray.staged`. Handlers don't use it — they compute the staged-card
    /// term fresh from the tray (see ``refreshDetents()``), because the
    /// mirror can lag the mutation that triggered the handler by one update.
    private var compactHeightValue: CGFloat {
        budget.compactHeight(stagedCard: stagedCardEstimate)
    }

    /// The compact detent's height budget from what this body has measured.
    private var budget: DockCompactBudget {
        DockCompactBudget(
            commitBarHeight: commitBarHeight,
            containerHeight: containerHeight,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
        )
    }

    /// See ``DockCompactBudget/prefersLargeEditor(in:)``.
    private var prefersLargeForExpandedEditor: Bool {
        budget.prefersLargeEditor(in: tray)
    }

    /// The sheet's detent moves (``DockSheetDriver``) over this dock's bindings.
    private var driver: DockSheetDriver {
        DockSheetDriver(detent: $detent, detents: $detents, bookkeeping: bookkeeping)
    }

    /// Swap the detent set for the tray's current shape, keeping the
    /// selection valid (and pinned to compact while it's the selection).
    /// `onSettled` fires once the sheet is at rest at the new selection.
    ///
    /// Every handler that reacts to a staging mutation funnels through here,
    /// and a single mutation fans out to several of them in one transaction
    /// (`stageDraft` flips `staged`, `expandedItemIDs`, `stageTick` and
    /// `isEmpty` together). Only the last ``DockSheetDriver/applyDetents(_:selecting:height:onSettled:)`` call survives the
    /// generation guard, so all of them must compute the same answer — which
    /// is why the selection rule lives in ``DockDetentPolicy`` and not in the
    /// individual handlers.
    private func refreshDetents(
        collapseIfEmpty: Bool = false,
        settleWhenCollapsed: Bool = false,
        onSettled: (() -> Void)? = nil,
    ) {
        if tray.isEmpty {
            bookkeeping.summaryHeld = false
            geometry.setCompactOverflows(false)
            bookkeeping.compactDetent = nil
            bookkeeping.compactValue = 0
            let target = QuickLogDockMetrics.emptyDetents
            let selection = DockDetentPolicy.emptySelection(
                current: detent,
                searchActive: searchActive,
                collapseToPeek: collapseIfEmpty,
            )
            driver.applyDetents(
                target,
                selecting: selection,
                height: selection == QuickLogDockMetrics.peekDetent ? QuickLogDockMetrics.peekHeight : nil,
                onSettled: onSettled,
            )
        } else {
            let wasCompact = bookkeeping.compactDetent != nil && detent == bookkeeping.compactDetent
            // Fresh staged-card term, not the mirrored @State: a handler can
            // run before the observer's callback has delivered the estimate
            // for the mutation that triggered it (e.g. staging at peek), and
            // minting from the stale mirror would step the sheet twice.
            let heights = budget.compactHeightBudget(
                stagedCard: TrayDerivedObserver.estimatedStagedCardHeight(count: tray.staged.count),
            )
            let newValue = min(heights.raw, heights.cap).rounded()
            geometry.setCompactOverflows(heights.raw > heights.cap)
            let newCompact = PresentationDetent.height(newValue)
            bookkeeping.compactDetent = newCompact
            bookkeeping.compactValue = newValue
            let target: Set<PresentationDetent> = [QuickLogDockMetrics.peekDetent, newCompact, .medium, .large]
            let selection = DockDetentPolicy.stagedSelection(
                current: detent,
                wasCompact: wasCompact,
                compact: newCompact,
                hasExpandedRows: !tray.expandedItemIDs.isEmpty,
                // `.medium` is about half the container.
                compactOutgrowsMedium: containerHeight > 0 && newValue > containerHeight * 0.5,
                prefersLargeForEditor: prefersLargeForExpandedEditor,
                // Only a dock that *arrived* at the summary with doses in it
                // stays folded; a first staging (one dose, or a whole routine
                // at once) from the bare pill opens the tray.
                keepsSummary: bookkeeping.summaryHeld,
                settleWhenCollapsed: settleWhenCollapsed,
            )
            driver.applyDetents(
                target,
                selecting: selection,
                height: selection == newCompact ? newValue : nil,
                onSettled: onSettled,
            )
        }
    }

    /// Detent-selection side effects: leaving `.large` cancels search;
    /// arriving at compact collapses every editor; growing out of compact
    /// restores them.
    private func detentChanged(from oldValue: PresentationDetent, to newValue: PresentationDetent) {
        // Track the resting numeric height for the frame-level resize (every
        // settle passes through here — drags and programmatic moves alike).
        if newValue == QuickLogDockMetrics.peekDetent {
            bookkeeping.restingLogicalHeight = QuickLogDockMetrics.peekHeight
        } else if let compactDetent = bookkeeping.compactDetent, newValue == compactDetent {
            bookkeeping.restingLogicalHeight = bookkeeping.compactValue
        } else {
            bookkeeping.restingLogicalHeight = nil
        }
        bookkeeping.summaryHeld = newValue == QuickLogDockMetrics.peekDetent && !tray.isEmpty
        // Any move that isn't headed to the bare pill revives the suggestions
        // (the user grabbed the sheet mid-shrink).
        if newValue != QuickLogDockMetrics.peekDetent { awaitingBareCollapse = false }
        // Dragging the dock down leaves search — Maps behavior.
        if newValue != .large, searchActive {
            searchFocused = false
            withAnimation(.snappy) {
                searchActive = false
                searchText = ""
            }
        }
        guard let compactDetent = bookkeeping.compactDetent else { return }
        if newValue == QuickLogDockMetrics.peekDetent, !tray.isEmpty, !tray.expandedItemIDs.isEmpty {
            Task { @MainActor in
                // The summary shows no rows at all.
                withAnimation(.snappy) { tray.expandedItemIDs.removeAll() }
            }
            return
        }
        // The expansion side effects run a turn later: mutating the sheet's
        // content inside the same transaction as the detent change cancels
        // the sheet's settle animation — the selection lands on the new
        // detent while the sheet visually springs back to the old one.
        if newValue == compactDetent, oldValue != compactDetent {
            Task { @MainActor in
                // The compact detent fits *collapsed* rows only.
                withAnimation(.snappy) {
                    tray.expandedItemIDs.removeAll()
                }
            }
        } else if oldValue == compactDetent,
                  newValue == .medium || newValue == .large,
                  tray.expandedItemIDs.isEmpty {
            Task { @MainActor in
                // Growing the dock opens one row for editing: any row still
                // needing an amount first, else the most recently staged row.
                let targetID = tray.staged.first(where: { $0.totalAmount <= 0 && !$0.isUnknownAmount })?.id
                    ?? tray.staged.last?.id
                if let targetID {
                    withAnimation(.snappy) {
                        tray.expandedItemIDs = [targetID]
                    }
                }
            }
        }
    }

    /// Reacts to a new staged row (``DoseTrayModel/stageTick``). At peek the
    /// dock simply grows to its fit-to-content detent; at compact the same
    /// move is *sequenced* — sheet first with the list unchanged, then the
    /// new row fades into the opened space (see ``unrevealedItemIDs``).
    private func handleStaged() {
        guard !searchActive else { return }
        if detent == QuickLogDockMetrics.peekDetent {
            refreshDetents()
        } else if let compactDetent = bookkeeping.compactDetent, detent == compactDetent,
                  let newest = tray.staged.last,
                  !tray.expandedItemIDs.contains(newest.id) {
            unrevealedItemIDs.insert(newest.id)
            refreshDetents {
                withAnimation(.snappy) { _ = unrevealedItemIDs.remove(newest.id) }
            }
        }
    }

    /// Keeps the fit-to-content detent tracking the content height. A shrink
    /// while resting *at* compact (a row swiped away) is deferred until the
    /// row's exit animation has finished — run concurrently, the two
    /// animations see-saw the bottom-pinned commit bar (the mirror image of
    /// the staged-row sequencing in ``handleStaged()``).
    private func handleCompactHeightChanged() {
        guard !tray.isEmpty, abs(compactHeightValue - bookkeeping.compactValue) >= 6 else { return }
        if compactHeightValue < bookkeeping.compactValue,
           let compactDetent = bookkeeping.compactDetent, detent == compactDetent {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !tray.isEmpty, abs(compactHeightValue - bookkeeping.compactValue) >= 6 else { return }
                refreshDetents()
            }
        } else {
            refreshDetents()
        }
    }

    private func settleDetent() {
        if tray.isEmpty {
            // Full empty set as the target: the resting bare dock must offer
            // `.large` for browse drags.
            driver.applyDetents(
                QuickLogDockMetrics.emptyDetents,
                selecting: QuickLogDockMetrics.peekDetent,
                height: QuickLogDockMetrics.peekHeight,
            )
        } else {
            refreshDetents()
            if tray.expandedItemIDs.isEmpty, let compactDetent = bookkeeping.compactDetent {
                driver.moveDetent(to: compactDetent, height: bookkeeping.compactValue)
            } else if prefersLargeForExpandedEditor {
                driver.moveDetent(to: .large)
            } else {
                driver.applyDetents(detents, selecting: .medium) {
                    scheduleFitCheck()
                }
            }
        }
    }

    // MARK: Keyboard & search dismissal

    private func cancelSearch() {
        searchFocused = false
        withAnimation(.snappy) {
            searchActive = false
            searchText = ""
        }
    }

    /// Ends the search after a result is staged: dismisses the keyboard, drops
    /// the search state, and settles onto medium with the staged rows expanded.
    ///
    /// Search left up would cover the row the user just added with the results
    /// list and keyboard, so a stage from search finishes the search the way
    /// picking a result in a search field dismisses it. No-op when nothing is
    /// searching, so a tap on the browse suggestions (dragged tall with the
    /// field unfocused) grows the dock in place.
    ///
    /// The exit is deferred a runloop turn on purpose. Staging fires its *own*
    /// detent bookkeeping this turn — `tray.isEmpty` flipping (first dose) and
    /// `stageTick` each run `refreshDetents`, which bumps the detent
    /// generation. Closing the search in the same transaction would schedule
    /// the `.medium` settle and then have that later refresh cancel it (the
    /// generation guard in ``DockSheetDriver/applyDetents(_:selecting:height:onSettled:)``), stranding the dock at `.large`
    /// with a collapsed row. Run next turn, the close owns the transaction:
    /// expanding every row first makes ``settleDetent`` land on `.medium` with
    /// the editors open rather than the compact collapsed face.
    private func finishStagingFromSearch() {
        guard searchActive else { return }
        Task { @MainActor in
            if let newest = tray.staged.last {
                tray.expandedItemIDs = [newest.id]
            }
            searchFocused = false
            withAnimation(.snappy) {
                searchActive = false
                searchText = ""
            }
        }
    }
}

// MARK: - Geometry & tray leaves

/// Zero-size leaf owning the dock's derived read of the staged array — the
/// collapsed-card height estimate. Folds per-dose mutations down to a value
/// that only changes on structural edits, so an amount keystroke (which
/// mutates `tray.staged` and would re-run any body observing it) invalidates
/// just this leaf; the dock body hears about it only when the folded value
/// actually changes, via `onStagedEstimate`.
private struct TrayDerivedObserver: View {
    var tray: DoseTrayModel
    let onStagedEstimate: (CGFloat) -> Void

    /// One collapsed row's height, derived from the type metrics `TrayRow`
    /// renders with (body title + subheadline detail + 2pt spacing + 12pt
    /// vertical padding each side). Computed, not measured: live geometry
    /// reports animated in-between frames during expand/collapse, which
    /// churned the fit-to-content detent mid-gesture.
    private static var collapsedRowHeight: CGFloat {
        #if canImport(UIKit)
            let title = UIFont.preferredFont(forTextStyle: .body).lineHeight
            let subtitle = UIFont.preferredFont(forTextStyle: .subheadline).lineHeight
        #else
            let title: CGFloat = 20.5
            let subtitle: CGFloat = 17
        #endif
        return (title + subtitle + 2 + 24).rounded(.up)
    }

    /// Height of the staged card with every row collapsed. Static so the
    /// dock's handlers can compute it fresh from the tray without waiting for
    /// the observer's callback round-trip.
    static func estimatedStagedCardHeight(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let rows = collapsedRowHeight * CGFloat(count)
        let dividers = CGFloat(max(0, count - 1)) * (1.0 / 3.0)
        return rows + dividers
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: Self.estimatedStagedCardHeight(count: tray.staged.count), initial: true) { _, estimate in
                onStagedEstimate(estimate)
            }
    }
}
