import Foundation
import os
import SwiftData
import WidgetKit

/// Runs the owner's journal's sync while it is on, off the main actor. ``AppLaunch`` starts it
/// after the launch passes and after a profile switch, resumes it on every return to the
/// foreground, and runs a pass before the background backup; a pass follows every dose change.
/// Sync runs only once the owner turns it on (``isEnabled``, off on a fresh install), only for the
/// owner's real journal, never the decoy, and only while a link exists: the relay
/// (``SyncRelayTransport``, see `SyncCoordinator+Relay.swift`), or in development the folder
/// ``SyncFolderTransport`` stands for (`-piruSyncFolder <dir>`).
///
/// Every error is logged and left for the next pass: the engine recovers at the start of the
/// next call, and the transport keeps what was not acknowledged.
@DatabaseActor
final class SyncCoordinator {
    static let shared = SyncCoordinator()

    /// What happens to the journal as a whole, which sync must hear of before it does.
    nonisolated enum Replacement: String, Sendable {
        /// A restore or an import replaces the journal: the sync state starts over, and the
        /// device catches up with its other devices before anything of its own goes out.
        case replace
        /// Delete Everything: the journal goes on this device only, and sync turns off here rather
        /// than send the deletions to every other. Turning it on again joins afresh.
        case deleteEverything
    }

    struct Running {
        let engine: SyncEngine
        var transport: any SyncTransport
        let identity: SyncIdentity
        let container: ObjectIdentifier
        let members: SyncMembershipStore
        /// The journals other people share with the owner, each mirrored into its sharer's store.
        var linked: [UUID: LinkedRunning] = [:]
    }

    struct StartRequest {
        let container: ModelContainer
        let eligible: Bool
        let stateDirectory: URL
        /// Whether the owner's sync records in `stateDirectory` can be read and written now, sync
        /// running or not: the real journal's lens, unsealed. A local profile on screen keeps
        /// them so, which is what lets sharing be stopped and left from there.
        let keepsRecords: Bool
    }

    var running: Running?
    /// Moves on every stop. A pass or a start that finds it moved across an await has been
    /// overtaken (a profile switch, a stop) and goes no further.
    private(set) var generation = 0
    var lastStart: StartRequest?
    /// The passes, one at a time; a round asked for during one is ``SyncPasses/again``.
    let passes = SyncPasses()
    /// Whether the most recent pass merged any remote store changes (used by background push wake
    /// to distinguish `.newData` from `.noData`).
    private(set) var lastPassMergedChanges = false
    /// When this device last read the mailboxes its paired people write to (``linkedPass(_:)``).
    var linkPolledAt: Int64 = 0
    /// The store's file was replaced under the open container (an undone merge): no engine
    /// starts over that container, which still holds the store from before, until Piru is
    /// relaunched.
    var awaitsRelaunch = false
    /// Set while ``resetSync(leavingAccount:undoingMerge:restarting:)`` runs.
    private var isResetting = false
    /// The account's journal this device would join with its admission key, while that waits for
    /// the person's answer: this device holds entries, and sync does not start until they say
    /// both journals are theirs (``answerAccountMerge(merging:)``).
    var accountMerge: SyncAccountMerge?
    /// The account's journal the person agreed to merge this device's entries into, until the
    /// next start joins it or finds it gone.
    var approvedAccountMerge: SyncAccountMerge?
    /// The copy ``setAsideBeforeMerge()`` made for the merge under way, until
    /// ``recordMerge(journal:with:ids:now:)`` ties it to the journal joined.
    var mergeCopy: URL?
    /// For each person this device is steward of, the links, followed and membership records'
    /// digests it last followed from: nothing new to follow while all three are unchanged.
    var followedFrom: [UUID: Data] = [:]
    private var watchers: [Task<Void, Never>] = []
    /// The pass a local change asked for, 2 s after the last ask (``requestPass()``).
    private var requestedPass: Task<Void, Never>?
    /// Whether this device may have changed a synced record since the last capture: the next
    /// pass reads every synced table for what moved only while this holds. Set at every start
    /// and return to the foreground, by each save of a synced model (``savesOutside()``), by the
    /// dose log, and, on Android, by each poll.
    private var localChangesPending = true
    /// ``OutsideDoseWrites`` as of the last capture: a widget's commit moves no counter of the
    /// app's own until it comes back.
    private var outsideWritesCaptured = -1
    /// The relay long-poll, while the app is in the foreground (``listen()``).
    var listener: Task<Void, Never>?
    /// Keeps the long-polls on the mailboxes paired people write to (``listenToPeopleUntilStopped()``).
    var peopleListener: Task<Void, Never>?
    let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    /// How many times `announce(_:)` has moved `DoseLogService.revision` for a merge from
    /// elsewhere. `watch()` weighs it against the revision (``SyncLocalChangeGate``), so a remote
    /// merge is not bounced back into a pass 2 s later.
    @MainActor private static var announcedChanges = 0

    /// Seconds between passes while the app is open on a transport without long-poll/push.
    private static let folderPollSeconds = 30
    /// Safety-net poll interval while relay long-poll is active (catches missed wakes/re-checks
    /// held items and clock-deferred inbox items without scanning SQLite every 30 s).
    private static let relayPollSeconds = 300

    /// Whether this build syncs at all, read without hopping to ``DatabaseActor``. It says
    /// nothing of whether a relay is known right now (``relayURL``).
    nonisolated static var isConfigured: Bool {
        folder != nil || relayShips
    }

    static var now: Int64 {
        HybridClock.millis(Date())
    }

    // MARK: Linking

    /// Where this build links the journal to its other devices, or `nil` while it links nowhere.
    /// The relay carries envelopes whenever this build has one (``relayURL``).
    nonisolated static func link(identity: SyncIdentity) throws -> SyncLink? {
        if let folder {
            let link = try SyncFolderTransport.link(root: folder, identity: identity)
            return relayURL.map { overRelay(link, identity: identity, base: $0) } ?? link
        }
        return relayURL.map { relayLink(identity: identity, base: $0) }
    }

    /// The journal this build syncs, without registering this device anywhere.
    nonisolated static func linkedJournal() throws -> UUID? {
        if let folder {
            return try SyncFolderTransport.journal(root: folder)
        }
        return relayURL.map { _ in relayJournal().journal }
    }

    /// The journal this device syncs when it has named one: the one it joined, or the one it
    /// founded. Through the relay it makes nothing, so a read with sync off leaves a device
    /// that never synced as it is.
    nonisolated static func namedJournal(in members: SyncMembershipStore) -> UUID? {
        if let joined = members.joinedJournal { return joined }
        if let folder { return try? SyncFolderTransport.journal(root: folder) }
        return relayURL.flatMap { _ in namedRelayJournal() }
    }

    nonisolated static var folder: URL? {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-piruSyncFolder"), arguments.indices.contains(index + 1) {
                return URL(fileURLWithPath: arguments[index + 1])
            }
        #endif
        return nil
    }

    // MARK: The journal replaced

    /// Call before the journal is replaced or deleted as a whole from synchronous callers.
    /// Async callers (`BackupManager.restore`) should await ``prepareForReplacement(_:)`` so any
    /// in-flight pass stops before the wipe begins.
    nonisolated static func journalWillBeReplaced(_ replacement: Replacement) {
        guard isConfigured else { return }
        Defaults[.syncPendingReplacement] = replacement
        if replacement == .deleteEverything {
            Defaults[.syncEnabled] = false
            Task(name: "Turn sync off for Delete Everything") { await shared.turnedOff() }
        } else {
            Task(name: "Stop sync for a journal replacement") { await shared.stop() }
        }
    }

    /// Awaited replacement fence: marks `replacement`, waits for any in-flight pass to exit, and
    /// stops sync synchronously on `@DatabaseActor` before a destructive restore deletes rows.
    func prepareForReplacement(_ replacement: Replacement) async {
        guard Self.isConfigured else { return }
        Defaults[.syncPendingReplacement] = replacement
        if replacement == .deleteEverything {
            Defaults[.syncEnabled] = false
        }
        stop()
        await passes.waitUntilIdle()
    }

    /// Completes Delete Everything for the owner's real journal: deletes the relay mailbox, ends
    /// linked mirrors, forgets a solo journal from iCloud Keychain (preventing a dead ghost
    /// journal on re-enable while letting multi-device users rejoin their other devices), wipes
    /// `AppGroup/Sync/` on disk, and clears device-local sync defaults.
    func wipeForDeleteEverything(stateDirectory: URL) async {
        let members = SyncMembershipStore(stateDirectory: stateDirectory)
        let links = members.linkedJournals
        let journal = running?.engine.replica.journal ?? members.joinedJournal ?? Self.relayJournal().journal
        if let record = try? members.record(for: journal), let resolved = try? record.resolve(),
           resolved.active.count <= 1 {
            SyncSameAccount.forget(journal)
        }
        await turnedOff()
        for link in links {
            await MainActor.run { _ = try? SyncLinkedMirror.endMirror(link) }
        }
        try? FileManager.default.removeItem(at: stateDirectory)
        SyncLinkedSharers.record([])
        SyncAdoptedPairings.shared.forgetAll()
        SyncMergeUndoStore.clear()
        Defaults.remove(.syncPendingReplacement)
        Self.clearRemoval()
        Self.clearRelayDefaults()
    }

    nonisolated static var pendingReplacement: Replacement? {
        Defaults[.syncPendingReplacement]
    }

    /// Whether the owner turned sync on, in onboarding or in Your Devices. Off on a fresh
    /// install: until it is on, this device makes no mailbox and nothing reaches the relay.
    nonisolated static var isEnabled: Bool {
        isEnabled(in: .standard)
    }

    /// ``isEnabled`` as `defaults` holds the switch.
    nonisolated static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults[.syncEnabled]
    }

    /// Brings sync in line with the switch the UI just wrote: on starts it over the journal the last
    /// launch named (a launch still to come does that itself), off stops it at once. It reads the
    /// switch rather than taking a value, so calls that land out of order still end on the last write.
    func applySwitch() async {
        if Self.isEnabled {
            await resume()
        } else {
            await turnedOff()
        }
    }

    // MARK: Lifecycle

    var isRunning: Bool {
        running != nil
    }

    /// The last start found this device's membership record and could not read it, so sync is
    /// off until Remove This Device.
    private(set) var membershipUnreadable = false

    /// The last start found a journal's replacement waiting on a reset that failed for a reason
    /// the next start meets again, so sync is off until Start Over on This Device.
    private(set) var replacementStuck = false

    /// Starts sync over `container`, the owner's real journal, or stops it when `eligible` is
    /// false or sync is off. Starting recovers whatever a crash interrupted, then runs a pass and catches up with
    /// the other devices. `keepsRecords` (``StartRequest/keepsRecords``) defaults to `eligible`.
    func start(container: ModelContainer, eligible: Bool, stateDirectory: URL, keepsRecords: Bool? = nil) async {
        lastStart = StartRequest(
            container: container, eligible: eligible, stateDirectory: stateDirectory, keepsRecords: keepsRecords ?? eligible,
        )
        guard eligible, Self.isEnabled, !awaitsRelaunch else {
            stop()
            // With sync off, someone may still have taken an invite the owner showed. Launch
            // waits on this start, so the read runs beside it.
            if eligible {
                Task(name: "Read hellos with sync off") { await self.readHellos() }
            }
            return
        }
        if running?.container != ObjectIdentifier(container) {
            stop()
            var token = generation
            // A stop, a switch turned off or another start may run while the join awaits.
            guard await joinSameAccountIfAlone(stateDirectory: stateDirectory), token == generation, Self.isEnabled,
                  running == nil
            else { return }
            guard let engine = makeEngine(container: container, stateDirectory: stateDirectory) else { return }
            watch()
            token = generation
            await announce(engine)
            guard token == generation else { return }
        }
        // A launch in the background for a push built the engine without the watchers.
        if watchers.isEmpty { watch() }
        listen()
        await wantPush()
        await pass()
        await reconcile()
    }

    /// A return to the foreground: a pass and a catch-up, or another try at a start that failed
    /// (the Keychain locked, the folder unreadable). Retries push registration when needed.
    func resume() async {
        if running == nil, let lastStart {
            await start(
                container: lastStart.container, eligible: lastStart.eligible, stateDirectory: lastStart.stateDirectory,
                keepsRecords: lastStart.keepsRecords,
            )
        } else {
            localChangesPending = true
            if watchers.isEmpty { watch() }
            listen()
            await wantPush()
            await pass()
            await reconcile()
        }
    }

    /// Turns sync on and answers as soon as it runs, with what Connect with a Code works from; the first
    /// pass and catch-up go on behind it. `nil` when sync cannot start here (no launch has named
    /// the owner's real journal yet, or the Keychain is locked), or waits for the person's answer
    /// to ``accountMerge``.
    func turnOn() async -> JoinContext? {
        Defaults[.syncEnabled] = true
        Defaults.remove(.syncOffWithOtherDevices)
        Self.clearRemoval()
        guard let lastStart, lastStart.eligible, !awaitsRelaunch else { return nil }
        if running?.container != ObjectIdentifier(lastStart.container) {
            stop()
            let token = generation
            guard await joinSameAccountIfAlone(stateDirectory: lastStart.stateDirectory), Self.isEnabled else { return nil }
            // A start that ran while the join awaited built the engine already.
            if running == nil {
                guard token == generation,
                      let engine = makeEngine(container: lastStart.container, stateDirectory: lastStart.stateDirectory)
                else { return nil }
                watch()
                await announce(engine)
            }
        }
        await wantPush()
        Task(name: "First sync pass") { await resume() }
        return joinContext
    }

    /// What the device list and joining work from while sync runs.
    nonisolated struct JoinContext: Sendable {
        let journal: UUID
        let owner: UUID
        let identity: SyncIdentity
        let members: SyncMembershipStore
        let stateDirectory: URL
    }

    var joinContext: JoinContext? {
        guard let running, let stateDirectory = lastStart?.stateDirectory else { return nil }
        return JoinContext(
            journal: running.engine.replica.journal, owner: running.engine.membership.owner,
            identity: running.identity, members: running.members, stateDirectory: stateDirectory,
        )
    }

    /// What a device joining by code works from, with sync off or on: its identity and where its
    /// sync state lives. Refuses Decoy and secondary profiles (`eligible == false`). Falls back
    /// to `ProfileDirectory.shared` if a cold `piru://sync-join` arrives before `startSync()`.
    func joinSetup() async throws -> (identity: SyncIdentity, stateDirectory: URL)? {
        let stateDirectory: URL
        if let lastStart {
            guard lastStart.eligible else { return nil }
            stateDirectory = lastStart.stateDirectory
        } else {
            let fallback: URL? = await MainActor.run {
                let directory = ProfileDirectory.shared
                guard directory.syncsOwnerJournal, !StoreLaunchState.shared.sealedUntilUnlock,
                      !StoreLaunchState.shared.storeUnavailable
                else { return nil }
                return directory.containerURL.appending(path: "Sync")
            }
            guard let fallback else { return nil }
            stateDirectory = fallback
        }
        return try (running?.identity ?? SyncIdentity.load(), stateDirectory)
    }

    /// Remove This Device: leaves this device's journal membership and sync state behind and starts a
    /// fresh journal that this device founds under a new identity, from the data it holds. No
    /// record on the device is touched; linked mirrors preserve user-logged entries into local
    /// profiles, the old relay mailbox is deleted, and `leavingAccount` tells the journal's other
    /// devices this one is leaving (``announceDeparture(undoingMerge:stateDirectory:)``, which
    /// `undoingMerge` marks as the undo of a merge) and removes the left journal from
    /// iCloud Keychain even when `running == nil` (e.g. unreadable membership record). With
    /// `restarting` off, sync stays stopped on the fresh journal's name until the next start.
    /// Answers `false`, with nothing changed, while another reset runs or before the launch
    /// named the journal's store.
    @discardableResult
    func resetSync(leavingAccount: Bool = false, undoingMerge: Bool = false, restarting: Bool = true) async throws -> Bool {
        // One reset at a time: a removal merged while this one waits on the network would
        // otherwise start a second, and this one would then delete the state the second made.
        guard !isResetting, let stateDirectory = lastStart?.stateDirectory else { return false }
        isResetting = true
        defer { isResetting = false }
        let members = SyncMembershipStore(stateDirectory: stateDirectory)
        let links = members.linkedJournals
        let journal = running?.engine.replica.journal ?? members.joinedJournal ?? Self.relayJournal().journal
        let oldRelay = running?.transport as? SyncRelayTransport ?? Self.idleRelay()
        // Stage the fresh journal on disk before telling other devices this one is leaving:
        // a disk failure stops the reset before any peer signs this device's removal.
        let staged = try Self.stageFreshState(beside: stateDirectory)
        var stagedKept = false
        defer {
            if !stagedKept {
                try? FileManager.default.removeItem(at: staged)
            }
        }
        // The journal this device starts over with has no other devices.
        Defaults.remove(.syncOffWithOtherDevices)
        // A merge on record is into the journal being left: undoing it later would leave
        // whichever journal this device is in by then. Its copy stays under Saved Copies.
        if !undoingMerge {
            SyncMergeUndoStore.clear()
        }
        var departed = false
        if leavingAccount {
            departed = await announceDeparture(undoingMerge: undoingMerge, stateDirectory: stateDirectory)
        }
        await unregisterPush()
        if leavingAccount {
            SyncSameAccount.forget(journal)
        }
        clearSameAccountWait()
        stop()
        if let oldRelay {
            try? await oldRelay.deleteMailbox()
        }
        for link in links {
            await MainActor.run { _ = try? SyncLinkedMirror.endMirror(link) }
        }
        do {
            try Self.installStagedState(staged, replacing: stateDirectory)
            stagedKept = true
            // The fresh state holds no ledger from before a replacement, so none is owed a reset.
            if Self.pendingReplacement == .replace {
                Defaults.remove(.syncPendingReplacement)
            }
            replacementStuck = false
        } catch {
            // Peers already accepted the departure (with no removal notice owed) or the mailbox
            // was removed: record a local removal notice and turn sync off so this device is
            // never left silently cut off.
            if departed || leavingAccount {
                Self.recordResetCutoff()
                await turnedOff()
            }
            throw error
        }
        SyncLinkedSharers.record([])
        SyncAdoptedPairings.shared.forgetAll()
        if restarting {
            await resume()
        }
        return true
    }

    /// Creates a fresh sync-state folder beside `stateDirectory` holding a new journal id, before
    /// any departure leaves the device.
    nonisolated static func stageFreshState(beside stateDirectory: URL) throws -> URL {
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
    nonisolated static func installStagedState(_ staged: URL, replacing stateDirectory: URL) throws {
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

    /// Marks this device as removed and turns sync off when a reset fails after a departure went
    /// out, so Your Devices surfaces the removal notice instead of leaving sync silently stranded.
    nonisolated static func recordResetCutoff(defaults: UserDefaults = .standard) {
        defaults[.syncRemovedFrom] = ""
        defaults[.syncRemovedMutually] = false
        defaults[.syncEnabled] = false
    }

    /// Another device removed this one, and the record that says so arrived: sync turns off and
    /// the mailbox goes, then the device starts over as Remove This Device does, keeping every entry, so
    /// its next Join is a new device's. Your Devices says who removed it.
    private func removed(_ removal: SyncMembershipGossip.Removal) async {
        log.notice("This device was removed from its journal")
        Defaults[.syncRemovedFrom] = removal.remover
        Defaults[.syncRemovedMutually] = removal.mutual
        Defaults[.syncEnabled] = false
        await turnedOff()
        do {
            try await resetSync()
            // Sync stays off, so no engine start renews the identity: renew it here, or the next
            // Join would offer the removed device id, which the record never admits again.
            _ = try SyncIdentity.load(renew: true)
        } catch {
            log.error("Sync not reset after removal: \(String(describing: error), privacy: .public)")
        }
    }

    /// Forgets that another device removed this one: sync is on again, or it joined a journal.
    nonisolated static func clearRemoval() {
        Defaults.remove(.syncRemovedFrom)
        Defaults.remove(.syncRemovedMutually)
    }

    /// Starts again from what is saved: after this device joined a journal by code.
    func restart() async {
        stop()
        await resume()
    }

    func stop() {
        generation += 1
        stopWatching()
        stopListening()
        running = nil
    }

    /// Carries out a journal replacement announced since the last start, then builds and recovers
    /// the engine and installs it, all before anything awaits.
    func makeEngine(container: ModelContainer, stateDirectory: URL) -> SyncEngine? {
        localChangesPending = true
        do {
            guard applyPendingReplacement(stateDirectory: stateDirectory) else { return nil }
            let members = SyncMembershipStore(stateDirectory: stateDirectory)
            // The journal keeps the server it first ran on; with the address lost, nothing runs.
            guard Self.folder != nil || Self.relayOverride != nil || SyncServerChoice.bind(to: members) != nil else { return nil }
            SyncLinkedSharers.record(members.linkedJournals)
            guard let journal = try members.joinedJournal ?? Self.linkedJournal() else { return nil }
            let state = try SyncStateStore(
                url: stateDirectory.appending(path: journal.uuidString).appending(path: "state.sqlite"),
            )
            let identity = try SyncIdentity.load(renew: state.isEmpty)
            guard let link = try Self.link(identity: identity) else { return nil }
            let current = try membership(members, journal: journal, link: link.membership)
            let engine = SyncEngine(
                container: container, state: state, codec: identity.codec,
                membership: current,
                journal: journal, device: identity.device,
            )
            try engine.recover(now: Self.now)
            running = Running(
                engine: engine,
                transport: Self.transport(
                    link.transport, membership: current, couriers: members.couriers(for: journal),
                    held: Self.heldItems(journal: journal, in: stateDirectory), own: current,
                ),
                identity: identity, container: ObjectIdentifier(container), members: members,
            )
            return engine
        } catch {
            log.error("Sync did not start: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Carries out a pending replacement:
    /// - `.deleteEverything`: wipes the whole sync state directory and linked sharers cache.
    /// - `.replace`: preserves `membership/` and this device's `SyncIdentity`, resetting only each
    ///   journal's ledger/outbox/inbox/tracker (keeping `clock` and `sentSequence` monotonic and
    ///   setting `awaitingCatchUp = true`) so the device catches up cleanly with its existing peers
    ///   without forking or creating a duplicate device.
    ///
    /// Answers `false` when a journal's reset did not run (``resetStates(of:in:device:)``). The
    /// replacement then stays pending, which keeps every pass from running, and the next start
    /// carries it out. Never clear it over a reset that did not run: an engine started on a
    /// ledger the replacement never reset would merge the journal that was replaced into the
    /// one that replaced it.
    func applyPendingReplacement(stateDirectory: URL) -> Bool {
        guard let replacement = Self.pendingReplacement else { return true }
        switch replacement {
        case .deleteEverything:
            try? FileManager.default.removeItem(at: stateDirectory)
            SyncLinkedSharers.record([])
            // With the sharers forgotten, a linked profile still on screen would read as a
            // journal of this device's.
            Task(name: "Leave linked profile after sync state was deleted") { @MainActor in
                ProfileSwitcher.leaveLinkedProfile()
            }
        case .replace:
            let members = SyncMembershipStore(stateDirectory: stateDirectory)
            let journals = Set(
                ([members.joinedJournal, try? Self.linkedJournal()].compactMap(\.self))
                    + members.linkedJournals.map(\.journal),
            )
            let outcome = Self.resetStates(of: journals, in: stateDirectory) { try SyncIdentity.load().device }
            replacementStuck = outcome == .failed
            guard outcome == .done else { return false }
        }
        replacementStuck = false
        Defaults.remove(.syncPendingReplacement)
        return true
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
    nonisolated static func resetStates(
        of journals: Set<UUID>, in stateDirectory: URL, device: () throws -> SyncDeviceID,
    ) -> ResetOutcome {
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

    /// How the resets a journal's replacement owes ended.
    nonisolated enum ResetOutcome {
        /// Every saved state was reset.
        case done
        /// A reset is held back by something that passes: a suspension, a locked Keychain.
        case waits
        /// A reset failed, and the next start would meet the same failure.
        case failed
    }

    private func membership(_ members: SyncMembershipStore, journal: UUID, link: SyncMembership) throws -> SyncMembership {
        do {
            let membership = try members.membership(for: journal, link: link)
            membershipUnreadable = false
            return membership
        } catch let error as SyncMembershipStore.Unreadable {
            membershipUnreadable = true
            throw error
        }
    }

    // MARK: Passes

    /// One pass: capture local edits, send what waits, take what arrived and answer it. A pass
    /// asked for while one runs makes that one go round again (``SyncPasses``).
    func pass() async {
        guard running != nil, Self.isEnabled else { return }
        await passes.run {
            await self.runPass()
        } while: {
            self.running != nil
        }
    }

    /// A pass that reads the paired people's mailboxes whatever ``linkedPass(_:)``'s once-a-minute
    /// limit says: what a screen showing who shares with whom runs while it is open, so a share
    /// or its answer sent from the phone beside this one shows within seconds.
    ///
    /// The pass runs in a task of its own: the screen's task is cancelled when the screen goes,
    /// and a pass cancelled halfway would fail its relay requests for every caller it serves.
    func passReadingPeople() async {
        linkPolledAt = 0
        await Task(name: "Sync pass for a sharing screen") { await self.pass() }.value
    }

    /// A pass that has finished when this returns, even when one was already running: what the
    /// background backup waits for.
    func passBeforeBackground() async {
        stopListening()
        await passes.waitUntilIdle()
        // A save just before the move may not have reached ``savesOutside()`` yet.
        localChangesPending = true
        await pass()
    }

    /// Opens a catch-up with every device it may catch up with: all of them for an owner device,
    /// the owner's for a linked person's.
    func reconcile() async {
        guard let running, Self.isEnabled, Self.pendingReplacement == nil else { return }
        let token = generation
        let engine = running.engine
        let owner = engine.membership.owner
        let isOwner = engine.membership.devices[engine.replica.device]?.person == owner
        let peers = engine.membership.devices.filter { device, member in
            device != engine.replica.device && !member.retired && (isOwner || member.person == owner)
        }
        for peer in peers.keys.sorted() {
            guard token == generation else { return }
            do {
                try await running.transport.send(engine.startReconciliation(with: peer, now: Self.now), to: [peer])
            } catch {
                log.error("Catch-up with \(peer, privacy: .private) not started:\(String(describing: error), privacy: .public)")
            }
        }
        await reconcileLinked(running, token: token)
    }

    private func runPass() async {
        guard var running, Self.isEnabled, Self.pendingReplacement == nil else { return }
        let token = generation
        let engine = running.engine
        lastPassMergedChanges = false
        do {
            if let link = try Self.link(identity: running.identity) {
                let current = try membership(running.members, journal: engine.replica.journal, link: link.membership)
                engine.membership = current
                // The relay transport seals to and opens from the membership it holds, and also
                // opens what a device joining with the admission key seals.
                running.linked = await linkedEngines(running)
                guard token == generation else { return }
                let sessionReaders = current.readers.filter { $0.value == .sessions }.map(\.key)
                if !sessionReaders.isEmpty {
                    let containers = await MainActor.run { SyncLinkedMirror.readableContainers(for: sessionReaders) }
                    engine.sharedExperienceIDs = { person in
                        guard let container = containers[person] else { return [] }
                        return SyncLinkedMirror.sharedExperienceIDs(in: container)
                    }
                } else {
                    engine.sharedExperienceIDs = nil
                }
                // Envelopes from the devices of the journals shared with the owner open too.
                running.transport = Self.transport(
                    link.transport, membership: Self.opening(current, linked: running.linked),
                    couriers: running.members.couriers(for: engine.replica.journal),
                    held: lastStart.map { Self.heldItems(journal: engine.replica.journal, in: $0.stateDirectory) },
                    own: current,
                )
                self.running = running
            }
            try engine.processInbox(now: Self.now)
            let outsideWrites = OutsideDoseWrites.count(in: DefaultsSuite.appGroup.store)
            if localChangesPending || outsideWrites != outsideWritesCaptured {
                localChangesPending = false
                outsideWritesCaptured = outsideWrites
                do {
                    try engine.captureLocalChanges(now: Self.now)
                } catch {
                    localChangesPending = true
                    throw error
                }
            }
            endSameAccountWaitIfCaughtUp(engine)
            await announce(engine)
            guard token == generation else { return }
            await foundForAccount(running)
            await announceSameAccountJoin(running)
            removeFormerIDs(running)
            guard token == generation else { return }
            await shareMembership(running)
            guard token == generation else { return }
            await linkedPass(running)
            guard token == generation else { return }
            // What linking signed or ended in the shared journals' records, in their engines.
            running.linked = self.running?.linked ?? running.linked
            refreshMembership(&running)
            // Control envelopes are taken before the outbox goes, so a removal or a stop that
            // waits in the inbox retires its devices before anything is sealed to them.
            let arrived = try await running.transport.incoming()
            guard token == generation else { return }
            await heardFrom(Set(arrived.compactMap(\.sender)), running: running)
            var taken: [String] = []
            var pendingReplies: [(itemID: String, replies: [SyncReply])] = []
            var departures: [(departure: SyncDeviceDeparture, sender: SyncDeviceID)] = []
            for item in arrived where SyncControlEnvelope.isControl(item.envelope) {
                taken.append(item.id)
                // Opened under the membership the pass started with: a record merged since may
                // have retired its sender. A retired reader device's own record, which this
                // journal follows, is still taken, and so is this journal's record, which it can
                // only forward; nothing else it sends.
                let relay = running.transport as? SyncRelayTransport
                if let sender = item.sender, let relay, !relay.accepts(sender, envelope: item.envelope) { continue }
                let control = SyncControlEnvelope.peek(item.envelope)
                if let sender = item.sender, relay?.accepts(sender) == false {
                    let followed = followedAnchors(running)
                    guard case let .membership(record) = control,
                          record.journal == engine.replica.journal || followed.contains(record.anchor)
                    else { continue }
                }
                // A departure waits for this read's batches: what its device sent before it left
                // is merged first.
                if case let .depart(departure) = control {
                    if let sender = item.sender {
                        departures.append((departure, sender))
                    }
                    continue
                }
                if await takeLinked(control, from: item.sender, running: running) || take(control, running: running) {
                    passes.again = true
                    guard token == generation else { return }
                    refreshMembership(&running)
                }
            }
            // Retry any envelopes deferred in the inbox now that control merges updated membership.
            try engine.processInbox(now: Self.now)
            for entry in running.linked.values {
                try? entry.engine.processInbox(now: Self.now)
                await announceLinked(entry.engine)
            }
            try await sendOutbox(running, token: token)
            guard token == generation else { return }
            // What the envelopes merged is announced once they are all read: each announce
            // refreshes the screens, the caches and the stock on the main actor.
            var receivedLinked: [ObjectIdentifier: SyncEngine] = [:]
            for item in arrived where !SyncControlEnvelope.isControl(item.envelope) {
                if let sender = item.sender, let relay = running.transport as? SyncRelayTransport, !relay.accepts(sender) {
                    taken.append(item.id)
                    continue
                }
                // An envelope for a journal this device stopped mirroring is read and dropped.
                guard let target = Self.engine(for: item.envelope, own: engine, linked: running.linked) else {
                    taken.append(item.id)
                    continue
                }
                do {
                    let itemReplies = try target.receive(item.envelope, now: Self.now)
                    if itemReplies.isEmpty {
                        taken.append(item.id)
                    } else {
                        pendingReplies.append((itemID: item.id, replies: itemReplies))
                    }
                } catch {
                    log.error("An envelope waits for the next pass: \(String(describing: error), privacy: .public)")
                }
                if target !== engine {
                    receivedLinked[ObjectIdentifier(target)] = target
                }
            }
            await announce(engine)
            for target in receivedLinked.values {
                await announceLinked(target)
            }
            guard token == generation else { return }
            for (departure, sender) in departures where takeDeparture(departure, from: sender, running: running) {
                passes.again = true
                refreshMembership(&running)
            }
            // Send reconciliation replies before acknowledging their triggering relay items, and
            // isolate send errors per item so one full/failing peer never drops other replies or
            // aborts the outboxes below.
            for pending in pendingReplies {
                guard token == generation else { return }
                var allSent = true
                for reply in pending.replies {
                    do {
                        try await running.transport.send(reply.envelope, to: [reply.to])
                    } catch {
                        allSent = false
                        log.error("Sync reply not sent: \(String(describing: error), privacy: .public)")
                    }
                }
                if allSent {
                    taken.append(pending.itemID)
                }
            }
            try await running.transport.acknowledge(taken)
            if let removal = SyncMembershipGossip.removal(
                of: running.identity, journal: engine.replica.journal, members: running.members,
            ) {
                passes.again = false
                // Its own task: this pass may run in the listener, which leaving cancels, and the
                // mailbox deletion must not be cancelled with it.
                Task(name: "Leave the journal that removed this device") { await self.removed(removal) }
                return
            }
            try await sendOutbox(running, token: token)
            await sendLinkedOutboxes(running, token: token)
            endSameAccountWaitIfCaughtUp(engine)
            SyncActivity.record(passAt: Self.now, heard: engine.heard)
        } catch {
            await announce(engine)
            log.error("Sync pass stopped: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Membership

    /// Puts the membership the records kept here now resolve to into the engine, each linked
    /// engine and the transport, after a merge or a signature in the middle of a pass: what a
    /// sender the merge retired sealed is refused from the next envelope on, not from the next
    /// pass, and nothing more is sealed to it.
    private func refreshMembership(_ running: inout Running) {
        let engine = running.engine
        guard let link = try? Self.link(identity: running.identity),
              let current = try? membership(running.members, journal: engine.replica.journal, link: link.membership)
        else { return }
        engine.membership = current
        for entry in running.linked.values {
            if let membership = running.members.linkedMembership(entry.link) {
                entry.engine.membership = membership
            }
        }
        running.transport = Self.transport(
            running.transport, membership: Self.opening(current, linked: running.linked),
            couriers: running.members.couriers(for: engine.replica.journal), own: current,
        )
        self.running = running
    }

    /// Sends what the membership owes the other devices. A failure is logged and the pass goes on
    /// to the outbox and the inbox: the record is sent again on a later pass.
    private func shareMembership(_ running: Running) async {
        guard !SyncJoinAdmission.isDelivering else {
            return log.info("Membership held back while a new device's welcome is on its way")
        }
        do {
            try await SyncMembershipGossip.share(
                journal: running.engine.replica.journal, members: running.members, identity: running.identity,
                transport: running.transport,
            )
        } catch {
            log.error("Membership not shared: \(String(describing: error), privacy: .public)")
        }
    }

    /// Answers whether the membership changed, so the pass runs again under it and opens what
    /// waited on a new member.
    private func take(_ control: SyncControlEnvelope?, running: Running) -> Bool {
        do {
            let taken = try SyncMembershipGossip.take(
                control, journal: running.engine.replica.journal, members: running.members, identity: running.identity,
                awaiting: Self.sameAccountAdmission,
            )
            if taken.answered {
                clearSameAccountWait()
            }
            if taken.changed, Self.joinsByAccount,
               let updated = try? running.members.record(for: running.engine.replica.journal) {
                SyncSameAccount.refresh(updated)
            }
            return taken.changed
        } catch {
            log.error("Membership record not merged: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Hands each waiting batch to the transport for every other active device, oldest first, and
    /// forgets it once every one of them holds it (``SyncOutboxDelivery``).
    private func sendOutbox(_ running: Running, token: Int) async throws {
        let engine = running.engine
        let outbox = try engine.outbox()
        // The audiences read the membership and the shares: none are needed with nothing to send.
        guard !outbox.isEmpty else { return }
        do {
            try await SyncOutboxDelivery.send(
                outbox, to: Self.audiences(of: engine, stateDirectory: lastStart?.stateDirectory),
                over: running.transport,
                acknowledge: { try engine.acknowledge(sequence: $0) },
                isCurrent: { token == generation },
            )
        } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
            // A full mailbox waits for its device to read it; the pass goes on to read this one.
            log.error("Outbox waits on a full mailbox: \(String(describing: error), privacy: .public)")
        }
    }

    /// Tells the screens and every live subsystem what a step wrote: screens showing a deleted
    /// record close, journal caches and model stores reload, and active sessions, widgets,
    /// inventory, and reminders stay in step with remote changes.
    func announce(_ engine: SyncEngine) async {
        let changes = engine.takeStoreChanges()
        guard changes.changed else { return }
        lastPassMergedChanges = true
        let container = lastStart?.container
        await MainActor.run {
            let currentSessionID = container.flatMap { ActiveSessionManager.shared.liveSession(in: $0.mainContext)?.id }
            if !changes.deleted.isEmpty {
                AppNavigator.shared.closeJournalRecords(naming: changes.deleted, currentSessionID: currentSessionID)
            }
            DoseLogEntries.shared.invalidate()
            SharedExperienceStore.shared.invalidate()
            Self.announcedChanges += 1
            DoseLogService.shared.changed()
            LaunchPassGate.recordArrivals(in: ProfileDirectory.shared.owner.id)
            if let container {
                Self.refreshColorsAndStock(for: changes, in: container.mainContext)
                Self.refreshOwnersStores(for: changes.types, container: container)
                // The rest moves what is on screen and what the device does for the owner: the
                // stores the screens read, the live session, the reminders. While a linked
                // profile shows, those are bound to its mirror, and the owner's are brought up to
                // date by the passes that run when the owner's journal opens again.
                if !ProfileDirectory.shared.showsLinkedProfile {
                    Self.refreshOwnerSurfaces(for: changes.types, container: container)
                }
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Mints the color rows and replays the stock a merge's doses and items call for. Doses and
    /// items it only created name every substance they reach, so those alone are minted and
    /// replayed, as the app's own log does; an update or a deletion leaves no earlier name to
    /// follow, and a color row merged or removed may uncover any name, so either takes the
    /// pass over the whole journal.
    @MainActor
    private static func refreshColorsAndStock(for changes: SyncStoreChanges, in context: ModelContext) {
        let doseType = DoseEntry.syncType
        let itemType = InventoryItem.syncType
        guard changes.types.contains(doseType) || changes.types.contains(itemType)
            || changes.types.contains(SubstanceColor.syncType) else { return }
        let createdDoses = changes.rewritten.contains(doseType) ? nil : created(DoseEntry.self, changes, in: context)
        if changes.types.contains(SubstanceColor.syncType) || createdDoses == nil && changes.types.contains(doseType) {
            SubstanceColorStore.mintMissingRows(in: context)
        } else if let createdDoses, !createdDoses.isEmpty {
            mintColorRows(for: createdDoses.map(\.substance), in: context)
        }
        guard changes.types.contains(doseType) || changes.types.contains(itemType) else { return }
        let createdItems = changes.rewritten.contains(itemType) ? nil : created(InventoryItem.self, changes, in: context)
        guard let createdDoses, let createdItems else {
            InventoryService.recomputeAll(in: context)
            return
        }
        let names = createdDoses.flatMap { [$0.substance] + [$0.combinationName].compactMap(\.self) }
            + createdItems.map(\.substance)
        InventoryService.recompute(forSubstances: Set(names), in: context)
    }

    /// Merges larger than this take the whole-journal passes: one fetch by id is no cheaper.
    private nonisolated static let createdFetchLimit = 500

    /// The records of `Model` that `changes` created, or `nil` when there are too many to
    /// fetch by id or the fetch fails.
    @MainActor
    private static func created<Model: SyncRecord>(
        _: Model.Type, _ changes: SyncStoreChanges, in context: ModelContext,
    ) -> [Model]? {
        let ids = changes.created[Model.syncType] ?? []
        guard !ids.isEmpty else { return [] }
        guard ids.count <= createdFetchLimit else { return nil }
        return try? Model.fetchForSync(Array(ids), in: context)
    }

    /// Inserts a default color row for each of `names` that has none, as
    /// ``SubstanceColorStore/mintMissingRows(in:)`` does for every name in the journal.
    @MainActor
    private static func mintColorRows(for names: [String], in context: ModelContext) {
        let rows = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        var known = Set(rows.map { $0.substance.lowercased() })
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, known.insert(trimmed.lowercased()).inserted else { continue }
            context.insert(SubstanceColor(substance: trimmed, tint: SubstanceColorStore.backgroundDefaults(trimmed), usesDefault: true))
        }
    }

    /// Brings the stores that hold the owner's definitions and settings whichever profile
    /// shows (``StoreBinding/ownersWhileLinked(_:directory:)``) in step with a merge into the
    /// owner's journal, which `container` holds.
    @MainActor
    private static func refreshOwnersStores(for types: Set<String>, container: ModelContainer) {
        if types.contains(CustomSubstanceRecord.syncType) {
            CustomSubstanceStore.shared.configure(container: container)
        }
        if types.contains(CustomUnitPreset.syncType) {
            CustomUnitStore.shared.configure(container: container)
        }
        if types.contains(NotificationPreferences.syncType) {
            NotificationPreferencesStore.shared.configure(container: container)
        }
    }

    /// Brings the stores, the live session and the reminders in step with a merge into the
    /// owner's journal, which `container` holds and the screen shows.
    @MainActor
    private static func refreshOwnerSurfaces(for types: Set<String>, container: ModelContainer) {
        if types.contains(UserProfileRecord.syncType) {
            UserProfileStore.bindStore(container)
        }
        if types.contains(DoseEntry.syncType) || types.contains(Session.syncType) || types.contains(SubstanceColor.syncType) {
            ActiveSessionManager.shared.recoverSession(container: container)
        }
        if types.contains(DailyDoseItem.syncType) || types.contains(DoseRoutine.syncType)
            || types.contains(RoutineOccurrence.syncType) || types.contains(NotificationPreferences.syncType)
            || types.contains(DoseEntry.syncType) {
            Task(name: "Sync med reminders after remote merge") {
                await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
            }
        }
        if types.contains(Session.syncType) || types.contains(DoseEntry.syncType) {
            if let live = ActiveSessionManager.shared.liveSession(in: container.mainContext) {
                CheckInScheduler.dosesLogged(in: [live])
            }
        }
    }

    /// Watches for local changes across all 16 synced models (`DoseLogService.changeStream()`
    /// and, on Apple platforms, ``savesOutside(_:)``), debounced 2 s, plus a poll loop (30 s on
    /// folder transport; 5 min safety net on relay long-poll). On Android an edit to a model the
    /// dose log does not cover goes out with the next dose change, poll or return to the front.
    private func watch() {
        stopWatching()
        let isRelay = running?.transport is SyncRelayTransport
        let pollInterval = isRelay ? Self.relayPollSeconds : Self.folderPollSeconds
        watchers = [
            Task(name: "Sync after dose changes") { @MainActor in
                var gate = SyncLocalChangeGate(revision: DoseLogService.shared.revision, announced: Self.announcedChanges)
                for await _ in DoseLogService.shared.changeStream() {
                    guard gate.takeLocalChange(revision: DoseLogService.shared.revision, announced: Self.announcedChanges)
                    else { continue }
                    await SyncCoordinator.shared.requestPass()
                }
            },
            Task(name: "Sync poll") {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(pollInterval))
                    #if !canImport(Darwin)
                        // No save reaches sync here but the dose log's: the poll reads for the rest.
                        SyncCoordinator.shared.localChangesPending = true
                    #endif
                    await SyncCoordinator.shared.pass()
                }
            },
        ]
        #if canImport(Darwin)
            watchers.append(Self.savesOutside())
        #endif
    }

    #if canImport(Darwin)
        /// A pass 2 s after the last save of a synced model by any context but an engine's own:
        /// the owner's journal's, or one mirroring a journal shared with the owner, whose saves
        /// are what a pass wrote (``isEngineContext(_:)``).
        private static func savesOutside() -> Task<Void, Never> {
            Task(name: "Sync after SwiftData saves") { @DatabaseActor in
                for await note in NotificationCenter.default.notifications(named: ModelContext.didSave) {
                    if let saved = note.object as? ModelContext, SyncCoordinator.shared.isEngineContext(ObjectIdentifier(saved)) {
                        continue
                    }
                    guard touchesSyncedModel(note.userInfo) else { continue }
                    SyncCoordinator.shared.requestPass()
                }
            }
        }

        /// The entity names of the models sync leaves out.
        private static let unsyncedEntityNames = Set(SyncStore.excludedRecordTypes.map { String(describing: $0) })

        /// Whether a save wrote any model sync carries: `false` only when every record it names
        /// is of a model sync leaves out (``SyncStore/excludedRecordTypes``).
        private static func touchesSyncedModel(_ userInfo: [AnyHashable: Any]?) -> Bool {
            let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
            var named = false
            for key in keys {
                guard let value = userInfo?[key.rawValue] else { continue }
                guard let ids = value as? [PersistentIdentifier] else { return true }
                if ids.contains(where: { !unsyncedEntityNames.contains($0.entityName) }) { return true }
                named = named || !ids.isEmpty
            }
            return !named
        }
    #endif

    /// Asks for a pass 2 s after the last local change: a save and the dose log's change for it
    /// arrive together and make one pass. A pass under way is never cancelled by a later ask.
    func requestPass() {
        localChangesPending = true
        requestedPass?.cancel()
        requestedPass = Task(name: "Debounced sync after a local change") {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            requestedPass = nil
            await pass()
        }
    }

    /// Whether `context` is the context of the running owner's engine or of a linked one.
    func isEngineContext(_ context: ObjectIdentifier) -> Bool {
        guard let running else { return false }
        return ObjectIdentifier(running.engine.context) == context
            || running.linked.values.contains { ObjectIdentifier($0.engine.context) == context }
    }

    private func stopWatching() {
        for watcher in watchers {
            watcher.cancel()
        }
        watchers = []
        requestedPass?.cancel()
        requestedPass = nil
    }
}
