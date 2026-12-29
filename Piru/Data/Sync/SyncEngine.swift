import Foundation
import SwiftData

/// What a sync step wrote to the journal store.
nonisolated struct SyncStoreChanges: Hashable, Sendable {
    var changed = false
    /// Ids of the records it deleted.
    var deleted: Set<UUID> = []
    /// Sync types (`SyncRecord.syncType`) touched by creates, updates, or deletions.
    var types: Set<String> = []
    /// Ids of the records it created, by sync type: records with no earlier state here.
    var created: [String: Set<UUID>] = [:]
    /// Sync types of the records it updated or deleted, whose earlier values are gone.
    var rewritten: Set<String> = []

    mutating func record(_ applications: [SyncApplication]) {
        guard !applications.isEmpty else { return }
        changed = true
        for application in applications {
            let key = application.record
            types.insert(key.type)
            switch application {
            case .create:
                created[key.type, default: []].insert(key.id)
            case .update:
                rewritten.insert(key.type)
            case .delete:
                rewritten.insert(key.type)
                deleted.insert(key.id)
            }
        }
    }

    mutating func recordDeleted(_ keys: [SyncRecordKey]) {
        guard !keys.isEmpty else { return }
        changed = true
        for key in keys {
            types.insert(key.type)
            rewritten.insert(key.type)
            deleted.insert(key.id)
        }
    }
}

/// An envelope to send to one device.
nonisolated struct SyncReply: Hashable, Sendable {
    let to: SyncDeviceID
    let envelope: Data
}

/// What an envelope held, once its signature checked out against the membership.
nonisolated enum SyncOpened: Sendable {
    case batch(SyncBatch)
    case reconcile(SyncReconcile.Message, from: SyncDeviceID)
    /// The sender is not a member yet. The envelope is kept for when it is.
    case deferred
    /// The envelope is malformed or its signature fails. It is dropped.
    case refused
}

/// Seals what this device sends and opens what it receives. ``SignedSyncCodec`` signs with the
/// device's key; the engine never sees an envelope's bytes as anything but opaque.
nonisolated protocol SyncEnvelopeCodec {
    func seal(_ batch: SyncBatch) throws -> Data
    func seal(_ message: SyncReconcile.Message) throws -> Data
    func open(_ envelope: Data, membership: SyncMembership) -> SyncOpened
}

/// One device's sync for one journal: the store, the saved sync state and the codec, driven so
/// that a crash or a failed save at any step loses nothing and sends nothing twice as new.
///
/// - Local edits: ``captureLocalChanges(now:)`` compares the store with the ledger and queues the
///   result as one sealed batch in the outbox, in the same transaction that saves the ledger.
/// - Received envelopes: ``receive(_:now:)`` keeps a batch or a piece of state in the inbox first,
///   then merges it (see ``SyncStateStore`` for the commit order). A reconciliation step that holds
///   no data is answered at once.
/// - Catching up: ``startReconciliation(now:)`` opens an exchange with one peer
///   (``SyncReconcile``).
///
/// Every call first recovers when it has not yet, or when the call before it failed: the saved
/// state is reloaded, the engine's own context rolled back, and an interrupted merge finished.
/// So the caller's whole error handling is to call again later.
///
/// It is not `Sendable`: it lives in one isolation domain, which runs its calls one at a time.
final nonisolated class SyncEngine {
    let state: SyncStateStore
    let codec: any SyncEnvelopeCodec
    /// Who takes part. After it changes, ``processInbox(now:)`` merges what was waiting on it.
    var membership: SyncMembership
    /// Returns the `Session.sharedExperienceID`s that linked person `person` participates in.
    /// `nil` fails closed (no shared experiences) so a `.sessions` reader never receives sessions
    /// shared with another person.
    var sharedExperienceIDs: (@Sendable (UUID) -> Set<UUID>)?
    /// The engine's own context, so rolling it back never touches edits made elsewhere.
    let context: ModelContext
    private(set) var replica: SyncReplica
    private var recovered = false
    /// Peers whose last prints held only some of the differing buckets: the next round with each
    /// starts once the state this device asked for has arrived. Kept in memory; a relaunch catches
    /// up afresh.
    private var continuing: Set<SyncDeviceID> = []
    /// Each peer's rounds of prints in the current catch-up, which bound ``continuing``.
    private var rounds: [SyncDeviceID: Rounds] = [:]
    /// What the engine wrote to the store since the last ``takeStoreChanges()``.
    private var storeChanges = SyncStoreChanges()
    /// When each device was last heard from: a batch it signed, or a catch-up step it sent, that
    /// checked out against the membership. Kept in memory; the coordinator saves it for Sharing.
    private(set) var heard: [SyncDeviceID: Int64] = [:]

    /// Larger envelopes are refused unread. A state piece of ``SyncReconcile/recordsPerMessage``
    /// records stays far below it.
    static let maxEnvelopeBytes = 4 * 1024 * 1024

    /// Rounds of prints one catch-up takes at most. A round carries about 5,000 records' prints
    /// (``SyncPayloadBudget/bytes`` at about 105 bytes each), so 32 rounds cover about 160,000
    /// records, three times a 50,000-record journal (ten entries a day for 13 years). A longer
    /// journal finishes in the next scheduled catch-up, which starts where this one stopped.
    static let maxRounds = 32

    /// One peer's rounds of prints in a catch-up: how many came, and the buckets the last covered.
    private struct Rounds {
        var count = 0
        var buckets: Set<Int> = []
    }

    init(
        container: ModelContainer, state: SyncStateStore, codec: any SyncEnvelopeCodec, membership: SyncMembership,
        journal: UUID, device: SyncDeviceID,
    ) {
        context = ModelContext(container)
        context.autosaveEnabled = false
        self.state = state
        self.codec = codec
        self.membership = membership
        replica = SyncReplica(journal: journal, device: device)
    }

    private var store: SyncStore {
        SyncStore(context: context)
    }

    private var types: Set<String> {
        SyncStore.syncTypes
    }

    // MARK: Public steps

    /// Finds local edits and queues them for sending. While the device waits for its first
    /// catch-up (``SyncReplica/awaitingCatchUp``) it finds nothing, unless it has no other device
    /// to catch up with.
    func captureLocalChanges(now: Int64) throws {
        try guarded(now: now) {
            try bindNewRecords()
            try advanceRecreatedGenerations()
            try capture(store.observeAll(ledger: replica.ledger), now: now)
        }
    }

    /// Whether another of the owner's devices still takes part: the devices a first catch-up is
    /// with. A linked person's devices hold only what the owner shares with them, never more.
    var hasPeers: Bool {
        membership.devices.contains { $0.key != replica.device && !$0.value.retired && $0.value.person == membership.owner }
    }

    /// Marks the first catch-up as done, so local edits go out from here on.
    private func caughtUp() throws {
        guard replica.awaitingCatchUp else { return }
        var next = replica
        next.awaitingCatchUp = false
        try state.commit(&next)
        replica = next
    }

    /// Takes an envelope from the relay or a peer, and answers the envelopes to send straight
    /// back to that peer.
    func receive(_ envelope: Data, now: Int64) throws -> [SyncReply] {
        guard envelope.count <= Self.maxEnvelopeBytes else { return [] }
        return try guarded(now: now) {
            let opened = codec.open(envelope, membership: membership)
            switch opened {
            case let .batch(batch): heard[batch.device] = now
            case let .reconcile(_, sender): heard[sender] = now
            case .deferred, .refused: break
            }
            switch opened {
            case .refused:
                return []
            case let .reconcile(message, _) where message.recipient != replica.device:
                return []
            case let .reconcile(.summary(summary), sender):
                guard reconcilesWith(sender) else { return [] }
                guard let answer = try SyncReconcile.answer(summary, from: view(for: sender), types: types) else { return [] }
                if case let .prints(prints) = answer, prints.buckets.isEmpty, isOwner(sender) { try caughtUp() }
                return try [SyncReply(to: sender, envelope: codec.seal(answer))]
            case let .reconcile(.prints(prints), sender):
                guard reconcilesWith(sender) else { return [] }
                let (send, request) = try SyncReconcile.differences(prints, from: view(for: sender), types: types)
                let partial = prints.more == true
                if continues(with: sender, after: prints, requesting: request) {
                    continuing.insert(sender)
                } else {
                    continuing.remove(sender)
                }
                if request.isEmpty, !partial, isOwner(sender) { try caughtUp() }
                guard !send.isEmpty || !request.isEmpty else { return [] }
                return try stateEnvelopes(for: send, requested: request, to: sender, now: now)
            case .deferred:
                _ = try state.enqueue(envelope, now: now, verified: false)
                return []
            case .batch, .reconcile(.state, _):
                let id = try state.enqueue(envelope, now: now, verified: true)
                return try processInboxItems(now: now, replyingTo: (id, opened))
            }
        }
    }

    /// Merges whatever the inbox holds that can be merged now: after a membership change, or
    /// when a reading that was too far ahead has come due. Answers nothing to send: a peer that
    /// waited for an answer has moved on, and catches up in its next exchange.
    func processInbox(now: Int64) throws {
        try guarded(now: now) { _ = try processInboxItems(now: now, replyingTo: nil) }
    }

    /// The first step of catching up with one peer. One side of every exchange is an owner
    /// device: a linked person's device forwards only that person's writes, so two of them could
    /// never settle a difference in the owner's records.
    func startReconciliation(with peer: SyncDeviceID, now: Int64) throws -> Data {
        try guarded(now: now) {
            rounds[peer] = nil
            try bindNewRecords()
            try advanceRecreatedGenerations()
            try capture(store.observeAll(ledger: replica.ledger), now: now)
            return try codec.seal(SyncReconcile.summary(of: view(for: peer), to: peer, types: types))
        }
    }

    /// What the engine wrote to the store since the last call: screens showing a deleted record
    /// close, and every cache of the journal reads it again.
    func takeStoreChanges() -> SyncStoreChanges {
        defer { storeChanges = SyncStoreChanges() }
        return storeChanges
    }

    /// Sealed batches waiting for the relay, oldest first.
    func outbox() throws -> [(sequence: UInt64, envelope: Data)] {
        try state.outbox()
    }

    /// Forgets a batch the relay has taken.
    func acknowledge(sequence: UInt64) throws {
        try state.acknowledge(sequence: sequence)
    }

    // MARK: Recovery

    /// Reloads the saved state and finishes a merge a crash interrupted. Run it at launch,
    /// before the journal is open for editing: the store changes it writes again win over an edit
    /// to the same field made before it ran.
    func recover(now: Int64) throws {
        context.rollback()
        replica = try state.load(journal: replica.journal, device: replica.device)
        if try state.isEmpty {
            // New sync state: the device's other devices may hold more than its store (a restored
            // backup, a reinstall), so it catches up before its own edits go out. The header is
            // saved at once, so a relaunch keeps this identity rather than making another.
            replica.awaitingCatchUp = true
            try state.commit(&replica)
        }
        if let applying = try state.applying() {
            var next = replica
            let losingDoses = try store.sessionsTouched(by: applying.applications)
            var causes = try store.applyWithoutSaving(applying.applications, to: &next)
            try store.refreshSessionBounds(losingDoses.union(store.sessionsTouched(by: applying.applications)))
            for row in applying.causes where causes[row.record] == nil {
                causes[row.record] = row.cause
            }
            if context.hasChanges {
                try context.save()
                storeChanges.record(applying.applications)
            }
            try finish(&next, inbox: applying.inbox, done: applying.done, touched: [], causes: causes, now: now)
        }
        if !replica.ledger.unappliedValues.isEmpty {
            var next = replica
            let before = next.ledger.unappliedValues.count
            try store.retryUnapplied(in: &next)
            if next.ledger.unappliedValues.count != before {
                try state.commit(&next)
                replica = next
                storeChanges.changed = true
            }
        }
        recovered = true
    }

    private func guarded<T>(now: Int64, _ body: () throws -> T) throws -> T {
        if !recovered { try recover(now: now) }
        do {
            return try body()
        } catch {
            recovered = false
            throw error
        }
    }

    // MARK: Steps

    private func isOwner(_ device: SyncDeviceID) -> Bool {
        membership.devices[device]?.person == membership.owner
    }

    private func reconcilesWith(_ peer: SyncDeviceID) -> Bool {
        let owner = membership.owner
        return membership.devices[peer]?.person == owner || membership.devices[replica.device]?.person == owner
    }

    /// Captures `observed`, removes what merged deletions removed, saves the ledger and queues the
    /// batch in one transaction, then captures the references that removal cleared. While the
    /// device waits for its first catch-up, local edits wait too.
    private func capture(
        _ observed: [SyncRecordKey: [String: SyncValue]?], now: Int64, causes: [SyncRecordKey: SyncCause] = [:],
    ) throws {
        if replica.awaitingCatchUp, hasPeers, causes.isEmpty { return }
        var next = replica
        // Alone in the journal, the device holds all there is: nothing to catch up with, now or
        // when another device joins.
        if next.awaitingCatchUp, !hasPeers { next.awaitingCatchUp = false }
        let (batch, captured) = next.capture(observed, membership: membership, now: now, causes: causes)
        let cleared = try store.removeStale(captured.staleRecords, from: &next)
        storeChanges.recordDeleted(captured.staleRecords)
        let outbox = try (batch.map { next.split($0) } ?? []).map { try (sequence: $0.sequence, envelope: codec.seal($0)) }
        try state.commit(&next, outbox: outbox)
        replica = next
        if !cleared.isEmpty {
            try capture(store.observe(Set(cleared.keys)), now: now, causes: cleared)
        }
    }

    /// `replyingTo` is the envelope just received, already opened under the same membership:
    /// it is merged without opening it again.
    private func processInboxItems(now: Int64, replyingTo: (id: Int64, opened: SyncOpened)?) throws -> [SyncReply] {
        try state.pruneInbox(now: now)
        var replies: [SyncReply] = []
        for item in try state.inbox() {
            let reply = item.id == replyingTo?.id
            let answers = try process(item, opened: reply ? replyingTo?.opened : nil, now: now)
            if reply { replies = answers }
        }
        return replies
    }

    /// Merges one inbox envelope, and answers what to send back to its sender.
    private func process(_ item: SyncStateStore.InboxItem, opened: SyncOpened?, now: Int64) throws -> [SyncReply] {
        switch opened ?? codec.open(item.envelope, membership: membership) {
        case .deferred:
            return []
        case .refused, .reconcile(.summary, _), .reconcile(.prints, _):
            try state.removeInbox([item.id])
            return []
        case let .reconcile(message, _) where message.recipient != replica.device:
            try state.removeInbox([item.id])
            return []
        case let .batch(batch):
            _ = try merge(item.id, touched: Set(batch.changes.map(\.record)), now: now) { next in
                switch next.merge(batch, membership: membership, now: now) {
                case let .applied(applications, _): (applications, true)
                case .deferred: ([], false)
                case .duplicate, .refused: ([], true)
                }
            }
            return []
        case let .reconcile(.state(message), sender):
            guard reconcilesWith(sender) else {
                try state.removeInbox([item.id])
                return []
            }
            let done = try merge(item.id, touched: Set(message.changes.map(\.record)), now: now) { next in
                let outcome = next.mergeState(message, from: sender, membership: membership, now: now)
                return (outcome.applications, outcome.deferred == 0)
            }
            if done, message.requested.isEmpty, message.more != true {
                if continuing.remove(sender) != nil { return try [nextRound(with: sender)] }
                if isOwner(sender) { try caughtUp() }
            }
            guard done, !message.requested.isEmpty else { return [] }
            return try stateEnvelopes(for: message.requested, requested: [], to: sender, now: now)
        }
    }

    /// The crash-safe merge:
    /// 1. Capture local edits to the touched records.
    /// 2. Merge, and write the result into the context.
    /// 3. Save the merged ledger with the store changes it calls for (the applying marker).
    /// 4. Save the store.
    /// 5. Capture what the deletion cleared and any edit made meanwhile, then save the ledger,
    ///    outbox and inbox and clear the marker, together.
    ///
    /// A crash after step 3 leaves a marker that ``recover(now:)`` finishes from step 4 on.
    /// Answers whether the envelope is done with.
    private func merge(
        _ inbox: Int64, touched: Set<SyncRecordKey>, now: Int64,
        _ body: (inout SyncReplica) -> (applications: [SyncApplication], done: Bool),
    ) throws -> Bool {
        try advanceRecreatedGenerations()
        try capture(store.observe(touched), now: now)
        var next = replica
        let (applications, done) = body(&next)
        let losingDoses = try store.sessionsTouched(by: applications)
        let causes = try store.applyWithoutSaving(applications, to: &next)
        try store.refreshSessionBounds(losingDoses.union(store.sessionsTouched(by: applications)))
        if context.hasChanges {
            try state.beginApplying(&next, inbox: inbox, done: done, applications: applications, causes: causes)
            #if DEBUG
                try state.fault?(.storeSave)
            #endif
            try context.save()
            storeChanges.record(applications)
        }
        try finish(&next, inbox: inbox, done: done, touched: touched, causes: causes, now: now)
        return done
    }

    /// Step 5, and the end of a recovered merge.
    private func finish(
        _ next: inout SyncReplica, inbox: Int64, done: Bool, touched: Set<SyncRecordKey>,
        causes: [SyncRecordKey: SyncCause], now: Int64,
    ) throws {
        let waiting = next.awaitingCatchUp && hasPeers
        let observed = try store.observe(waiting ? Set(causes.keys) : touched.union(causes.keys))
        let (followUp, _) = next.capture(observed, membership: membership, now: now, causes: causes)
        let outbox = try (followUp.map { next.split($0) } ?? []).map { try (sequence: $0.sequence, envelope: codec.seal($0)) }
        try state.commit(&next, outbox: outbox, removingInbox: done ? [inbox] : [], clearingApplying: true)
        replica = next
    }

    /// Whether another round follows these prints. Only one that this device's request makes the
    /// peer answer: a peer's `more` alone waits for the next scheduled catch-up. And only while
    /// the rounds advance: each round must cover none of the buckets of the round before, which
    /// its state should have settled, and the catch-up stays within ``maxRounds``.
    private func continues(with peer: SyncDeviceID, after prints: SyncReconcile.Prints, requesting request: [SyncRecordKey]) -> Bool {
        guard prints.more == true else {
            rounds[peer] = nil
            return false
        }
        var round = rounds[peer] ?? Rounds()
        round.count += 1
        let advanced = round.buckets.isDisjoint(with: prints.buckets)
        round.buckets = Set(prints.buckets)
        rounds[peer] = round
        return !request.isEmpty && advanced && round.count < Self.maxRounds
    }

    /// The summary that starts the next round of a catch-up whose prints came in parts.
    private func nextRound(with peer: SyncDeviceID) throws -> SyncReply {
        try SyncReply(to: peer, envelope: codec.seal(SyncReconcile.summary(of: view(for: peer), to: peer, types: types)))
    }

    /// This device's state of `keys`, sealed, after capturing any local edit to them so the
    /// store and the ledger agree. Applies the same visibility rules as ``view(for:)`` so stopped
    /// writers' records and owner-only models are never served to a linked peer.
    private func stateEnvelopes(
        for keys: [SyncRecordKey], requested: [SyncRecordKey], to peer: SyncDeviceID, now: Int64,
    ) throws -> [SyncReply] {
        try advanceRecreatedGenerations()
        try capture(store.observe(Set(keys)), now: now)
        let visible = try visibleKeys(for: peer)
        let keys = visible.map { visible in keys.filter(visible.contains) } ?? keys
        let observed = try store.observe(Set(keys))
        return try SyncReconcile.stateMessages(for: keys, requested: requested, replica: replica, observed: observed, to: peer)
            .map { try SyncReply(to: peer, envelope: codec.seal($0)) }
    }
}

// MARK: - Linked people

nonisolated extension SyncEngine {
    /// The records `peer` may read, or `nil` for all synced models (the owner's own devices):
    /// - A linked reader with `.everything` scope reads only journal types
    ///   (``SyncMembership/linkedRecordTypes``: doses, sessions, notes) and never owner-only models
    ///   such as inventory, meds, user profile, labs, or preferences.
    /// - A linked reader with `.sessions` scope reads only sessions shared *with that specific
    ///   person* (their audience names them, or their experience id is in `sharedExperienceIDs`),
    ///   their doses and notes, and every journal record bound to that person.
    /// - A retired or unknown device reads nothing.
    func readable(by peer: SyncDeviceID) throws -> Set<SyncRecordKey>? {
        guard let member = membership.devices[peer], !member.retired else { return [] }
        if member.person == membership.owner { return nil }
        guard let scope = membership.scope(of: peer) else { return [] }
        switch scope {
        case .everything:
            return try journalKeys()
        case .sessions:
            return try sharedSessionRecords(for: member.person, includeDeleted: false).union(
                replica.ledger.records.keys.filter {
                    SyncMembership.linkedRecordTypes.contains($0.type) && SyncAuthorship.isBound($0.id, to: member.person)
                },
            )
        }
    }

    /// Keys of journal records (`dose`, `session`, `sessionNote`) visible to a `.sessions` reader,
    /// including deleted records that belonged to a session shared with `person` so deletions of
    /// shared records propagate without leaking deletions of private ones.
    func outboxKeys(for person: UUID) throws -> Set<SyncRecordKey> {
        try sharedSessionRecords(for: person, includeDeleted: true).union(
            replica.ledger.records.keys.filter {
                SyncMembership.linkedRecordTypes.contains($0.type) && SyncAuthorship.isBound($0.id, to: person)
            },
        )
    }

    private func journalKeys() throws -> Set<SyncRecordKey> {
        var keys = Set(replica.ledger.records.keys.filter { SyncMembership.linkedRecordTypes.contains($0.type) })
        for session in try Session.fetchAllForSync(in: context) {
            keys.insert(session.syncKey)
        }
        for dose in try DoseEntry.fetchAllForSync(in: context) {
            keys.insert(dose.syncKey)
        }
        for note in try SessionNote.fetchAllForSync(in: context) {
            keys.insert(note.syncKey)
        }
        return keys
    }

    /// The sessions shared with `person` with every dose and note in them, plus the sessions
    /// `person` opened. A session is shared with them when its audience names them
    /// (``Session/audiencePeople``) or its experience id is one of `sharedExperienceIDs(person)`.
    /// A session `person` opened but the owner never shared carries only its own record here: the
    /// doses and notes `person` wrote reach them through their bound ids, and the owner's entries
    /// in it stay private. When `includeDeleted` is set, also includes tombstoned
    /// sessions/doses/notes whose winning ledger digests match the shared sessions: a deleted
    /// session counts when its experience id was allowed, or when an audience row of its named
    /// `person`. The audience rows themselves are never among the keys.
    func sharedSessionRecords(for person: UUID, includeDeleted: Bool = false) throws -> Set<SyncRecordKey> {
        let allowed = sharedExperienceIDs?(person) ?? []
        let sessions = try Session.fetchAllForSync(in: context)
        var matchedSessionIDs: Set<UUID> = []
        var keys: Set<SyncRecordKey> = []
        for session in sessions {
            let inExperience = session.sharedExperienceID.map(allowed.contains) ?? false
            guard inExperience || session.audiencePeople.contains(person) else {
                if SyncAuthorship.isBound(session.id, to: person) {
                    keys.insert(session.syncKey)
                }
                continue
            }
            matchedSessionIDs.insert(session.id)
            keys.insert(session.syncKey)
            keys.formUnion((session.doses ?? []).map(\.syncKey))
            keys.formUnion((session.notes ?? []).map(\.syncKey))
        }
        guard includeDeleted else { return keys }
        let allowedDigests = Set(allowed.map { SyncValue.uuid($0).digest })
        let personDigest = SyncValue.uuid(person).digest
        let audienceSessionDigests = Set(replica.ledger.records.compactMap { key, entry -> UInt64? in
            guard key.type == SessionAudienceMember.syncType, entry.fields["person"]?.digest == personDigest else { return nil }
            return entry.fields["session"]?.digest
        })
        for (key, entry) in replica.ledger.records where key.type == Session.syncType {
            let inExperience = entry.fields["sharedExperienceID"].map { allowedDigests.contains($0.digest) } ?? false
            let inAudience = entry.isGone && audienceSessionDigests.contains(SyncValue.uuid(key.id).digest)
            if inExperience || inAudience {
                matchedSessionIDs.insert(key.id)
                keys.insert(key)
            }
        }
        guard !matchedSessionIDs.isEmpty else { return keys }
        let sessionDigests = Set(matchedSessionIDs.map { SyncValue.uuid($0).digest })
        for (key, entry) in replica.ledger.records
            where key.type == DoseEntry.syncType || key.type == SessionNote.syncType {
            if let digest = entry.fields["session"]?.digest, sessionDigests.contains(digest) {
                keys.insert(key)
            }
        }
        return keys
    }

    /// The keys visible in catch-up with `peer`, or `nil` for the whole replica (owner ↔ owner).
    /// Excludes stopped writers' records on both sides of an owner ↔ linked-reader catch-up so
    /// remaining readers and the owner agree on the same buckets without thrashing.
    private func visibleKeys(for peer: SyncDeviceID) throws -> Set<SyncRecordKey>? {
        let readable = try readable(by: peer)
        let peerPerson = membership.devices[peer]?.person
        let myPerson = membership.devices[replica.device]?.person
        let linkedPerson: UUID? = if let peerPerson, peerPerson != membership.owner {
            peerPerson
        } else if let myPerson, myPerson != membership.owner {
            myPerson
        } else {
            nil
        }
        guard let linkedPerson else { return readable }
        let others = membership.writers.subtracting(membership.readers.keys).subtracting([linkedPerson])
        let base = readable ?? Set(replica.ledger.records.keys.filter { SyncMembership.linkedRecordTypes.contains($0.type) })
        guard !others.isEmpty else { return base }
        return base.filter { key in
            !others.contains { SyncAuthorship.isBound(key.id, to: $0) }
        }
    }

    /// The replica as a catch-up with `peer` sees it.
    private func view(for peer: SyncDeviceID) throws -> SyncReplica {
        guard let keys = try visibleKeys(for: peer) else { return replica }
        return replica.restricted(to: keys)
    }

    /// `envelope`, an outbox batch, narrowed to changes whose record is in `keys`. `nil` when
    /// nothing in it is for the recipient; the gap is one their receipt ranges allow.
    func envelope(_ envelope: Data, restrictedTo keys: Set<SyncRecordKey>) throws -> Data? {
        guard case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: envelope) else { return nil }
        let batch = try SyncBatch.decodePayload(signed.payload)
        let changes = batch.changes.filter { keys.contains($0.record) }
        guard !changes.isEmpty else { return nil }
        return try codec.seal(SyncBatch(journal: batch.journal, device: batch.device, sequence: batch.sequence, changes: changes))
    }

    /// `envelope`, an outbox batch, narrowed to changes whose record type is in `types` (used for
    /// `.everything`-scoped linked readers so owner-only models never leave for linked devices).
    func envelope(_ envelope: Data, restrictedToTypes types: Set<String>) throws -> Data? {
        guard case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: envelope) else { return nil }
        let batch = try SyncBatch.decodePayload(signed.payload)
        let changes = batch.changes.filter { types.contains($0.record.type) }
        guard !changes.isEmpty else { return nil }
        return try codec.seal(SyncBatch(journal: batch.journal, device: batch.device, sequence: batch.sequence, changes: changes))
    }

    /// Gives every record this device created, and has not sent yet, an id bound to its person,
    /// when its person is a linked one: a linked person's device writes only such records. Run
    /// before each capture; a log screen that makes bound ids leaves nothing for it to do.
    /// Moves each content-keyed record whose id the ledger holds as deleted to its next free
    /// generation (``SyncGenerational``): a favorite added again, a color picked again, a routine
    /// renamed back. Run before every capture, which would otherwise take the record for one a
    /// merged deletion left behind and remove it. A hidden id (a non-owner's deletion) stays put:
    /// advancing past it would bring back what the ledger hides.
    func advanceRecreatedGenerations() throws {
        let ledger = replica.ledger
        func advance<Model: SyncGenerational>(_: Model.Type) throws {
            for record in try Model.fetchAllForSync(in: context) {
                while ledger[record.syncKey]?.deleted != nil {
                    record.syncGeneration += 1
                }
            }
        }
        try advance(DoseRoutine.self)
        try advance(RoutineOccurrence.self)
        try advance(SubstanceColor.self)
        try advance(FavoriteSubstance.self)
        try advance(UserProfileRecord.self)
        try advance(NotificationPreferences.self)
        try advance(DiaryPage.self)
        if context.hasChanges {
            try context.save()
            storeChanges.changed = true
        }
    }

    func bindNewRecords() throws {
        guard let person = membership.devices[replica.device]?.person, person != membership.owner else { return }
        let ledger = replica.ledger
        func unbound(_ key: SyncRecordKey) -> Bool {
            ledger[key] == nil && !SyncAuthorship.isBound(key.id, to: person)
        }
        for session in try Session.fetchAllForSync(in: context) where unbound(session.syncKey) {
            session.id = SyncAuthorship.id(for: person)
        }
        for dose in try DoseEntry.fetchAllForSync(in: context) where unbound(dose.syncKey) {
            dose.id = SyncAuthorship.id(for: person)
        }
        for note in try SessionNote.fetchAllForSync(in: context) where unbound(note.syncKey) {
            note.id = SyncAuthorship.id(for: person)
        }
        if context.hasChanges {
            try context.save()
            storeChanges.changed = true
        }
    }
}
