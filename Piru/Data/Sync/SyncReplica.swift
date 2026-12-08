import Foundation

/// Who takes part in a journal's sync. The journal's owner may change anything from any of their
/// devices. A linked person in ``writers`` may create records and change or delete the ones they
/// created; ``SyncLedger`` applies the rule.
nonisolated struct SyncMembership: Hashable, Codable, Sendable {
    /// Linked writers receive capabilities for journal content. Control records require
    /// the owner's authority; each future content type needs an explicit capability here.
    static let linkedRecordTypes: Set<String> = ["dose", "session", "sessionNote"]

    struct Device: Hashable, Codable, Sendable {
        var person: UUID
        /// Ed25519, raw representation.
        var signingKey: Data
        /// X25519, raw representation: what this journal's changes are sealed to.
        var agreementKey: Data
        /// A device removed from the journal. It sends nothing more, but the writes it made stay
        /// its person's, so they still merge when another device forwards them.
        var retired = false
    }

    var owner: UUID
    var devices: [SyncDeviceID: Device] = [:]
    /// Linked people who may log into this journal: everyone it was ever shared with, so what
    /// they wrote before sharing stopped still merges when an owner device forwards it.
    var writers: Set<UUID> = []
    /// Linked people it is shared with now, and what they read.
    var readers: [UUID: SyncShareScope] = [:]

    /// The devices this journal's changes are sealed to besides `device`: the owner's and those
    /// of the people it is shared with, none of them retired.
    func recipients(besides device: SyncDeviceID) -> [SyncDeviceID] {
        devices.filter { $0.key != device && !$0.value.retired }.map(\.key).sorted()
    }

    /// What `device` reads: everything for the owner's devices, its person's scope for a linked
    /// device, nothing for one that is retired or unknown.
    func scope(of device: SyncDeviceID) -> SyncShareScope? {
        guard let member = devices[device], !member.retired else { return nil }
        return member.person == owner ? .everything : readers[member.person]
    }
}

/// One device's whole sync state for one journal, with no storage or network attached: the
/// clock, the ledger, which batches it has applied from each device, and how many it has sent.
/// Receipt ranges admit out-of-order batches; the ledger resolves per-field versions.
nonisolated struct SyncReplica: Hashable, Codable, Sendable {
    enum ReceiveOutcome: Hashable, Sendable {
        /// Merged. `refused` counts changes the write rule dropped.
        case applied([SyncApplication], refused: Int)
        /// Already applied, or not for this journal.
        case duplicate
        /// Admission is pending or a reading is ahead of this device's clock. Retain the
        /// batch for retry after membership changes or the clock catches up.
        case deferred
        /// Authentication or structural validation failed. Invalid clock readings are
        /// recorded as consumed; an authentication failure leaves the receipt state intact.
        case refused
    }

    let journal: UUID
    private(set) var clock: HybridClock
    private(set) var ledger = SyncLedger()
    private(set) var tracker = SyncSequenceTracker()
    private(set) var sentSequence: UInt64 = 0
    /// Set while this device's sync state is new and its other devices may hold more than its
    /// store: local edits wait until a catch-up with one of them has run, so a restored backup
    /// never goes out as new edits over theirs.
    var awaitingCatchUp = false

    init(journal: UUID, device: SyncDeviceID) {
        self.journal = journal
        clock = HybridClock(device: device)
    }

    /// Everything but the ledger, which is saved a record at a time.
    struct Header: Hashable, Codable, Sendable {
        let journal: UUID
        let clock: HybridClock
        let tracker: SyncSequenceTracker
        let sentSequence: UInt64
        var awaitingCatchUp: Bool?
    }

    var header: Header {
        Header(journal: journal, clock: clock, tracker: tracker, sentSequence: sentSequence, awaitingCatchUp: awaitingCatchUp)
    }

    /// A replica as a save left it.
    init(header: Header, ledger: SyncLedger) {
        journal = header.journal
        clock = header.clock
        tracker = header.tracker
        sentSequence = header.sentSequence
        awaitingCatchUp = header.awaitingCatchUp ?? false
        self.ledger = ledger
    }

    /// This replica as a catch-up with a reader of part of the journal sees it: its ledger holds
    /// only `keys`.
    func restricted(to keys: Set<SyncRecordKey>) -> SyncReplica {
        var copy = self
        copy.ledger = SyncLedger(records: ledger.records.filter { keys.contains($0.key) })
        return copy
    }

    /// Resets the ledger and receipt tracker for a replace-restore while keeping `clock` and
    /// `sentSequence` monotonic so this device's future batches never collide on peers, and marks
    /// the replica as waiting for a catch-up before capturing local edits.
    mutating func resetForReplace() {
        ledger = SyncLedger()
        tracker = SyncSequenceTracker()
        awaitingCatchUp = true
    }

    /// The ledger records changed since the last call, for saving.
    mutating func takeChangedRecords() -> [SyncRecordKey: SyncLedger.Entry] {
        ledger.takeChanged()
    }

    mutating func restoreChanged(_ keys: some Sequence<SyncRecordKey>) {
        ledger.restoreChanged(keys)
    }

    var device: SyncDeviceID {
        clock.device
    }

    /// The local writes in `observed` (see ``SyncLedger/capture(_:membership:clock:now:causes:)``)
    /// as the next numbered batch, or `nil` when there are none.
    mutating func capture(
        _ observed: [SyncRecordKey: [String: SyncValue]?], membership: SyncMembership, now: Int64,
        causes: [SyncRecordKey: SyncCause] = [:],
    ) -> (batch: SyncBatch?, capture: SyncCapture) {
        let capture = ledger.capture(observed, membership: membership, clock: &clock, now: now, causes: causes)
        guard !capture.changes.isEmpty else { return (nil, capture) }
        sentSequence += 1
        return (SyncBatch(journal: journal, device: device, sequence: sentSequence, changes: capture.changes), capture)
    }

    /// `batch`, the one ``capture(_:membership:now:causes:)`` just numbered, as consecutive
    /// batches whose changes each fit ``SyncPayloadBudget``: the first keeps its sequence and the
    /// rest take the next ones, so a receiver's ranges see an ordinary run of batches.
    mutating func split(_ batch: SyncBatch) -> [SyncBatch] {
        let pieces = SyncPayloadBudget.pieces(batch.changes)
        guard pieces.count > 1, batch.sequence == sentSequence else { return [batch] }
        sentSequence += UInt64(pieces.count - 1)
        return pieces.enumerated().map { index, changes in
            SyncBatch(journal: journal, device: device, sequence: batch.sequence + UInt64(index), changes: changes)
        }
    }

    /// Folds a batch whose sender the caller authenticated (the sealed envelope it came in,
    /// ``SyncSealedEnvelope/open(_:with:senderKey:)``) into the portable state machine.
    mutating func merge(_ batch: SyncBatch, membership: SyncMembership, now: Int64) -> ReceiveOutcome {
        guard batch.journal == journal, batch.device != device else { return .duplicate }
        guard batch.sequence > 0 else { return .refused }
        switch tracker.verdict(for: batch) {
        case .duplicate: return .duplicate
        case .unseen: break
        }
        guard let member = membership.devices[batch.device] else { return .deferred }
        guard !member.retired else {
            tracker.markApplied(batch)
            return .refused
        }
        let person = member.person
        // Counters are checked across the whole batch before any reading's drift. Drift depends
        // on this device's wall clock and passes with time; a refusal must be the same on every
        // device, whichever reading each one meets first.
        let stamps = batch.changes.flatMap(\.stamps)
        guard stamps.allSatisfy({ $0.counter < HybridClock.maxCounter && $0.device == batch.device }) else {
            tracker.markApplied(batch)
            return .refused
        }
        var advanced = clock
        do {
            for stamp in stamps {
                try advanced.receive(stamp, now: now)
            }
        } catch {
            return .deferred
        }
        clock = advanced
        tracker.markApplied(batch)
        var applications: [SyncApplication] = []
        var refused = 0
        for change in batch.changes {
            switch ledger.merge(change, by: person, in: membership) {
            case .refused: refused += 1
            case let .applied(application): applications += [application].compactMap(\.self)
            }
        }
        return .applied(applications, refused: refused)
    }

    /// Moves the clock past one change's readings and merges it as `person`'s. `nil` when a
    /// reading is too far ahead to take yet.
    mutating func merge(_ change: SyncChange, by person: UUID, membership: SyncMembership, now: Int64) -> SyncLedger.MergeResult? {
        var advanced = clock
        do {
            for stamp in change.stamps {
                try advanced.receive(stamp, now: now)
            }
        } catch {
            return nil
        }
        clock = advanced
        return ledger.merge(change, by: person, in: membership)
    }

    /// See ``SyncLedger/markUnapplied(_:field:storeValue:mergedValue:target:)``.
    mutating func markUnapplied(
        _ record: SyncRecordKey, field: String, storeValue: SyncValue, mergedValue: SyncValue?, target: SyncRecordKey?,
    ) {
        ledger.markUnapplied(record, field: field, storeValue: storeValue, mergedValue: mergedValue, target: target)
    }

    /// The reference fields to set now that `target` exists in the store.
    mutating func takeWaiting(on target: SyncRecordKey) -> [SyncFieldRef] {
        ledger.takeWaiting(on: target)
    }

    mutating func clearUnapplied(_ ref: SyncFieldRef) {
        ledger.clearUnapplied(ref)
    }
}
