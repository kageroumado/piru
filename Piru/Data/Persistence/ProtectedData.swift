import Foundation
import Observation
#if os(iOS)
    import Darwin
    import UIKit
#endif

/// Whether this process can read the journal's files yet.
///
/// After a restart iOS can launch Piru before the device's first unlock: for a
/// background refresh, a notification action, or to prewarm it. Until that
/// unlock every file the app keeps is still encrypted, so a SQLite open fails
/// with error 23 (`SQLITE_AUTH`, "authorization denied") and defaults read
/// empty. Opening the journal then would put an empty in-memory store in its
/// place for the rest of the process, and everything that acts on the journal
/// (the Live Activity, the Watch manifest, reminders, backups) would act on
/// that empty store.
///
/// So nothing opens the journal, the profile registry or the substance
/// catalog's user-prefs database while ``isAvailable`` is `false`. Launch work
/// waits in ``onAvailable(_:)`` and ``waitUntilAvailable()``, and the root view
/// shows the locked state. The app's files are in the default protection class
/// (`completeUntilFirstUserAuthentication`), so availability arrives once, at
/// the first unlock, and holds until the next restart.
///
/// With Seal When iPhone Locks on, the journal's files are unreadable whenever
/// the phone is locked, so a launch on a locked phone waits here the same way
/// and opens at the unlock. A journal already open when the phone locks is
/// ``StoreSeal``'s to guard.
@MainActor
@Observable
final class ProtectedData {
    static let shared: ProtectedData = {
        #if DEBUG
            // `-piruLockedLaunch`: the first probe answers locked, the way a launch iOS made
            // before the first unlock after a restart (a prewarm) does; the next return to the
            // foreground opens the journal on the after-unlock path.
            if ProcessInfo.processInfo.arguments.contains("-piruLockedLaunch") {
                var answeredLocked = false
                let shared = ProtectedData {
                    guard answeredLocked else {
                        answeredLocked = true
                        return false
                    }
                    return ProtectedData.journalFilesAreReadable()
                }
                shared.observeSystem()
                return shared
            }
        #endif
        let shared = ProtectedData()
        shared.observeSystem()
        return shared
    }()

    /// Whether the journal's files can be read. Turns `true` once and stays.
    private(set) var isAvailable: Bool

    @ObservationIgnored private let probe: () -> Bool
    @ObservationIgnored private var pending: [() -> Void] = []
    @ObservationIgnored private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// The center removes an observer once its token is released.
    @ObservationIgnored private var unlockObserver: NotificationCenter.ObservationToken?

    /// `probe` answers whether the files can be read now. The app's instance
    /// asks the files themselves (``journalFilesAreReadable(_:)``); a test
    /// passes its own and moves it along with ``refresh()``.
    init(probe: @escaping () -> Bool = { ProtectedData.journalFilesAreReadable() }) {
        self.probe = probe
        isAvailable = probe()
    }

    /// Runs `work` now when the files can be read, otherwise as soon as they
    /// can, before any ``waitUntilAvailable()`` caller resumes.
    func onAvailable(_ work: @escaping () -> Void) {
        if isAvailable {
            work()
        } else {
            pending.append(work)
        }
    }

    /// Returns once the files can be read, or when the calling task is
    /// cancelled: a caller reads ``isAvailable`` before it opens anything.
    func waitUntilAvailable() async {
        guard !isAvailable else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.releaseWaiter(id) }
        }
    }

    /// Resumes the waiter `id` if it is still parked. A waiter the unlock
    /// already resumed is gone from ``waiters``, so none resumes twice.
    private func releaseWaiter(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume()
    }

    /// Asks the probe again. The app calls this when iOS posts
    /// `protectedDataDidBecomeAvailableNotification` and on every return to
    /// the foreground, which only an unlocked device can make.
    func refresh() {
        guard !isAvailable, probe() else { return }
        isAvailable = true
        let work = pending
        pending = []
        for item in work {
            item()
        }
        let resumed = waiters.values
        waiters = [:]
        for waiter in resumed {
            waiter.resume()
        }
    }

    private func observeSystem() {
        #if os(iOS)
            unlockObserver = NotificationCenter.default.addObserver(
                of: UIApplication.self, for: .protectedDataDidBecomeAvailable,
            ) { _ in
                ProtectedData.shared.refresh()
            }
        #endif
    }

    /// Whether the journal's files open, judged on the files themselves: a file
    /// whose protection class key is not loaded refuses `open(2)` with `EPERM`,
    /// the refusal SQLite reports as error 23. The first file that exists
    /// decides; with none on disk there is nothing encrypted to wait for.
    nonisolated static func journalFilesAreReadable(_ files: [URL] = journalFiles) -> Bool {
        #if os(iOS)
            for url in files where FileManager.default.fileExists(atPath: url.path) {
                let descriptor = Darwin.open(url.path, O_RDONLY)
                if descriptor >= 0 {
                    Darwin.close(descriptor)
                    return true
                }
                if errno == EPERM { return false }
            }
        #endif
        return true
    }

    /// The owner's store and the profile registry, both in the App Group
    /// container.
    nonisolated static var journalFiles: [URL] {
        [
            StoreRecovery.ownerStoreURL(),
            ProfileRegistry.containerURL.appendingPathComponent(ProfileRegistry.fileName),
        ]
    }
}
