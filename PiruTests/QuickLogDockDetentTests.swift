import SwiftUI
import Testing
@testable import Piru

/// The dock's resting-detent rule for a non-empty tray (`DockDetentPolicy`).
/// Every staging handler resolves its move through it, and only the last
/// move of a transaction survives — so the rule, not the handler order, is
/// what decides where a `stageDraft` lands.
@MainActor
@Suite("QuickLogDock detent policy")
struct QuickLogDockDetentTests {
    private let peek = QuickLogDockMetrics.peekDetent
    private let compact = PresentationDetent.height(260)

    /// The sliders pill from the bare dock: the draft is staged expanded, and
    /// the one move goes straight to `.medium` — never via compact, whose
    /// landing collapses every row.
    @Test
    func `staging an expanded draft at peek lands on medium`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: peek, wasCompact: false, compact: compact, hasExpandedRows: true,
        )
        #expect(selection == .medium)
    }

    @Test
    func `staging a collapsed chip at peek lands on compact`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: peek, wasCompact: false, compact: compact, hasExpandedRows: false,
        )
        #expect(selection == compact)
    }

    /// The sliders pill while other rows rest collapsed at compact: the
    /// re-minted compact is skipped for `.medium`, with the new row open.
    @Test
    func `staging an expanded draft at compact lands on medium`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: compact, wasCompact: true, compact: .height(300), hasExpandedRows: true,
        )
        #expect(selection == .medium)
    }

    /// Compact can outgrow `.medium` once a tall stack carries its warning
    /// lines; opening a row then goes up to `.large`, never down to medium.
    @Test
    func `an expanded draft past a compact taller than medium lands on large`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: compact, wasCompact: true, compact: .height(520), hasExpandedRows: true,
            compactOutgrowsMedium: true,
        )
        #expect(selection == .large)
    }

    /// At the summary, staging more doses keeps the dock folded so the cards
    /// behind stay reachable.
    @Test
    func `staging at the summary stays at the summary`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: peek, wasCompact: false, compact: compact, hasExpandedRows: false, keepsSummary: true,
        )
        #expect(selection == peek)
    }

    /// Opening a row for editing leaves the summary for the editor's height.
    @Test
    func `an expanded draft at the summary lands on medium`() {
        let selection = DockDetentPolicy.stagedSelection(
            current: peek, wasCompact: false, compact: compact, hasExpandedRows: true, keepsSummary: true,
        )
        #expect(selection == .medium)
    }

    @Test
    func `a taller stack at compact re-mints compact`() {
        let taller = PresentationDetent.height(300)
        let selection = DockDetentPolicy.stagedSelection(
            current: compact, wasCompact: true, compact: taller, hasExpandedRows: false,
        )
        #expect(selection == taller)
    }

    /// Resting at medium or large is already a staged member: no move, whatever
    /// the rows are doing.
    @Test(arguments: [PresentationDetent.medium, .large], [true, false])
    func `a staged member keeps its selection`(current: PresentationDetent, expanded: Bool) {
        let selection = DockDetentPolicy.stagedSelection(
            current: current, wasCompact: false, compact: compact, hasExpandedRows: expanded,
        )
        #expect(selection == current)
    }

    /// Collapsing the last open editor at medium or large settles back down to
    /// compact so the dock doesn't strand empty space below the collapsed card.
    @Test(arguments: [PresentationDetent.medium, .large])
    func `collapsing the last open editor settles to compact`(current: PresentationDetent) {
        let selection = DockDetentPolicy.stagedSelection(
            current: current, wasCompact: false, compact: compact, hasExpandedRows: false,
            settleWhenCollapsed: true,
        )
        #expect(selection == compact)
    }

    /// Deleting the last staged dose at medium or large collapses to the bare
    /// search pill rather than stranding the user in full-screen browse.
    @Test(arguments: [PresentationDetent.medium, .large])
    func `emptying the tray collapses to peek outside search`(current: PresentationDetent) {
        let selection = DockDetentPolicy.emptySelection(
            current: current, searchActive: false, collapseToPeek: true,
        )
        #expect(selection == peek)
    }

    /// An active search stays at large even when the tray empties.
    @Test
    func `emptying the tray during search stays at large`() {
        let selection = DockDetentPolicy.emptySelection(
            current: .large, searchActive: true, collapseToPeek: true,
        )
        #expect(selection == .large)
    }

    // MARK: Overflow under the commit bar

    /// The bare search pill already overflows its region, so an editor opening
    /// over it is the only thing that changes: the overflow has to count then,
    /// or the dock never grows and the bar covers the editor's last rows.
    @Test
    func `overflow seen before an editor opens counts once it opens`() {
        let geometry = DockSheetGeometry()
        geometry.setRegionOverflows(true)
        #expect(!geometry.contentOverflows)

        geometry.setHasOpenEditor(true)
        #expect(geometry.contentOverflows)

        geometry.setHasOpenEditor(false)
        #expect(!geometry.contentOverflows)
    }

    @Test
    func `a tall editor opens straight at large instead of clipping behind the commit bar at medium`() {
        let fromPeek = DockDetentPolicy.stagedSelection(
            current: peek, wasCompact: false, compact: compact, hasExpandedRows: true,
            prefersLargeForEditor: true,
        )
        #expect(fromPeek == .large)

        let fromMedium = DockDetentPolicy.stagedSelection(
            current: .medium, wasCompact: false, compact: compact, hasExpandedRows: true,
            prefersLargeForEditor: true,
        )
        #expect(fromMedium == .large)
    }

    @Test
    func `an editor that fits does not overflow`() {
        let geometry = DockSheetGeometry()
        geometry.setHasOpenEditor(true)
        #expect(!geometry.contentOverflows)

        geometry.setRegionOverflows(true)
        geometry.setRegionOverflows(false)
        #expect(!geometry.contentOverflows)
    }

    // MARK: Empty-state peek safe-area guard & due badge copy

    @Test
    func `empty peek overlap check flags home-indicator intrusion at 390x844 and clears settled platter`() {
        // Clipped 390x844pt platter parked at 50pt from bottom (QA3-P2-03).
        #expect(QuickLogDockMetrics.isPeekOverlappingBottomEdge(
            platterMinY: 794,
            platterMaxY: 864,
            windowMaxY: 844,
            bottomSafeArea: 34,
        ))
        // Settled 390x844pt platter floating 28pt above bottom, clearing the home indicator.
        #expect(!QuickLogDockMetrics.isPeekOverlappingBottomEdge(
            platterMinY: 746,
            platterMaxY: 816,
            windowMaxY: 844,
            bottomSafeArea: 34,
        ))
        // Settled 440x956pt platter floating cleanly above the home indicator.
        #expect(!QuickLogDockMetrics.isPeekOverlappingBottomEdge(
            platterMinY: 857,
            platterMaxY: 928,
            windowMaxY: 956,
            bottomSafeArea: 34,
        ))
    }

    @Test
    func `DockDueBadge uses grammatical singular and plural text and defaults to decorative`() {
        #expect(DockDueBadge.accessibilityText(for: 1) == "1 med due")
        #expect(DockDueBadge.accessibilityText(for: 2) == "2 meds due")
        #expect(DockDueBadge.accessibilityText(for: 5) == "5 meds due")
        #expect(DockDueBadge(count: 1).isDecorative)
    }
}
