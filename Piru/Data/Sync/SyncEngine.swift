import Foundation
import SwiftData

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
    /// The engine's own context, so rolling it back never touches edits made elsewhere.
    let context: ModelContext
    private(set) var replica: SyncReplica
    private var recovered = false

    /// Larger envelopes are refused unread. A state piece of ``SyncReconcile/recordsPerMessage``
    /// records stays far below it.
    static let maxEnvelopeBytes = 4 * 1024 * 1024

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

    /// Finds local edits and queues them for sending.
    func captureLocalChanges(now: Int64) throws {
        try guarded(now: now) {
            try capture(store.observeAll(ledger: replica.ledger), now: now)
        }
    }

    /// Takes an envelope from the relay or a peer, and answers the envelopes to send straight
    /// back to that peer.
    func receive(_ envelope: Data, now: Int64) throws -> [Data] {
        guard envelope.count <= Self.maxEnvelopeBytes else { return [] }
        return try guarded(now: now) {
            switch codec.open(envelope, membership: membership) {
            case .refused:
                return []
            case let .reconcile(message, _) where message.recipient != replica.device:
                return []
            case let .reconcile(.summary(summary), sender):
                guard reconcilesWith(sender) else { return [] }
                return try SyncReconcile.answer(summary, from: replica, types: types).map { try [codec.seal($0)] } ?? []
            case let .reconcile(.prints(prints), sender):
                guard reconcilesWith(sender) else { return [] }
                let (send, request) = SyncReconcile.differences(prints, from: replica, types: types)
                guard !send.isEmpty || !request.isEmpty else { return [] }
                return try stateEnvelopes(for: send, requested: request, to: sender, now: now)
            case .deferred:
                let id = try state.enqueue(envelope, now: now, verified: false)
                return try processInboxItems(now: now, replyingTo: id)
            case .batch, .reconcile(.state, _):
                let id = try state.enqueue(envelope, now: now, verified: true)
                return try processInboxItems(now: now, replyingTo: id)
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
            try capture(store.observeAll(ledger: replica.ledger), now: now)
            return try codec.seal(SyncReconcile.summary(of: replica, to: peer, types: types))
        }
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
        if let applying = try state.applying() {
            var next = replica
            var causes = try store.applyWithoutSaving(applying.applications, to: &next)
            for row in applying.causes where causes[row.record] == nil {
                causes[row.record] = row.cause
            }
            if context.hasChanges { try context.save() }
            try finish(&next, inbox: applying.inbox, done: applying.done, touched: [], causes: causes, now: now)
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

    private func reconcilesWith(_ peer: SyncDeviceID) -> Bool {
        let owner = membership.owner
        return membership.devices[peer]?.person == owner || membership.devices[replica.device]?.person == owner
    }

    /// Captures `observed`, removes what merged deletions removed, saves the ledger and queues the
    /// batch in one transaction, then captures the references that removal cleared.
    private func capture(
        _ observed: [SyncRecordKey: [String: SyncValue]?], now: Int64, causes: [SyncRecordKey: SyncCause] = [:],
    ) throws {
        var next = replica
        let (batch, captured) = next.capture(observed, membership: membership, now: now, causes: causes)
        let cleared = try store.removeStale(captured.staleRecords, from: &next)
        let outbox = try batch.map { try [(sequence: $0.sequence, envelope: codec.seal($0))] } ?? []
        try state.commit(&next, outbox: outbox)
        replica = next
        if !cleared.isEmpty {
            try capture(store.observe(Set(cleared.keys)), now: now, causes: cleared)
        }
    }

    private func processInboxItems(now: Int64, replyingTo: Int64?) throws -> [Data] {
        try state.pruneInbox(now: now)
        var replies: [Data] = []
        for item in try state.inbox() {
            let answers = try process(item, now: now)
            if item.id == replyingTo { replies = answers }
        }
        return replies
    }

    /// Merges one inbox envelope, and answers what to send back to its sender.
    private func process(_ item: SyncStateStore.InboxItem, now: Int64) throws -> [Data] {
        switch codec.open(item.envelope, membership: membership) {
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
        try capture(store.observe(touched), now: now)
        var next = replica
        let (applications, done) = body(&next)
        let causes = try store.applyWithoutSaving(applications, to: &next)
        if context.hasChanges {
            try state.beginApplying(&next, inbox: inbox, done: done, applications: applications, causes: causes)
            try state.fault?(.storeSave)
            try context.save()
        }
        try finish(&next, inbox: inbox, done: done, touched: touched, causes: causes, now: now)
        return done
    }

    /// Step 5, and the end of a recovered merge.
    private func finish(
        _ next: inout SyncReplica, inbox: Int64, done: Bool, touched: Set<SyncRecordKey>,
        causes: [SyncRecordKey: SyncCause], now: Int64,
    ) throws {
        let observed = try store.observe(touched.union(causes.keys))
        let (followUp, _) = next.capture(observed, membership: membership, now: now, causes: causes)
        let outbox = try followUp.map { try [(sequence: $0.sequence, envelope: codec.seal($0))] } ?? []
        try state.commit(&next, outbox: outbox, removingInbox: done ? [inbox] : [], clearingApplying: true)
        replica = next
    }

    /// This device's state of `keys`, sealed, after capturing any local edit to them so the
    /// store and the ledger agree.
    private func stateEnvelopes(
        for keys: [SyncRecordKey], requested: [SyncRecordKey], to peer: SyncDeviceID, now: Int64,
    ) throws -> [Data] {
        try capture(store.observe(Set(keys)), now: now)
        let observed = try store.observe(Set(keys))
        return try SyncReconcile.stateMessages(for: keys, requested: requested, replica: replica, observed: observed, to: peer)
            .map { try codec.seal($0) }
    }
}
