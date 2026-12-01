import Foundation

/// A field's new value and the clock reading it was written at.
nonisolated struct SyncFieldWrite: Hashable, Codable, Sendable {
    var value: SyncValue
    var stamp: HybridTimestamp
}

/// What one device did to one record: the fields it wrote, and whether it created or deleted
/// the record. A creation carries every field the record has.
nonisolated struct SyncChange: Hashable, Codable, Sendable {
    let record: SyncRecordKey
    var fields: [String: SyncFieldWrite] = [:]
    /// Set on the change that made the record. Its device's person is the record's author, which
    /// decides who else may edit it (``SyncLedger``).
    var created: HybridTimestamp?
    /// Set when the record was deleted. A deletion is final: record ids are never reused, so no
    /// later write brings a deleted record back.
    var deleted: HybridTimestamp?

    /// The device that made this change.
    var device: SyncDeviceID? {
        deleted?.device ?? created?.device ?? fields.values.first?.stamp.device
    }

    /// Every clock reading in the change, for moving the receiving clock past them.
    var stamps: [HybridTimestamp] {
        fields.values.map(\.stamp) + [created, deleted].compactMap(\.self)
    }
}

/// The changes one device sends in one message, numbered per device from 1 so a receiver can
/// tell a missing message from a repeated one.
nonisolated struct SyncBatch: Hashable, Codable, Sendable {
    let journal: UUID
    let device: SyncDeviceID
    let sequence: UInt64
    let changes: [SyncChange]
}

/// The last batch applied from each device, so batches apply once each and in order.
nonisolated struct SyncSequenceTracker: Hashable, Codable, Sendable {
    enum Verdict: Equatable {
        /// The batch that follows the last one applied.
        case next
        /// Already applied.
        case duplicate
        /// One or more batches before this one have not arrived: ask the device to send from
        /// `missingFrom`.
        case gap(missingFrom: UInt64)
    }

    private(set) var applied: [SyncDeviceID: UInt64] = [:]

    func verdict(for batch: SyncBatch) -> Verdict {
        let last = applied[batch.device, default: 0]
        if batch.sequence <= last { return .duplicate }
        if batch.sequence == last + 1 { return .next }
        return .gap(missingFrom: last + 1)
    }

    mutating func markApplied(_ batch: SyncBatch) {
        applied[batch.device] = max(applied[batch.device, default: 0], batch.sequence)
    }
}
