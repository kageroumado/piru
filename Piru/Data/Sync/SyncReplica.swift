import Foundation

/// Who takes part in a journal's sync. The journal's owner may change anything from any of their
/// devices. A linked person in ``writers`` may create records and change or delete the ones they
/// created; ``SyncLedger`` applies the rule.
nonisolated struct SyncMembership: Hashable, Codable, Sendable {
    struct Device: Hashable, Codable, Sendable {
        var person: UUID
        /// Ed25519, raw representation.
        var signingKey: Data
        /// X25519, raw representation: what this journal's changes are sealed to.
        var agreementKey: Data
    }

    var owner: UUID
    var devices: [SyncDeviceID: Device] = [:]
    /// Linked people who may log into this journal.
    var writers: Set<UUID> = []
}

/// One device's whole sync state for one journal, with no storage or network attached: the
/// clock, the ledger, which batches it has applied from each device, and how many it has sent.
/// Two replicas that receive the same batches, in any order the per-device numbering allows,
/// end up asking their stores for the same values.
nonisolated struct SyncReplica: Hashable, Codable, Sendable {
    enum ReceiveOutcome: Hashable, Sendable {
        /// Merged. `refused` counts changes the write rule dropped.
        case applied([SyncApplication], refused: Int)
        /// Already applied, or not for this journal.
        case duplicate
        /// Earlier batches from this device are missing; nothing was applied.
        case gap(missingFrom: UInt64)
        /// A reading in the batch is too far ahead of this device's clock; nothing was applied
        /// and the batch should be tried again later.
        case deferred
        /// The batch carries a reading no honest clock makes. It is skipped for good, the same
        /// way on every device.
        case refused
    }

    let journal: UUID
    private(set) var clock: HybridClock
    private(set) var ledger = SyncLedger()
    private(set) var tracker = SyncSequenceTracker()
    private(set) var sentSequence: UInt64 = 0

    init(journal: UUID, device: SyncDeviceID) {
        self.journal = journal
        clock = HybridClock(device: device)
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

    mutating func receive(_ batch: SyncBatch, membership: SyncMembership, now: Int64) -> ReceiveOutcome {
        guard batch.journal == journal, batch.device != device else { return .duplicate }
        switch tracker.verdict(for: batch) {
        case .duplicate: return .duplicate
        case let .gap(missingFrom): return .gap(missingFrom: missingFrom)
        case .next: break
        }
        // Counters are checked across the whole batch before any reading's drift. Drift depends
        // on this device's wall clock and passes with time; a refusal must be the same on every
        // device, whichever reading each one meets first.
        let stamps = batch.changes.flatMap(\.stamps)
        guard stamps.allSatisfy({ $0.counter < HybridClock.maxCounter }) else {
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
        guard let person = membership.devices[batch.device]?.person else {
            return .applied([], refused: batch.changes.count)
        }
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
