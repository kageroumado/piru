import SwiftUI

/// What covers Piru: the lock screen while App Lock holds it shut, or a blur
/// while the app is in the app switcher. It draws over the journal, so neither
/// ever rebuilds the tree underneath.
struct PrivacyShield: View {
    /// The scene is frontmost.
    let isActive: Bool

    @State private var lock = AppLockStore.shared
    @State private var privacy = PrivacyStore.shared

    var body: some View {
        if lock.isLocked {
            AppLockScreen(isActive: isActive)
        } else if !isActive, privacy.blursAppSwitcher {
            // The card keeps Piru's colors and reads as an ordinary app.
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

#if !os(iOS)
    extension View {
        /// Covers this view with the lock screen while Piru is locked, and
        /// runs the Lock After clock off the scene's phase.
        ///
        /// iOS covers the whole scene from a window of its own instead
        /// (``PrivacyShieldWindows``): a sheet is presented above everything
        /// in this tree.
        func privacyShield() -> some View {
            modifier(PrivacyShieldModifier())
        }
    }

    private struct PrivacyShieldModifier: ViewModifier {
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.appNavigator) private var navigator
        @State private var lock = AppLockStore.shared

        func body(content: Content) -> some View {
            content
                .accessibilityHidden(lock.isLocked)
                // Nothing under the lock screen takes a click or a key.
                .disabled(lock.isLocked)
                .overlay { PrivacyShield(isActive: true) }
            #if !os(macOS)
                .modifier(LockAfterClock())
            #endif
                .onChange(of: lock.isLocked) { _, locked in
                    // A sheet sits above the overlay, so it closes with the lock.
                    if locked { navigator.dismissAll() }
                }
                .onChange(of: navigator.sheetStack.isEmpty) { _, isEmpty in
                    // And none opens over it: a menu command or a link that
                    // arrives while Piru is locked presents nothing.
                    if lock.isLocked, !isEmpty { navigator.dismissAll() }
                }
        }
    }
#endif

#if !os(iOS) && !os(macOS)
    /// Runs Lock After off the scene's move to and from the background. A Mac
    /// runs it off the whole app instead (``LockAfterAppClock``).
    private struct LockAfterClock: ViewModifier {
        @Environment(\.scenePhase) private var scenePhase
        @State private var lock = AppLockStore.shared

        func body(content: Content) -> some View {
            content
                .onChange(of: scenePhase) { old, phase in
                    if phase == .background {
                        lock.movedToBackground()
                    } else if old == .background {
                        lock.returningToForeground()
                    }
                }
        }
    }
#endif

#if os(macOS)
    /// Runs Lock After off the moments Piru stops and starts being in use on
    /// a Mac: the app going to the back and coming forward again. It listens
    /// for the whole process, so the clock runs with every window closed,
    /// while the menu bar item still shows the journal.
    enum LockAfterAppClock {
        private static var observers: [NSObjectProtocol] = []

        static func install() {
            guard observers.isEmpty else { return }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { AppLockStore.shared.movedToBackground() }
                },
                center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { AppLockStore.shared.returningToForeground() }
                },
            ]
        }
    }
#endif
