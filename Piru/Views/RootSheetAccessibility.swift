import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// Hides the underlying tab tree, bottom accessory, and covered modal layers
/// from assistive tech while any modal sheet, full-screen cover, or alert is
/// presented above them.
struct RootSheetAccessibilityModifier: ViewModifier {
    let navigator: AppNavigator

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(!navigator.sheetStack.isEmpty)
        #if os(iOS)
            .background(ModalAccessibilityIsolator(
                trigger: navigator.sheetStack.count,
                keepsFullScreenCoverWithDock: navigator.sheetStack.first?.presentsAsFullScreenCover == true,
            ))
        #endif
    }
}

#if os(iOS)
    /// Synchronizes UIKit `accessibilityElementsHidden` across the window's
    /// modal presentation chain whenever any `.sheet`, `.fullScreenCover`, or
    /// alert presents or dismisses (including local sheets not routed through
    /// `AppNavigator`). SwiftUI's `.accessibilityHidden(true)` does not hide a
    /// `UITabBarController` or covered presenter views from `AXUIElement` /
    /// VoiceOver clients on iOS 27; setting `accessibilityElementsHidden` on
    /// covered presenters' UIKit views prunes them cleanly while keeping Quick
    /// Log's undimmed dock cover and `.popover` tips reachable.
    private struct ModalAccessibilityIsolator: UIViewRepresentable {
        let trigger: Int
        let keepsFullScreenCoverWithDock: Bool

        func makeUIView(context _: Context) -> IsolatorView {
            IsolatorView()
        }

        func updateUIView(_ uiView: IsolatorView, context _: Context) {
            uiView.keepsFullScreenCoverWithDock = keepsFullScreenCoverWithDock
            uiView.scheduleSync()
        }

        final class IsolatorView: UIView {
            var keepsFullScreenCoverWithDock = false
            /// Syncs whenever the window's or its root view's layers change.
            private var layerChanges: [Task<Void, Never>] = []
            private var hiddenViews = NSHashTable<UIView>.weakObjects()
            private var pendingResyncs: Task<Void, Never>?

            init() {
                super.init(frame: .zero)
                isUserInteractionEnabled = false
                isAccessibilityElement = false
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) {
                nil
            }

            override func willMove(toWindow newWindow: UIWindow?) {
                if newWindow == nil {
                    teardown()
                }
                super.willMove(toWindow: newWindow)
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                installObservers()
                scheduleSync()
            }

            private func installObservers() {
                stopLayerChanges()
                guard let window else { return }
                layerChanges = [window.layer, window.rootViewController?.view.layer].compactMap { layer in
                    guard let changes = layer?.changes(of: \.sublayers) else { return nil }
                    return Task { [weak self] in
                        for await _ in changes {
                            self?.scheduleSync()
                        }
                    }
                }
            }

            private func stopLayerChanges() {
                for task in layerChanges {
                    task.cancel()
                }
                layerChanges = []
            }

            private func teardown() {
                stopLayerChanges()
                cancelPendingResyncs()
                restoreAllHiddenViews()
            }

            private func cancelPendingResyncs() {
                pendingResyncs?.cancel()
                pendingResyncs = nil
            }

            /// Syncs now, on the next main-actor turn, and again 0.15, 0.45 and
            /// 0.75 s on, while a presentation settles.
            func scheduleSync() {
                syncNow()
                cancelPendingResyncs()
                pendingResyncs = Task { [weak self] in
                    self?.syncNow()
                    var elapsed = 0.0
                    for mark in [0.15, 0.45, 0.75] {
                        guard await (try? Task.sleep(for: .seconds(mark - elapsed))) != nil else { return }
                        elapsed = mark
                        self?.syncNow()
                    }
                }
            }

            private func syncNow() {
                guard let root = window?.rootViewController else {
                    restoreAllHiddenViews()
                    return
                }
                let chain = Self.activePresentationChain(from: root)
                for controller in chain {
                    if let coordinator = controller.transitionCoordinator {
                        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                            Task { [weak self] in
                                self?.syncNow()
                            }
                        }
                    }
                }
                guard chain.count > 1 else {
                    restoreAllHiddenViews()
                    return
                }

                let visible = Self.visibleViewControllers(
                    in: chain,
                    keepsFullScreenCoverWithDock: keepsFullScreenCoverWithDock,
                )
                let visibleIDs = Set(visible.map(ObjectIdentifier.init))
                let visibleViews = visible.compactMap(\.view)
                var desiredHidden: [UIView] = []

                for controller in chain where !visibleIDs.contains(ObjectIdentifier(controller)) {
                    guard let view = controller.view else { continue }
                    Self.collectViewsToHide(from: view, preserving: visibleViews, into: &desiredHidden)
                }

                let desiredIDs = Set(desiredHidden.map(ObjectIdentifier.init))
                for previous in hiddenViews.allObjects where !desiredIDs.contains(ObjectIdentifier(previous)) {
                    if previous.accessibilityElementsHidden {
                        previous.accessibilityElementsHidden = false
                    }
                }

                let nextHidden = NSHashTable<UIView>.weakObjects()
                for view in desiredHidden {
                    if !view.accessibilityElementsHidden {
                        view.accessibilityElementsHidden = true
                    }
                    nextHidden.add(view)
                }
                hiddenViews = nextHidden

                // Reinforce VoiceOver modal containment on single topmost
                // modals without overriding Quick Log's unmasked dock cover.
                if visible.count == 1, let topView = visible[0].view {
                    if topView.accessibilityElementsHidden {
                        topView.accessibilityElementsHidden = false
                    }
                    if !topView.accessibilityViewIsModal {
                        topView.accessibilityViewIsModal = true
                    }
                } else {
                    for controller in visible {
                        if let view = controller.view, view.accessibilityElementsHidden {
                            view.accessibilityElementsHidden = false
                        }
                    }
                }
            }

            private func restoreAllHiddenViews() {
                for view in hiddenViews.allObjects where view.accessibilityElementsHidden {
                    view.accessibilityElementsHidden = false
                }
                hiddenViews.removeAllObjects()
            }

            private static func activePresentationChain(from root: UIViewController) -> [UIViewController] {
                var chain: [UIViewController] = [root]
                var current = root
                while let next = nextPresented(from: current) {
                    if next is UISearchController {
                        break
                    }
                    if next.modalPresentationStyle == .popover, !(next is UIAlertController) {
                        break
                    }
                    if !next.isBeingDismissed, next.viewIfLoaded?.window != nil {
                        chain.append(next)
                    }
                    current = next
                }
                return chain
            }

            private static func nextPresented(from controller: UIViewController) -> UIViewController? {
                if let presented = controller.presentedViewController {
                    return presented
                }
                for child in controller.children {
                    if let presented = nextPresented(from: child) {
                        return presented
                    }
                }
                return nil
            }

            private static func visibleViewControllers(
                in chain: [UIViewController],
                keepsFullScreenCoverWithDock: Bool,
            ) -> [UIViewController] {
                guard chain.count > 1, let top = chain.last else { return chain }
                // Quick Log presents a persistent undimmed dock sheet on top of
                // its full-screen cover (chain: [root, cover, dock]). Keep both
                // cover and dock reachable while hiding the tab root underneath;
                // once a deeper modal or confirmation dialog stacks above the
                // dock (chain.count >= 4), isolate that topmost modal alone.
                if keepsFullScreenCoverWithDock, chain.count == 3 {
                    return [chain[1], top]
                }
                return [top]
            }

            private static func collectViewsToHide(
                from candidate: UIView,
                preserving visibleViews: [UIView],
                into result: inout [UIView],
            ) {
                if visibleViews.contains(where: { $0 === candidate }) {
                    return
                }
                if visibleViews.contains(where: { $0.isDescendant(of: candidate) }) {
                    for subview in candidate.subviews {
                        collectViewsToHide(from: subview, preserving: visibleViews, into: &result)
                    }
                    return
                }
                result.append(candidate)
            }
        }
    }
#endif
