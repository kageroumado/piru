import Foundation
import GRDB
import os
import Synchronization
#if canImport(UIKit)
    import UIKit
#endif

/// Keeps GRDB connections from holding a file lock at the moment iOS suspends
/// the process, which RunningBoard punishes with a `0xdead10cc` kill — the
/// dominant crash signature across TestFlight builds 21 through 52.
///
/// Every GRDB connection that can take a lock is opened with
/// `observesSuspensionNotifications`; this type posts GRDB's suspend and resume
/// notifications at the lifecycle edges. A suspended connection interrupts the
/// statement in flight, releases its lock, and refuses new locks until resumed.
/// The user-prefs store runs in WAL mode, so its reads keep working while
/// suspended; only writes throw, and those are user-driven foreground work.
///
/// The substance databases need none of this: they are opened `immutable`, so
/// SQLite never locks them at all (see `SubstanceStore.immutableSQLiteURI(for:)`).
///
/// Background execution that reads or writes a suspended connection wraps
/// itself in ``withResumed(_:)`` — the BGTask refresh of the Live Activity, the
/// pre-background sync pass and the push-woken pass do — so the work runs
/// unsuspended and the connection is suspended again once the last such work
/// ends with the app still in the background.
nonisolated enum DatabaseSuspension {
    private static let state = Mutex(State())

    /// Whether the databases are suspended now.
    static var isSuspended: Bool {
        state.withLock { $0.isSuspended }
    }

    /// Observe the app's background/foreground transitions. Call once at launch.
    static func install() {
        #if canImport(UIKit) && !os(watchOS)
            let center = NotificationCenter.default
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil,
            ) { _ in suspend() }
            center.addObserver(
                forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil,
            ) { _ in resume() }
            // A launch that ``launchedInBackground()`` read as a background one and that
            // turns out to be the user's: active is always the foreground.
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil,
            ) { _ in resume() }
        #endif
    }

    #if canImport(UIKit) && !os(watchOS)
        /// Whether this run began in the background (a push or a background task woke the app).
        /// Such a launch posts no `didEnterBackground`, so this also marks the databases as
        /// backgrounded. Read once the scene exists: `applicationState` reads `.background` too
        /// early in a scene app's launch.
        @MainActor
        static func launchedInBackground() -> Bool {
            guard UIApplication.shared.applicationState == .background else { return false }
            Logger.databaseSuspension.info("Launched in the background: databases suspended outside background work")
            suspend()
            return true
        }
    #endif

    /// Brings a connection opened just now in line with the suspension. GRDB starts every
    /// connection unsuspended and follows only the notifications posted after it opens, so one
    /// opened in the background outside ``withResumed(_:)`` would otherwise take locks into
    /// suspension. Call right after opening a connection that observes suspension; posting
    /// again leaves the ones already suspended as they are.
    static func adoptCurrentState() {
        state.withLock { state in
            guard state.isSuspended else { return }
            NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
        }
    }

    /// The app went to the background: release and refuse database locks, unless background
    /// work inside ``withResumed(_:)`` is running, in which case its end suspends them.
    static func suspend() {
        update { $0.inBackground = true }
    }

    /// The app is coming back to the foreground: allow database locks again.
    static func resume() {
        update { $0.inBackground = false }
    }

    /// Run background work with the databases resumed. When it ends they are suspended again
    /// only if the app is still in the background and no other such work runs: a pass that
    /// outlives the app's return to the foreground leaves them resumed.
    static func withResumed<T>(_ body: () async throws -> T) async rethrows -> T {
        update { $0.held += 1 }
        defer { update { $0.held -= 1 } }
        return try await body()
    }

    /// Changes the state and posts GRDB's notification when that moves the suspension. The
    /// post happens under the lock, so two threads' transitions reach GRDB in the order they
    /// took effect; GRDB's observers only set a flag and interrupt, and never call back here.
    private static func update(_ change: (inout State) -> Void) {
        state.withLock { state in
            let before = state.isSuspended
            change(&state)
            let after = state.isSuspended
            guard after != before else { return }
            if after {
                NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
                Logger.databaseSuspension.debug("Databases suspended")
            } else {
                NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
                Logger.databaseSuspension.debug("Databases resumed")
            }
        }
    }

    /// Suspended exactly while the app is in the background and no ``withResumed(_:)`` work runs.
    nonisolated struct State {
        var inBackground = false
        var held = 0

        var isSuspended: Bool {
            inBackground && held == 0
        }
    }
}
