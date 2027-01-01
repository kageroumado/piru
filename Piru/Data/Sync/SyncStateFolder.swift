import Foundation
import os

/// The folder a journal's sync state lives in, on disk: a fresh one staged and swapped in for
/// Remove This Device (``SyncCoordinator/resetSync(leavingAccount:undoingMerge:restarting:)``),
/// and the resets a journal's replacement owes each saved state
/// (``SyncCoordinator/applyPendingReplacement(stateDirectory:)``).
nonisolated enum SyncStateFolder {
    /// How the resets a journal's replacement owes ended.
    enum ResetOutcome {
        /// Every saved state was reset.
        case done
        /// A reset is held back by something that passes: a suspension, a locked Keychain.
        case waits
        /// A reset failed, and the next start would meet the same failure.
        case failed
    }

    /// Creates a fresh sync-state folder beside `stateDirectory` holding a new journal id, before
    /// any departure leaves the device.
    static func stageFresh(beside stateDirectory: URL) throws -> URL {
        let parent = stateDirectory.deletingLastPathComponent()
        let staged = parent.appending(path: ".sync-reset-\(UUID().uuidString)")
        do {
            try SyncMembershipStore(stateDirectory: staged).startFresh()
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    /// Swaps `staged` into `stateDirectory`, moving any existing directory aside first so a
    /// mid-swap failure restores the previous directory instead of leaving half-deleted state.
    static func install(_ staged: URL, replacing stateDirectory: URL) throws {
        let fm = FileManager.default
        let backup = stateDirectory.deletingLastPathComponent().appending(path: ".sync-old-\(UUID().uuidString)")
        let hadExisting = fm.fileExists(atPath: stateDirectory.path)
        if hadExisting {
            try fm.moveItem(at: stateDirectory, to: backup)
        }
        do {
            try fm.moveItem(at: staged, to: stateDirectory)
        } catch {
            if hadExisting {
                do {
                    try fm.moveItem(at: backup, to: stateDirectory)
                } catch let restore {
                    Logger(subsystem: "glass.kagerou.piru", category: "sync")
                        .error("Sync state not put back after a failed reset: \(String(describing: restore), privacy: .public)")
                }
            }
            throw error
        }
        if hadExisting {
            try? fm.removeItem(at: backup)
        }
    }

    /// Resets the saved sync state of each of `journals` that has one, for a journal that was
    /// replaced. Anything but ``ResetOutcome/done`` leaves the replacement to the next start:
    /// `waits` when a suspended database refused a reset or the Keychain is locked, which pass on
    /// their own, and `failed` when the identity could not be read or a saved state would not
    /// take the reset. `device` is read only when there is a state to reset, and a reset that
    /// ran is run again by the next call, to the same end.
    ///
    /// A file that is no database counts as reset. No engine can start on it, and a replacement
    /// that waited for it would keep sync stopped for good.
    static func resetStates(of journals: Set<UUID>, in stateDirectory: URL, device: () throws -> SyncDeviceID) -> ResetOutcome {
        let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")
        let saved = journals
            .map { (journal: $0, url: stateDirectory.appending(path: $0.uuidString).appending(path: "state.sqlite")) }
            .filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !saved.isEmpty else { return .done }
        do {
            let device = try device()
            for state in saved {
                do {
                    try SyncStateStore(url: state.url).resetLedgerForReplace(journal: state.journal, device: device)
                } catch where SyncStateStore.isNoDatabase(error) {
                    log.error("A saved sync state is no database: the journal's replacement leaves it as it is")
                }
            }
            return .done
        } catch where DatabaseSuspension.refused(error) {
            log.notice("The journal's replacement waits: its sync state is suspended")
            return .waits
        } catch SecretStorageError.deviceLocked {
            log.notice("The journal's replacement waits: this device's identity is locked")
            return .waits
        } catch {
            log.error("The journal's replacement waits: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }
}
