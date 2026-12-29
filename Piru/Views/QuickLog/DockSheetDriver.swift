import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// Moves the quick-log dock's sheet between detents: grows the SwiftUI detent
/// set to hold the target, then selects it through UIKit (a per-frame ramp for
/// height-to-height moves, `animateChanges` for the rest) and prunes the
/// members the move left behind. Made fresh by ``QuickLogDock`` from its two
/// detent bindings and the bookkeeping box, which hold all of its state.
struct DockSheetDriver {
    @Binding private var detent: PresentationDetent
    @Binding private var detents: Set<PresentationDetent>
    private let bookkeeping: DockDetentBookkeeping

    init(
        detent: Binding<PresentationDetent>,
        detents: Binding<Set<PresentationDetent>>,
        bookkeeping: DockDetentBookkeeping,
    ) {
        _detent = detent
        _detents = detents
        self.bookkeeping = bookkeeping
    }

    /// Replace the detent set and animate the selection over to `selection`
    /// through UIKit's own machinery.
    ///
    /// SwiftUI's binding path can't animate this: it applies a detent-set
    /// swap + selection change as a snap, and even a pure selection change
    /// animates as a Core Animation interpolation of the platter against a
    /// content laid out once at final size — displacing bottom-pinned content
    /// (the chips + Log bar) by the whole height delta. UIKit's
    /// `UISheetPresentationController.animateChanges` is the API the system
    /// itself uses and resizes correctly, but SwiftUI doesn't expose it — so
    /// the sheet's presenting controller is memoized by ``SheetHostProbe``
    /// and driven directly: (1) this update grows the SwiftUI detent set to a
    /// superset so the target member exists; (2) one runloop turn later (the
    /// members have reached UIKit) the matching UIKit detent is selected
    /// inside `animateChanges`, with the SwiftUI selection binding synced to
    /// the same member so the model agrees; (3) when the move settles the
    /// stale members are pruned so they never become resting stops.
    func applyDetents(
        _ target: Set<PresentationDetent>,
        selecting selection: PresentationDetent,
        height: CGFloat? = nil,
        onSettled: (() -> Void)? = nil,
    ) {
        bookkeeping.generation &+= 1
        let generation = bookkeeping.generation
        // Queued, not captured: if this move is superseded before it lands,
        // its completion below is dropped, and the callback must still run
        // when the superseding move settles (see ``PendingSettleQueue``).
        bookkeeping.pendingSettled.enqueue(onSettled)
        guard selection != detent else {
            detents = target
            settle()
            return
        }
        // Target members plus the *outgoing* selection as a bridge until the
        // move lands. Members outside the target drop immediately — removing
        // a non-selected detent never moves the sheet, and a lingering
        // member can be actively harmful (UIKit auto-expands to the largest
        // member when the keyboard appears, so capping a search at medium
        // only works if `.large` is already gone).
        detents = target.union([detent])
        Task { @MainActor in
            guard generation == bookkeeping.generation else { return }
            #if canImport(UIKit)
                guard let sheet = bookkeeping.host.sheetController else {
                    detent = selection
                    detents = target
                    settle()
                    return
                }
                // Wait for the new member to actually reach UIKit. One runloop
                // turn usually suffices, but a menu dismissing (the Food and
                // When chips) delays SwiftUI's push past it; the late push then
                // replaced the ramp's detent mid-move, UIKit fell back to the
                // smallest member, and the dock dipped to the pill and back.
                if let height {
                    for _ in 0 ..< Self.memberWaitFrames where !sheetHasMember(height: height, in: sheet) {
                        try? await Task.sleep(for: .milliseconds(16))
                        guard generation == bookkeeping.generation else { return }
                    }
                }
                animateSelection(selection, height: height, in: sheet) {
                    guard generation == bookkeeping.generation else { return }
                    detents = target
                    settle()
                }
            #else
                detent = selection
                detents = target
                settle()
            #endif
        }
    }

    /// Runs everything waiting on the sheet to settle — including callbacks
    /// registered by moves this one superseded.
    private func settle() {
        for callback in bookkeeping.pendingSettled.drain() {
            callback()
        }
    }

    /// Animate a pure selection move on the next runloop turn. In-update
    /// moves share the triggering content mutation's transaction and snap —
    /// see ``applyDetents(_:selecting:height:onSettled:)``. The target must
    /// already be a member of ``detents``.
    func moveDetent(to selection: PresentationDetent, height: CGFloat? = nil) {
        applyDetents(detents, selecting: selection, height: height)
    }

    #if canImport(UIKit)
        /// Animates the sheet to `selection` through the memoized UIKit handle.
        ///
        /// Height→height moves ramp a mutable detent per display frame (see
        /// ``animateHeightDetent(in:from:to:onSettled:)``): both `animateChanges`
        /// and SwiftUI's binding animate the platter as a Core Animation
        /// interpolation over content laid out once at final size, which
        /// displaces everything (the whole dock, search bar to Log button, dips
        /// by the height delta and rides back). Only
        /// per-frame layout — what a real drag does — keeps the bottom-pinned
        /// bar stationary.
        ///
        /// Two kinds of move go through `animateChanges` instead:
        /// `.medium`/`.large` (search, editors — full content swaps where
        /// displacement doesn't read), and the shrink to the bare *peek* pill.
        /// The smallest detent's resting look is the floating pill (scaled,
        /// lifted off the bottom edge), which only UIKit can animate into — a
        /// ramp that lands on the logical height leaves UIKit to morph the pill
        /// treatment afterwards, so the search bar drifts to its spot after the
        /// resize has visibly finished. The displacement artifact
        /// needs *bottom-pinned* visible content, and a dock headed to bare has
        /// none: the commit bar is hidden and the suggestions suppressed — only
        /// the top-pinned search bar rides the platter, which CA animates
        /// correctly, in one continuous settle like a released drag.
        private func animateSelection(
            _ selection: PresentationDetent,
            height: CGFloat?,
            in sheet: UISheetPresentationController,
            completion: @escaping @MainActor () -> Void,
        ) {
            if let height, let fromLogical = currentLogicalHeight(),
               selection != QuickLogDockMetrics.peekDetent {
                animateHeightDetent(in: sheet, from: fromLogical, to: height) {
                    // Land the model on geometry that is already exactly there:
                    // an un-animated selection change re-resolves the sheet to
                    // the height the ramp just left it at.
                    detent = selection
                    completion()
                }
                return
            }
            bookkeeping.frameAnimator.cancel()
            bookkeeping.rampLogicalTarget = nil
            var identifier: UISheetPresentationController.Detent.Identifier?
            if selection == .medium {
                identifier = .medium
            } else if selection == .large {
                identifier = .large
            } else if let height {
                let context = SheetDetentResolutionContext(
                    containerTraitCollection: sheet.traitCollection,
                    maximumDetentValue: maximumDetentValue(of: sheet),
                )
                identifier = sheet.detents.first { candidate in
                    guard candidate.identifier != .medium, candidate.identifier != .large,
                          let resolved = candidate.resolvedValue(in: context) else { return false }
                    return abs(resolved - height) < 1
                }?.identifier
            }
            guard let identifier else {
                // No UIKit counterpart found — fall back to the binding.
                withAnimation(.snappy) { detent = selection }
                completion()
                return
            }
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                MainActor.assumeIsolated { completion() }
            }
            sheet.animateChanges {
                sheet.selectedDetentIdentifier = identifier
            }
            CATransaction.commit()
            // Sync the SwiftUI model to the member UIKit is now moving to — same
            // underlying detent, so SwiftUI's re-application is a no-op.
            detent = selection
        }

        /// Numeric height of the *current* selection: the in-flight ramp target
        /// when one is running (chained retargets), otherwise the resting value
        /// tracked by the dock's `detentChanged(from:to:)`. `nil` for `.medium`/`.large`.
        private func currentLogicalHeight() -> CGFloat? {
            bookkeeping.rampLogicalTarget ?? bookkeeping.restingLogicalHeight
        }

        /// The interpolated drag, through the controller's own machinery: a
        /// custom detent with a *mutable* height is injected and selected
        /// un-animated (it resolves to the current height — no motion), then the
        /// height is eased on a display link with `invalidateDetents()` per tick.
        /// Each invalidation re-resolves the detent and runs the sheet's full
        /// resize path at the new height — real layout every frame, exactly like
        /// the pan gesture, with none of the controller's bookkeeping bypassed.
        /// Never write `presentedView.frame` directly: the controller reasserts
        /// its own frame and compensates with residual scale transforms that
        /// accumulate into permanent layout corruption.
        private func animateHeightDetent(
            in sheet: UISheetPresentationController,
            from fromLogical: CGFloat,
            to toLogical: CGFloat,
            onSettled: @escaping @MainActor () -> Void,
        ) {
            // Chained retarget: continue from the ramp's live height.
            let start = bookkeeping.rampLogicalTarget != nil ? bookkeeping.rampDetent.height : fromLogical
            bookkeeping.rampLogicalTarget = toLogical
            bookkeeping.rampDetent.height = start
            installRampDetent(in: sheet)
            bookkeeping.frameAnimator.run(from: start, to: toLogical) { height in
                bookkeeping.rampDetent.height = height
                // Self-heal: a SwiftUI presentation update mid-ramp can rewrite
                // the sheet's detents/selection; re-assert before invalidating.
                installRampDetent(in: sheet)
                sheet.invalidateDetents()
            } completion: {
                bookkeeping.rampLogicalTarget = nil
                handOffRamp(in: sheet, at: toLogical)
                onSettled()
            }
        }

        /// Moves UIKit's selection from the ramp's detent onto the real member at
        /// the landing height and drops the ramp detent, before SwiftUI's own
        /// update arrives. Left to SwiftUI, the new detent list could land ahead
        /// of the new selection (a dismissing menu reorders them): the sheet then
        /// had no valid selection for a frame, fell to the smallest member, and
        /// the dock dipped to the pill and sprang back.
        private func handOffRamp(in sheet: UISheetPresentationController, at height: CGFloat) {
            guard let identifier = memberIdentifier(height: height, in: sheet) else { return }
            sheet.selectedDetentIdentifier = identifier
            sheet.detents.removeAll { $0.identifier == MutableSheetDetent.identifier }
        }

        /// Ensures the mutable ramp detent is a member of the sheet's detents and
        /// is the selection (both idempotent — no-ops while already installed).
        private func installRampDetent(in sheet: UISheetPresentationController) {
            if !sheet.detents.contains(where: { $0.identifier == MutableSheetDetent.identifier }) {
                sheet.detents += [bookkeeping.rampDetent.detent]
            }
            if sheet.selectedDetentIdentifier != MutableSheetDetent.identifier {
                sheet.selectedDetentIdentifier = MutableSheetDetent.identifier
            }
        }

        /// About half a second at 60 Hz: long enough for a presentation update
        /// delayed by a dismissing menu, short enough that a lost one can't stall
        /// the move.
        private static let memberWaitFrames = 30

        /// Whether the sheet's own detents already hold one at `height`.
        private func sheetHasMember(height: CGFloat, in sheet: UISheetPresentationController) -> Bool {
            memberIdentifier(height: height, in: sheet) != nil
        }

        /// The identifier of the sheet's own `.height` member at `height`, if any.
        func memberIdentifier(
            height: CGFloat,
            in sheet: UISheetPresentationController,
        ) -> UISheetPresentationController.Detent.Identifier? {
            let context = SheetDetentResolutionContext(
                containerTraitCollection: sheet.traitCollection,
                maximumDetentValue: maximumDetentValue(of: sheet),
            )
            // Only custom `.height` members: the system medium/large detents
            // raise an NSException when resolved outside the sheet's own pass.
            return sheet.detents.first { candidate in
                guard candidate.identifier != .medium, candidate.identifier != .large,
                      candidate.identifier != MutableSheetDetent.identifier,
                      let resolved = candidate.resolvedValue(in: context) else { return false }
                return abs(resolved - height) < 1
            }?.identifier
        }

        /// The container height `.height` detents resolve against — only needs to
        /// exceed the dock's real heights for exact matching, so the fallback is
        /// generous.
        private func maximumDetentValue(of sheet: UISheetPresentationController) -> CGFloat {
            guard let container = sheet.containerView else { return 2_000 }
            return container.bounds.height - container.safeAreaInsets.top
        }
    #endif
}
