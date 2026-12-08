import Foundation
import os
import SwiftData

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
    }

    var running: Running?
    /// Moves on every stop. A pass or a start that finds it moved across an await has been
    /// overtaken (a profile switch, a stop) and goes no further.
    private(set) var generation = 0
    private(set) var lastStart: StartRequest?
    private(set) var passInFlight = false
    var passAgain = false
    /// When this device last read the mailboxes its paired people write to (``linkedPass(_:)``).
    var linkPolledAt: Int64 = 0
    /// For each person this device is steward of, the links, followed and membership records'
    /// digests it last followed from: nothing new to follow while all three are unchanged.
    var followedFrom: [UUID: Data] = [:]
    private var watchers: [Task<Void, Never>] = []
    /// The relay long-poll, while the app is in the foreground (``listen()``).
    var listener: Task<Void, Never>?
    let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    /// Whether this build syncs at all, read without hopping to ``DatabaseActor``: a release build
    /// links nowhere, and its lifecycle hooks skip sync entirely.
    nonisolated static var isConfigured: Bool {
        folder != nil || relayURL != nil
    }

    /// Seconds between passes while the app is open, for a transport that cannot push.
    private static let pollSeconds = 30
    private nonisolated static let pendingKey = "sync.pendingReplacement"
    nonisolated static let enabledKey = "sync.enabled"
    /// The name of the device that removed this one from its journal, for Settings ▸ Sharing; set
    /// when the removal lands and cleared when sync is turned on again.
    nonisolated static let removedFromKey = "sync.removedFrom"
    /// Set beside ``removedFromKey`` when this device had itself removed the device that removed
    /// it, so both are out.
    nonisolated static let removedMutuallyKey = "sync.removedMutually"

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

    /// Call before the journal is replaced or deleted as a whole. From here until sync starts
    /// again nothing is captured, so the wipe never goes out as deletions.
    nonisolated static func journalWillBeReplaced(_ replacement: Replacement) {
        guard isConfigured else { return }
        UserDefaults.standard.set(replacement.rawValue, forKey: pendingKey)
        if replacement == .deleteEverything {
            UserDefaults.standard.set(false, forKey: enabledKey)
            Task(name: "Turn sync off for Delete Everything") { await shared.turnedOff() }
        } else {
            Task(name: "Stop sync for a journal replacement") { await shared.stop() }
        }
    }

    private nonisolated static var pendingReplacement: Replacement? {
        UserDefaults.standard.string(forKey: pendingKey).flatMap(Replacement.init(rawValue:))
    }

    /// Whether the owner turned sync on, in onboarding or in Settings ▸ Sharing. Off on a fresh
    /// install: until it is on, this device makes no mailbox and nothing reaches the relay.
    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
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
    /// off until Reset Sync.
    private(set) var membershipUnreadable = false

    /// Starts sync over `container`, the owner's real journal, or stops it when `eligible` is
    /// false or sync is off. Starting recovers whatever a crash interrupted, then runs a pass and catches up with
    /// the other devices.
    func start(container: ModelContainer, eligible: Bool, stateDirectory: URL) async {
        lastStart = StartRequest(container: container, eligible: eligible, stateDirectory: stateDirectory)
        guard eligible, Self.isEnabled else {
            stop()
            return
        }
        if running?.container != ObjectIdentifier(container) {
            stop()
            await joinSameAccountIfAlone(stateDirectory: stateDirectory)
            guard let engine = makeEngine(container: container, stateDirectory: stateDirectory) else { return }
            watch()
            let token = generation
            await announce(engine)
            guard token == generation else { return }
        }
        listen()
        await wantPush()
        await pass()
        await reconcile()
    }

    /// A return to the foreground: a pass and a catch-up, or another try at a start that failed
    /// (the Keychain locked, the folder unreadable).
    func resume() async {
        if running == nil, let lastStart {
            await start(container: lastStart.container, eligible: lastStart.eligible, stateDirectory: lastStart.stateDirectory)
        } else {
            listen()
            await pass()
            await reconcile()
        }
    }

    /// Turns sync on and answers as soon as it runs, with what Add a Device works from; the first
    /// pass and catch-up go on behind it. `nil` when sync cannot start here (no launch has named
    /// the owner's real journal yet, or the Keychain is locked).
    func turnOn() async -> JoinContext? {
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        Self.clearRemoval()
        guard let lastStart, lastStart.eligible else { return nil }
        if running?.container != ObjectIdentifier(lastStart.container) {
            stop()
            await joinSameAccountIfAlone(stateDirectory: lastStart.stateDirectory)
            guard let engine = makeEngine(container: lastStart.container, stateDirectory: lastStart.stateDirectory) else {
                return nil
            }
            watch()
            await announce(engine)
        }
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
    /// sync state lives. Starts nothing.
    func joinSetup() throws -> (identity: SyncIdentity, stateDirectory: URL)? {
        guard let stateDirectory = lastStart?.stateDirectory else { return nil }
        return try (running?.identity ?? SyncIdentity.load(), stateDirectory)
    }

    /// Reset Sync: leaves this device's journal membership and sync state behind and starts a
    /// fresh journal that this device founds under a new identity, from the data it holds. No
    /// record on the device is touched; the other devices join the new journal with a code.
    /// `leavingAccount` also takes the journal it leaves off the account, so the fresh journal's
    /// admission key replaces the old one there and the account's next device joins the fresh one.
    func resetSync(leavingAccount: Bool = false) async throws {
        guard let stateDirectory = lastStart?.stateDirectory else { return }
        await unregisterPush()
        if leavingAccount, let journal = running?.engine.replica.journal {
            SyncSameAccount.forget(journal)
        }
        clearSameAccountWait()
        stop()
        if FileManager.default.fileExists(atPath: stateDirectory.path) {
            try FileManager.default.removeItem(at: stateDirectory)
        }
        SyncLinkedSharers.record([])
        try SyncMembershipStore(stateDirectory: stateDirectory).startFresh()
        await resume()
    }

    /// Another device removed this one, and the record that says so arrived: sync turns off and
    /// the mailbox goes, then the device starts over as Reset Sync does, keeping every entry, so
    /// its next Join is a new device's. Settings ▸ Sharing says who removed it.
    private func removed(_ removal: SyncMembershipGossip.Removal) async {
        log.notice("This device was removed from its journal")
        UserDefaults.standard.set(removal.remover, forKey: Self.removedFromKey)
        UserDefaults.standard.set(removal.mutual, forKey: Self.removedMutuallyKey)
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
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
        UserDefaults.standard.removeObject(forKey: removedFromKey)
        UserDefaults.standard.removeObject(forKey: removedMutuallyKey)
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
    private func makeEngine(container: ModelContainer, stateDirectory: URL) -> SyncEngine? {
        do {
            applyPendingReplacement(stateDirectory: stateDirectory)
            let members = SyncMembershipStore(stateDirectory: stateDirectory)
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

    /// Either replacement starts the sync state over. After Delete Everything this runs only once
    /// the owner turns sync on again, which joins as a new device would.
    func applyPendingReplacement(stateDirectory: URL) {
        guard Self.pendingReplacement != nil else { return }
        try? FileManager.default.removeItem(at: stateDirectory)
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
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
    /// asked for while one runs makes that one go round again.
    func pass() async {
        guard running != nil, Self.isEnabled else { return }
        guard !passInFlight else {
            passAgain = true
            return
        }
        passInFlight = true
        defer { passInFlight = false }
        repeat {
            passAgain = false
            await runPass()
        } while passAgain && running != nil
    }

    /// A pass that has finished when this returns, even when one was already running: what the
    /// background backup waits for.
    func passBeforeBackground() async {
        stopListening()
        while passInFlight {
            try? await Task.sleep(for: .milliseconds(50))
        }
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
        do {
            if let link = try Self.link(identity: running.identity) {
                let current = try membership(running.members, journal: engine.replica.journal, link: link.membership)
                engine.membership = current
                // The relay transport seals to and opens from the membership it holds, and also
                // opens what a device joining with the admission key seals.
                running.linked = await linkedEngines(running)
                guard token == generation else { return }
                // Envelopes from the devices of the journals shared with the owner open too.
                running.transport = Self.transport(
                    link.transport, membership: Self.opening(current, linked: running.linked),
                    couriers: running.members.couriers(for: engine.replica.journal),
                    held: lastStart.map { Self.heldItems(journal: engine.replica.journal, in: $0.stateDirectory) },
                    own: current,
                )
                self.running = running
            }
            try engine.captureLocalChanges(now: Self.now)
            await announce(engine)
            guard token == generation else { return }
            await foundForAccount(running)
            await announceSameAccountJoin(running)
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
            var taken: [String] = []
            var replies: [SyncReply] = []
            let followed = followedAnchors(running)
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
                    guard case let .membership(record) = control,
                          record.journal == engine.replica.journal || followed.contains(record.anchor)
                    else { continue }
                }
                if await takeLinked(control, from: item.sender, running: running) || take(control, running: running) {
                    passAgain = true
                    guard token == generation else { return }
                    refreshMembership(&running)
                }
            }
            try await sendOutbox(running, token: token)
            guard token == generation else { return }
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
                    replies += try target.receive(item.envelope, now: Self.now)
                    taken.append(item.id)
                } catch {
                    log.error("An envelope waits for the next pass: \(String(describing: error), privacy: .public)")
                }
                if target === engine {
                    await announce(engine)
                } else {
                    await announceLinked(target)
                }
                guard token == generation else { return }
            }
            try await running.transport.acknowledge(taken)
            if let removal = SyncMembershipGossip.removal(
                of: running.identity, journal: engine.replica.journal, members: running.members,
            ) {
                passAgain = false
                // Its own task: this pass may run in the listener, which leaving cancels, and the
                // mailbox deletion must not be cancelled with it.
                Task(name: "Leave the journal that removed this device") { await self.removed(removal) }
                return
            }
            for reply in replies {
                guard token == generation else { return }
                try await running.transport.send(reply.envelope, to: [reply.to])
            }
            try await sendOutbox(running, token: token)
            await sendLinkedOutboxes(running, token: token)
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
        do {
            try await SyncOutboxDelivery.send(
                engine.outbox(), to: Self.audiences(of: engine, stateDirectory: lastStart?.stateDirectory),
                over: running.transport,
                acknowledge: { try engine.acknowledge(sequence: $0) },
                isCurrent: { token == generation },
            )
        } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
            // A full mailbox waits for its device to read it; the pass goes on to read this one.
            log.error("Outbox waits on a full mailbox: \(String(describing: error), privacy: .public)")
        }
    }

    /// Tells the screens what a step wrote: those showing a deleted record close, and the journal's
    /// caches read the store again, so nothing keeps a model another context deleted.
    private func announce(_ engine: SyncEngine) async {
        let changes = engine.takeStoreChanges()
        guard changes.changed else { return }
        await MainActor.run {
            if !changes.deleted.isEmpty {
                AppNavigator.shared.closeJournalRecords(naming: changes.deleted)
            }
            DoseLogEntries.shared.invalidate()
            DoseLogService.shared.changed()
        }
    }

    /// A pass after each dose change, and one every ``pollSeconds`` while the app runs. The polling
    /// stands in for a push the folder transport cannot make.
    private func watch() {
        stopWatching()
        watchers = [
            Task(name: "Sync after dose changes") { @MainActor in
                for await _ in DoseLogService.shared.changeStream() {
                    try? await Task.sleep(for: .seconds(2))
                    await SyncCoordinator.shared.pass()
                }
            },
            Task(name: "Sync poll") {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Self.pollSeconds))
                    await SyncCoordinator.shared.pass()
                }
            },
        ]
    }

    private func stopWatching() {
        for watcher in watchers {
            watcher.cancel()
        }
        watchers = []
    }
}
