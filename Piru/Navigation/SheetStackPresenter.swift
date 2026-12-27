import SwiftUI

/// Recursively renders the navigator's `sheetStack` by attaching one
/// `.sheet(item:)` modifier per depth level. Each level binds to its own
/// stack index so SwiftUI's identity-preserving sheet diffing works normally.
///
/// The visible depth is capped at ``AppNavigator/maxSheetDepth``: iOS doesn't
/// render deeper stacks reliably.
struct SheetStackPresenter: ViewModifier {
    @Bindable var navigator: AppNavigator

    func body(content: Content) -> some View {
        content.modifier(SheetLayer(navigator: navigator, depth: 0))
    }
}

/// A single layer of the sheet stack. Each layer reads its own depth, presents
/// the sheet at that depth (if any), and recurses one level deeper inside the
/// presented content.
private struct SheetLayer: ViewModifier {
    @Bindable var navigator: AppNavigator
    let depth: Int

    #if os(macOS)
        @State private var lock = AppLockStore.shared
    #endif

    /// Locked, no sheet shows: on a Mac the lock screen is drawn inside the
    /// window, under its sheets. iOS draws it in a window above them.
    private var shut: Bool {
        #if os(macOS)
            lock.isLocked
        #else
            false
        #endif
    }

    func body(content: Content) -> some View {
        if depth >= AppNavigator.maxSheetDepth {
            content
        } else {
            let shut = self.shut
            // Two presentation containers share this depth: routes that want a
            // full-screen cover (quick log — Maps-style, with its own dock sheet
            // on top) and everything else as a regular sheet. The bindings are
            // mutually exclusive per route, so at most one presents at a time.
            //
            // The cover branch does NOT wrap the next layer: quick log keeps a
            // persistent dock sheet presented for its whole lifetime, which
            // occupies the cover's only presentation slot — a nested sheet
            // attached here could never present. The cover's content mounts the
            // next layer on the dock instead, via
            // ``hostsNestedNavigatorSheets(_:)``.
            content
                // The quick-log cover clears its transition view's
                // `accessibilityViewIsModal` (see `CoverAccessibilityUnmasker`)
                // so VoiceOver can reach the dock sheet at undimmed detents —
                // which un-hides this presenting layer as a side effect. Hide
                // it explicitly while a cover is up; regular sheets keep the
                // system's own modality handling.
                .accessibilityHidden(coverPresentedHere)
                .sheet(item: binding(fullScreen: false, shut: shut)) { route in
                    routeContent(route)
                        .modifier(SheetLayer(navigator: navigator, depth: depth + 1))
                    #if os(macOS)
                        // A `List` or `Form` has no height of its own and a
                        // macOS sheet sizes to its content, so without a frame
                        // most sheets open as a bare title bar. iOS sizes sheets
                        // by detent. The quick-log route below sizes itself.
                        .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
                    #endif
                }
            #if os(iOS)
                .fullScreenCover(item: binding(fullScreen: true)) { route in
                    // swiftlint:disable:next redundant_discardable_let
                    let _ = assert(
                        depth == 0,
                        "fullScreenCover route at depth \(depth); hostsNestedNavigatorSheets hardcodes nested depth 1",
                    )
                    routeContent(route)
                }
            #else
                .sheet(item: binding(fullScreen: true, shut: shut)) { route in
                    routeContent(route)
                }
            #endif
        }
    }

    private func routeContent(_ route: SheetRoute) -> some View {
        SheetRouteView(route: route, depth: depth)
            .environment(\.appNavigator, navigator)
            // A language switch from Settings rebuilds the sheet it was made in,
            // so its navigation title and every string its body computed are
            // read again; the sheet itself stays up.
            .id(AppLanguageModel.shared.localization)
    }

    /// Whether the route at this depth is currently presented as a
    /// full-screen cover (drives the explicit accessibility hide above).
    private var coverPresentedHere: Bool {
        guard navigator.sheetStack.indices.contains(depth) else { return false }
        return navigator.sheetStack[depth].presentsAsFullScreenCover
    }

    /// Binds the route at this depth, filtered to one presentation style, and
    /// to nothing while `shut`. Setting `nil` from the system (swipe down, tap
    /// outside) dismisses the top sheet by trimming the stack.
    private func binding(fullScreen: Bool, shut: Bool = false) -> Binding<SheetRoute?> {
        Binding(
            get: {
                guard !shut, navigator.sheetStack.indices.contains(depth) else { return nil }
                let route = navigator.sheetStack[depth]
                return route.presentsAsFullScreenCover == fullScreen ? route : nil
            },
            set: { newValue in
                if newValue == nil {
                    // System dismissed the sheet at this depth — trim the
                    // stack to here, discarding any deeper sheets (they're
                    // gone because their host went away).
                    navigator.truncateSheetStack(to: depth)
                }
            },
        )
    }
}

extension SheetRoute {
    /// Routes presented as a `fullScreenCover` rather than a sheet. Quick log
    /// is full-screen so its staging dock can layer on top as the *only*
    /// detented sheet (Apple Maps model: browse behind, resizable dock over).
    /// It presents only at depth 0 (``AppNavigator/present(_:replacingTop:)``).
    var presentsAsFullScreenCover: Bool {
        if case .quickLog = self { return true }
        return false
    }
}

extension View {
    /// Mounts the navigator's nested sheet layers (depth ≥ 1) on this view.
    ///
    /// The quick-log cover presents a persistent dock sheet that occupies its
    /// only presentation slot, so `SheetLayer` deliberately does not wrap a
    /// cover's content with the next layer. The dock's content attaches this
    /// instead, so navigator sheets launched from quick log (Manage Routines,
    /// Edit Routine…) stack *on the dock*. Hardcodes depth 1 — quick log is
    /// only ever presented at depth 0.
    func hostsNestedNavigatorSheets(_ navigator: AppNavigator) -> some View {
        modifier(SheetLayer(navigator: navigator, depth: 1))
    }

    /// Presents `navigator.sheetStack` as nested sheets. Attach at the root of
    /// the scene above the tab view; do not attach multiple times in the
    /// hierarchy.
    ///
    func sheetStackPresenter(_ navigator: AppNavigator) -> some View {
        modifier(SheetStackPresenter(navigator: navigator))
    }
}
