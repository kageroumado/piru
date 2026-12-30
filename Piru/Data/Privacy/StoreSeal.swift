import Foundation
import os
#if os(iOS)
    import UIKit
#endif

/// Seal When iPhone Locks: every journal file is `NSFileProtectionComplete`,
/// so iOS discards its key about ten seconds after the phone locks and a
/// locked phone holds ciphertext, even to a tool that can read every file.
///
/// The cost is everything Piru does while locked. A launch that finds the
/// store sealed runs on a stand-in store that holds nothing and reopens the
/// real one at the next unlock (``ProfileDirectory/reopenAfterUnlock()``),
/// and recovery never looks at a store it cannot read: a sealed store reads
/// exactly like a damaged one, and recovery's answer to a damaged store is to
/// set it aside.
nonisolated enum StoreSeal {
    /// Whether `name` in the App Group container is a journal file: a store,
    /// one of its sidecars, a copy recovery set aside, or a file holding
    /// records until their journal is bound again.
    static func isJournalFile(_ name: String) -> Bool {
        name.contains(".store") || name.hasPrefix("held-")
    }

    /// The protection every journal file gets.
    static func protection(sealed: Bool) -> FileProtectionType {
        sealed ? .complete : .completeUntilFirstUserAuthentication
    }

    /// The options a journal file is written with: whole, and sealed with
    /// the journal while the choice is on, so a file made between two passes
    /// of ``apply(sealed:container:caches:backup:)`` is never left open.
    static func writingOptions(sealed: Bool) -> Data.WritingOptions {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
            if sealed { options.insert(.completeFileProtection) }
        #endif
        return options
    }

    /// Every file that holds journal content: in `container`, each journal
    /// file, each share held while the decoy shows, the Live Timeline
    /// widget's session and what the agent interface keeps (grants, its
    /// activity log, its write ledger); in `caches` (the app's Application
    /// Support), the launch caches and any store from before the App Group.
    static func journalFiles(container: URL, caches: URL?) -> [URL] {
        func files(in folder: URL, where include: (String) -> Bool) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter(include).map { folder.appendingPathComponent($0) }
        }
        let held = container.appending(path: ShareInbox.heldFolderName, directoryHint: .isDirectory)
        let sync = container.appending(path: "Sync", directoryHint: .isDirectory)
        var journal = files(in: container, where: isJournalFile) + files(in: held) { _ in true } + allFiles(under: sync)
        journal += files(in: ProfileRegistry.deviceOnlyFolder(in: container)) { $0 == TimelineWidgetCache.fileName }
        #if !os(Android)
            journal += allFiles(under: AgentFiles.root(in: container))
        #endif
        if let caches {
            journal += files(in: caches) { isJournalFile($0) || JournalCacheFile.isCacheFile($0) }
        }
        return journal
    }

    private static func allFiles(under folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsPackageDescendants],
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                result.append(url)
            }
        }
        return result
    }

    /// Give every journal file (``journalFiles(container:caches:)``), and the
    /// journal's sealed backup at `backup`, the protection the choice asks
    /// for. The backup is encrypted, but its key is readable after the first
    /// unlock, so on a locked phone the file is only as closed as its
    /// protection class.
    ///
    /// SQLite makes its sidecars again as it runs, with the default
    /// protection, so this runs at every store open and every move to the
    /// background as well as when the choice changes.
    static func apply(sealed: Bool, container: URL, caches: URL? = nil, backup: URL? = nil) {
        #if os(iOS)
            let fm = FileManager.default
            let wanted = protection(sealed: sealed)
            let paths = journalFiles(container: container, caches: caches).map(\.path) + [backup?.path].compactMap(\.self)
            for path in paths where fm.fileExists(atPath: path) {
                let current = (try? fm.attributesOfItem(atPath: path))?[.protectionKey] as? FileProtectionType
                guard current != wanted else { continue }
                do {
                    try fm.setAttributes([.protectionKey: wanted], ofItemAtPath: path)
                } catch {
                    Logger.privacy.error("Protection not set on a journal file: \(error.localizedDescription, privacy: .public)")
                }
            }
        #endif
    }

    /// Whether the store at `url` can be read now. `false` only for a file
    /// that exists and that iOS refuses to open: sealed, on a locked phone.
    static func canRead(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor < 0 else {
            close(descriptor)
            return true
        }
        return errno == ENOENT
    }

    /// Whether a launch must leave the store at `url` alone: the journal is
    /// sealed and the phone is locked, so the file cannot be read, and
    /// nothing about it may be concluded.
    static func isSealedShut(_ url: URL, defaults: UserDefaults = PrivacySettings.defaults) -> Bool {
        PrivacySettings.sealsWhenLocked(defaults: defaults) && !canRead(url)
    }

    /// Whether the open journal must not be touched now: it is sealed and iOS
    /// reports protected data unavailable, which it does once the class key
    /// is gone, about ten seconds after the phone locks (not at the move to
    /// the background). SQLite maps the store's `-shm` sidecar into memory,
    /// and a read of a mapped page whose key is gone stops the app with
    /// SIGBUS ("the inode's protection class does not allow pagein") rather
    /// than failing. Work that starts on a locked phone (background tasks,
    /// Lock Screen notification actions) checks this before it reads the
    /// journal; work already running when the key goes is not covered.
    @MainActor static var isShutNow: Bool {
        #if os(iOS)
            PrivacySettings.sealsWhenLocked() && !UIApplication.shared.isProtectedDataAvailable
        #else
            false
        #endif
    }

    @MainActor private static var waitingForUnlock: [() -> Void] = []
    #if os(iOS)
        /// The center removes an observer once its token is released.
        @MainActor private static var unlockObserver: NotificationCenter.ObservationToken?
    #endif

    /// Runs `work` now, or at the next unlock while ``isShutNow``. Work
    /// held for the unlock lives only in memory: a process that ends
    /// before it drops it.
    @MainActor
    static func whenOpen(_ work: @escaping () -> Void) {
        guard isShutNow else {
            work()
            return
        }
        waitingForUnlock.append(work)
        #if os(iOS)
            if unlockObserver == nil {
                unlockObserver = NotificationCenter.default.addObserver(
                    of: UIApplication.self, for: .protectedDataDidBecomeAvailable,
                ) { _ in
                    StoreSeal.runWaitingWork()
                }
            }
        #endif
    }

    /// Runs the work ``whenOpen(_:)`` held, once the journal can be read.
    /// Also called on every return to the foreground, which only an
    /// unlocked phone makes, in case the availability notice arrived
    /// while the app was suspended.
    @MainActor
    static func runWaitingWork() {
        guard !waitingForUnlock.isEmpty, !isShutNow else { return }
        let work = waitingForUnlock
        waitingForUnlock = []
        #if os(iOS)
            unlockObserver = nil
        #endif
        for item in work {
            item()
        }
    }
}
