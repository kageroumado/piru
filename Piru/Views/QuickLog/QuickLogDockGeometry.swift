import OSLog
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

// MARK: - Metrics

/// Geometry shared between the dock sheet and the quick-log cover behind it.
///
/// The text-derived members are computed, not stored: they scale with the
/// user's Dynamic Type size (via `UIFontMetrics`, which reads the app-wide
/// content size category — the app never overrides it per-view), so the
/// search field and the detents built from it don't clip at accessibility
/// sizes. Repeated accesses within one size category return identical values,
/// which keeps `PresentationDetent` equality comparisons stable.
enum QuickLogDockMetrics {
    /// The pinned search field's height — one size in every dock state.
    static var fieldHeight: CGFloat {
        #if canImport(UIKit)
            UIFontMetrics(forTextStyle: .body).scaledValue(for: 48).rounded()
        #else
            48
        #endif
    }
    /// How far the compact search bar floats above the physical screen bottom.
    static let bareFloat: CGFloat = 12
    /// Vertical chrome around the pinned search field (16 top clears the
    /// grabber, 6 below) — part of every detent's height budget.
    static var searchBlockHeight: CGFloat {
        fieldHeight + 16 + 6
    }
    /// The rest detent: the floating search bar, measured above the bottom
    /// safe-area inset that the sheet presentation reserves for the home
    /// indicator.
    static var peekHeight: CGFloat {
        searchBlockHeight + bareFloat
    }
    static var peekDetent: PresentationDetent {
        .height(peekHeight)
    }
    /// Detents while nothing is staged: the floating bar, browse height, and
    /// full height for search. The fit-to-content compact detent joins once the
    /// tray holds doses (see ``QuickLogDock/refreshDetents()``).
    static var emptyDetents: Set<PresentationDetent> {
        [peekDetent, .medium, .large]
    }

    /// Whether a peek-detent platter frame in window coordinates sits too low,
    /// clipping past the bottom edge or intruding into the home-indicator
    /// clearance zone.
    static func isPeekOverlappingBottomEdge(
        platterMinY: CGFloat,
        platterMaxY: CGFloat,
        windowMaxY: CGFloat,
        bottomSafeArea: CGFloat,
        minimumVisibleHeight: CGFloat = peekHeight,
    ) -> Bool {
        guard windowMaxY > 0 else { return false }
        let visibleHeight = windowMaxY - platterMinY
        if visibleHeight < minimumVisibleHeight - 1 { return true }
        let clearance: CGFloat = bottomSafeArea > 0 ? min(bottomSafeArea, 16) : 0
        return platterMaxY > windowMaxY - clearance + 1
    }
}

// MARK: - Clearance

/// Bottom margin on the cards behind the dock, tracking the dock's height, so
/// the last card can always scroll above it; a fixed peek-height margin left
/// cards under a staged dock unreachable. Its own modifier so only this reads
/// the live height, and stepped to 16 pt so a detent drag doesn't re-lay the
/// list out every frame.
struct DockClearance: ViewModifier {
    let geometry: DockSheetGeometry

    func body(content: Content) -> some View {
        let dock = max(geometry.height, QuickLogDockMetrics.peekHeight)
        content.contentMargins(.bottom, (dock / 16).rounded(.up) * 16 + 20, for: .scrollContent)
    }
}

// MARK: - Detent policy

/// Where the dock rests once doses are staged. Pure so the answer every
/// staging handler reaches can be checked without a sheet.
enum DockDetentPolicy {
    /// The selection for a non-empty tray. `current` stays whenever it is a
    /// member of the staged set and not the compact detent being re-minted;
    /// otherwise the dock lands on `compact` — unless a row is open for
    /// editing, in which case it lands on `.medium`, because compact fits
    /// collapsed rows only (landing there is what collapses them). A stack tall
    /// enough that compact already outgrows `.medium` opens its row at `.large`
    /// instead, since `.medium` would be a shrink.
    ///
    /// The peek height doubles as the *summary* stop once doses are staged
    /// (``DockSummaryBar``). A dock resting there stays there as more doses are
    /// staged (`keepsSummary`), so a long list of favorites can be tapped
    /// through without the tray covering it; the first dose staged from the
    /// bare pill still grows the dock to compact, to show where it went.
    static func stagedSelection(
        current: PresentationDetent,
        wasCompact: Bool,
        compact: PresentationDetent,
        hasExpandedRows: Bool,
        compactOutgrowsMedium: Bool = false,
        prefersLargeForEditor: Bool = false,
        keepsSummary: Bool = false,
        settleWhenCollapsed: Bool = false,
    ) -> PresentationDetent {
        if settleWhenCollapsed, !hasExpandedRows, current == .medium || current == .large {
            return compact
        }
        let atSummary = current == QuickLogDockMetrics.peekDetent
        let staged: Set<PresentationDetent> = [compact, .medium, .large]
        let needsMove = wasCompact || atSummary || !staged.contains(current)
            || (hasExpandedRows && prefersLargeForEditor && current == .medium)
        guard needsMove else { return current }
        if hasExpandedRows { return (compactOutgrowsMedium || prefersLargeForEditor) ? .large : .medium }
        return atSummary && keepsSummary ? current : compact
    }

    /// The selection for an empty tray. Collapses to the bare search pill
    /// whenever the last staged dose leaves the tray outside search; keeps
    /// browse height during incidental refreshes while the user is browsing.
    static func emptySelection(
        current: PresentationDetent,
        searchActive: Bool,
        collapseToPeek: Bool,
    ) -> PresentationDetent {
        if searchActive { return .large }
        if collapseToPeek { return QuickLogDockMetrics.peekDetent }
        return QuickLogDockMetrics.emptyDetents.contains(current)
            ? current
            : QuickLogDockMetrics.peekDetent
    }
}

// MARK: - Live sheet geometry

/// The dock sheet's live content height, reported by geometry every layout
/// tick of an interactive detent drag. An `@Observable` box — not view
/// `@State` — so those per-frame writes never re-evaluate the dock's whole
/// body. Only the threshold-crossing ``isHeightBare`` flag is read by the
/// body (via ``QuickLogDock/isBare``), and it's written only when it flips, so
/// body-level readers re-evaluate once per crossing instead of once per frame.
@Observable
@MainActor
final class DockSheetGeometry {
    /// Live height of the sheet's content area — the detent `selection` only
    /// updates when a drag settles.
    private(set) var height: CGFloat = 0
    /// Whether the live height is inside the bare (Maps collapsed-pill) zone.
    /// Combined with the tray's emptiness at the read sites: the bare face
    /// only exists for an empty tray (see ``QuickLogDock/isBare``).
    private(set) var isHeightBare = true

    /// Whether the staged stack is taller than the compact detent may grow. The
    /// dock's content then scrolls, and the sheet lets a swipe inside it scroll
    /// rather than resize (the grabber, search bar and chips still resize).
    private(set) var compactOverflows = false

    func setCompactOverflows(_ overflows: Bool) {
        guard compactOverflows != overflows else { return }
        compactOverflows = overflows
        Logger.dockGeometry.debug("compactOverflows=\(overflows, privacy: .public)")
    }

    /// Whether an open editor, with the commit bar's inset under it, is taller
    /// than the region showing it at the current height. The content then
    /// scrolls, so its last rows can be brought out from under the bar.
    ///
    /// Kept as two inputs because they arrive separately: the bare search pill
    /// already overflows its region, so an editor opening over it changes the
    /// second input and never the first.
    private(set) var contentOverflows = false
    @ObservationIgnored private var regionOverflows = false
    @ObservationIgnored private var hasOpenEditor = false

    func setRegionOverflows(_ overflows: Bool) {
        regionOverflows = overflows
        refreshContentOverflows()
    }

    func setHasOpenEditor(_ isOpen: Bool) {
        hasOpenEditor = isOpen
        refreshContentOverflows()
    }

    private func refreshContentOverflows() {
        let overflows = regionOverflows && hasOpenEditor
        guard contentOverflows != overflows else { return }
        contentOverflows = overflows
        Logger.dockGeometry.debug("contentOverflows=\(overflows, privacy: .public)")
    }

    /// Bumped by the cards behind when the user starts scrolling them; the dock
    /// answers by folding to its summary (``QuickLogDock``).
    private(set) var minimizeRequests = 0

    func requestMinimize() {
        minimizeRequests &+= 1
    }

    func update(height: CGFloat) {
        if self.height != height { self.height = height }
        let bare = height < QuickLogDockMetrics.peekHeight + 40
        guard bare != isHeightBare else { return }
        isHeightBare = bare
        Logger.dockGeometry.debug("isHeightBare=\(bare, privacy: .public) at height=\(height, privacy: .public)")
    }
}

// MARK: - Compact budget

/// The fit-to-content compact detent's height budget, from what the dock has
/// measured (the commit bar), the cover's height and the type size.
struct DockCompactBudget {
    let commitBarHeight: CGFloat
    let containerHeight: CGFloat
    let isAccessibilitySize: Bool

    /// The fit-to-content compact height: search block + collapsed staged
    /// card + commit bar (whose measured height includes the warning lines),
    /// capped so a tall stack scrolls instead of covering the screen. `.height` detents measure *above* the home-indicator
    /// inset (the system adds it below), so the inset is not budgeted here.
    func compactHeight(stagedCard: CGFloat) -> CGFloat {
        let (raw, cap) = compactHeightBudget(stagedCard: stagedCard)
        return min(raw, cap).rounded()
    }

    /// The compact height the content wants, and the most it may have.
    func compactHeightBudget(stagedCard: CGFloat) -> (raw: CGFloat, cap: CGFloat) {
        // Scroll-content vertical padding around the staged card (8 top + 12 bottom).
        let contentPadding: CGFloat = 20
        // Chips row (12 + chip) + Log button (14 + control) until the bar has
        // been measured — staging at peek mints the compact detent before the
        // bar exists, and minting it at a throwaway height churned the sheet's
        // detent mapping right as it grew. Estimated from type metrics so the
        // pre-measure mint stays close at accessibility sizes too.
        #if canImport(UIKit)
            let chipHeight = UIFont.preferredFont(forTextStyle: .subheadline).lineHeight + 20
        #else
            let chipHeight: CGFloat = 40
        #endif
        let barEstimate = 12 + chipHeight + 14 + DoseTrayMetrics.controlHeight
        let bar = commitBarHeight > 0 ? commitBarHeight : barEstimate
        var raw = QuickLogDockMetrics.searchBlockHeight + contentPadding
        raw += stagedCard
        raw += bar
        // Held to half, three staged rows with their meal and sleep lines
        // scrolled under the bar's edge blur; at accessibility sizes the card
        // and bar need most of the screen.
        let share: CGFloat = isAccessibilitySize ? 0.85 : 0.72
        let cap: CGFloat = containerHeight > 0 ? containerHeight * share - 40 : 420
        return (raw, cap)
    }

    /// Tall editors (by-volume drink steppers, branded strength pickers, or an
    /// open editor alongside sibling rows or active warnings) overflow `.medium`
    /// and collide with the bottom commit bar, so expand straight to `.large`.
    func prefersLargeEditor(in tray: DoseTrayModel) -> Bool {
        guard !tray.expandedItemIDs.isEmpty else { return false }
        if tray.staged.count > 1 || commitBarHeight > 150 { return true }
        guard let expanded = tray.staged.first(where: { tray.expandedItemIDs.contains($0.id) }) else {
            return false
        }
        if let capability = expanded.librarySubstance?.byVolumeDosing,
           expanded.unit == capability.canonicalUnit,
           capability.offersVolumeInput(on: expanded.route) {
            return true
        }
        if let product = expanded.productName, !product.isEmpty,
           expanded.unit == "mg",
           SubstanceLibrary.productStrengths(for: product) != nil {
            return true
        }
        return false
    }
}
