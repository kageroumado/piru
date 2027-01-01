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
/// Background execution that reads or writes a suspended connection runs with the databases
/// resumed for as long as the process is sure to run, and they are suspended again when that
/// time is up, even under work still running. Work that starts as the app leaves the foreground
/// (the pre-background sync pass) takes ``withResumed(_:)``, which asks iOS for background time
/// and holds the databases for it. Work a wake runs (the push-woken sync pass, the refresh tasks
/// for the Live Activity and the med reminders) runs inside ``withResumedInWake(limit:_:)``,
/// which holds them for the time iOS gives every wake.
nonisolated enum DatabaseSuspension {
    private static let state = Mutex(State())
    /// The app-state observers. The center removes an observer once its token is released.
    private static let observers = Mutex<[NotificationCenter.ObservationToken]>([])

    /// Whether the databases are suspended now.
    static var isSuspended: Bool {
        state.withLock { $0.isSuspended }
    }

    /// Whether the app is in the background now, whether or not work holds the databases resumed.
    static var inBackground: Bool {
        state.withLock { $0.inBackground }
    }

    /// Whether background work holds a claim on resumed databases now.
    static var isHeld: Bool {
        state.withLock { $0.held > 0 }
    }

    /// Observe the app's background/foreground transitions on `center`, in place of any
    /// earlier call's. Call once at launch.
    static func install(on center: NotificationCenter = .default) {
        #if canImport(UIKit) && !os(watchOS)
            // Each observer runs synchronously with UIKit's post, so the databases are
            // suspended before the app is.
            let tokens = [
                center.addObserver(of: UIApplication.self, for: .didEnterBackground) { _ in suspend() },
                center.addObserver(of: UIApplication.self, for: .willEnterForeground) { _ in resume() },
                // A launch that ``launchedInBackground()`` read as a background one and that
                // turns out to be the user's: active is always the foreground.
                center.addObserver(of: UIApplication.self, for: .didBecomeActive) { _ in resume() },
            ]
            observers.withLock { $0 = tokens }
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

    /// The app went to the background: release and refuse database locks, unless background work
    /// holds them resumed, in which case the end of that work's time suspends them.
    static func suspend() {
        update { $0.inBackground = true }
    }

    /// The app is coming back to the foreground: allow database locks again.
    static func resume() {
        update { $0.inBackground = false }
    }

    /// Run work that starts as the app leaves the foreground with the databases resumed, for as
    /// long as the background time iOS grants it lasts. When the work ends they are suspended
    /// again only if the app is still in the background and no other such work runs: a pass
    /// that outlives the app's return to the foreground leaves them resumed.
    ///
    /// The work runs under a ``BackgroundActivity``, and its hold on the databases ends with
    /// that activity. Never let the hold last as long as the work alone: a sync pass waits on
    /// the network past the background time iOS gives, and a process suspended with the
    /// databases resumed is killed (`0xdead10cc`) for the lock it holds then, or for the one the
    /// pass takes when a later wake lets it run on. Work iOS grants no time runs with the
    /// databases as they are: suspended, with its statements refused, unless a claim around it
    /// or the foreground has them resumed.
    ///
    /// A wake's work (a push, a background task) never runs on this alone. A request for
    /// background time made inside a wake can be refused or last less than the wake, and work
    /// that waited on it would stop with it: sync, the reminders and the Live Activity would go
    /// quiet in the background with nothing to show for it. Such work runs inside
    /// ``withResumedInWake(limit:_:)``, where a call to this one only adds time.
    static func withResumed<T>(_ body: () async throws -> T) async rethrows -> T {
        let hold = Hold()
        let activity = await BackgroundActivity.begin("Database work in the background") {
            if hold.release() {
                logEnded("Background time ran out", cutOff: "databases suspended under work still running")
            }
        }
        // A grant iOS has taken back by now leaves nothing to take.
        if activity == nil || !hold.take() {
            logEnded("No background time", cutOff: "this work runs with the databases suspended")
        }
        // The locks go back before the process may be suspended.
        defer {
            hold.release()
            activity?.end()
        }
        return try await body()
    }

    /// The longest a wake's work keeps the databases resumed. iOS gives a silent push and a
    /// background refresh task about 30 s each, and the push handler answers within 25 s. The
    /// databases go back before that: a transaction in flight needs its next statement to give
    /// its lock up.
    static let wakeLimit: Duration = .seconds(20)

    /// Run a wake's work with the databases resumed: a silent push, a background refresh task.
    /// iOS keeps the process running for the wake itself, so the hold asks for nothing and ends
    /// with the work, with the work's task being cancelled (a background task's expiration
    /// cancels it), or after `limit`, whichever comes first. Work still running then goes on
    /// with the databases suspended, and its statements are refused.
    static func withResumedInWake<T>(
        limit: Duration = wakeLimit, _ body: () async throws -> T,
    ) async rethrows -> T {
        let hold = Hold()
        hold.take()
        let deadline = Task(name: "Database hold deadline") {
            do {
                try await Task.sleep(for: limit)
            } catch {
                return
            }
            if hold.release() {
                logEnded("The wake's time ran out", cutOff: "databases suspended under work still running")
            }
        }
        defer {
            deadline.cancel()
            hold.release()
        }
        return try await withTaskCancellationHandler {
            try await body()
        } onCancel: {
            if hold.release() {
                logEnded("The wake's work was cancelled", cutOff: "databases suspended under it")
            }
        }
    }

    /// Logs a claim that was refused, or that ended while its work still runs. Only an end that
    /// leaves the databases suspended cuts the work off, and only that one is logged at
    /// `notice`: a notice from here in a device's log means work was refused its statements.
    /// Under another claim (a wake's, around the push-woken pass's own request) or in the
    /// foreground the work goes on.
    private static func logEnded(_ cause: String, cutOff: String) {
        if isSuspended {
            Logger.databaseSuspension.notice("\(cause, privacy: .public): \(cutOff, privacy: .public)")
        } else {
            Logger.databaseSuspension.info(
                "\(cause, privacy: .public): the work goes on under another claim or in the foreground",
            )
        }
    }

    /// Whether `error` is a suspended connection refusing a statement or stopping one.
    static func refused(_ error: any Error) -> Bool {
        guard let error = error as? DatabaseError else { return false }
        return error.resultCode == .SQLITE_ABORT || error.resultCode == .SQLITE_INTERRUPT
    }

    /// One piece of background work's claim on resumed databases. It ends once: with the work,
    /// or when the time the process is sure to run for it is up before that.
    final nonisolated class Hold: Sendable {
        private nonisolated enum Phase { case unused, held, released }

        private let phase = Mutex(Phase.unused)

        /// Resumes the databases for this work, and answers whether it did: a claim whose time
        /// already ran out takes nothing.
        @discardableResult
        func take() -> Bool {
            DatabaseSuspension.update { state in
                let taken = phase.withLock { current in
                    guard current == .unused else { return false }
                    current = .held
                    return true
                }
                if taken { state.held += 1 }
                return taken
            }
        }

        /// Gives the claim up, and answers whether this call ended it. Safe to call more than
        /// once, and before ``take()``.
        @discardableResult
        func release() -> Bool {
            DatabaseSuspension.update { state in
                let wasHeld = phase.withLock { current in
                    defer { current = .released }
                    return current == .held
                }
                if wasHeld { state.held -= 1 }
                return wasHeld
            }
        }
    }

    /// Changes the state and posts GRDB's notification when that moves the suspension. The
    /// post happens under the lock, so two threads' transitions reach GRDB in the order they
    /// took effect; GRDB's observers only set a flag and interrupt, and never call back here.
    @discardableResult
    private static func update<Result>(_ change: (inout State) -> Result) -> Result {
        state.withLock { state in
            let before = state.isSuspended
            let result = change(&state)
            let after = state.isSuspended
            guard after != before else { return result }
            if after {
                NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
                Logger.databaseSuspension.debug("Databases suspended")
            } else {
                NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
                Logger.databaseSuspension.debug("Databases resumed")
            }
            return result
        }
    }

    /// Suspended exactly while the app is in the background and no background work holds a claim.
    nonisolated struct State {
        var inBackground = false
        var held = 0

        var isSuspended: Bool {
            inBackground && held == 0
        }
    }
}
