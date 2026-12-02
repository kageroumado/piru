import Foundation

/// A field's new value and the clock reading it was written at.
nonisolated struct SyncFieldWrite: Hashable, Codable, Sendable {
    var value: SyncValue
    var stamp: HybridTimestamp

    /// Whether this write beats one made at `otherStamp` with a value of `otherDigest`. A device
    /// can sign two values with one reading; the digest then decides, the same on every device
    /// whatever order the two arrive in.
    func outranks(stamp otherStamp: HybridTimestamp, digest otherDigest: UInt64) -> Bool {
        stamp > otherStamp || (stamp == otherStamp && value.digest > otherDigest)
    }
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
/// recognize repeated deliveries, including ones received out of order.
nonisolated struct SyncBatch: Hashable, Codable, Sendable {
    let journal: UUID
    let device: SyncDeviceID
    let sequence: UInt64
    let changes: [SyncChange]

    enum DecodeError: Error {
        case nonCanonicalPayload
    }

    /// A closed JSON wire profile: sorted keys, exact integer and hex bit-pattern values,
    /// and Foundation's JSON string encoding. Re-encoding must reproduce the signed bytes.
    /// This enforces RFC 7493 section 2.3's unique-member rule at every nesting level,
    /// including escaped aliases of a key, before decoded values reach the engine.
    func encodedPayload() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decodePayload(_ payload: Data) throws -> Self {
        let batch = try JSONDecoder().decode(Self.self, from: payload)
        guard try batch.encodedPayload() == payload else { throw DecodeError.nonCanonicalPayload }
        return batch
    }
}

/// Received sequence ranges per sender. Like TCP SACK blocks (RFC 2018), ranges describe
/// exactly what arrived while allowing holes. A hole can be a batch scoped to another reader;
/// receipt of an independent change proceeds while missing changes travel separately.
nonisolated struct SyncSequenceTracker: Hashable, Codable, Sendable {
    enum Verdict: Equatable {
        case unseen
        case duplicate
    }

    private(set) var applied: [SyncDeviceID: [ClosedRange<UInt64>]] = [:]

    func verdict(for batch: SyncBatch) -> Verdict {
        applied[batch.device, default: []].contains { $0.contains(batch.sequence) } ? .duplicate : .unseen
    }

    mutating func markApplied(_ batch: SyncBatch) {
        let ranges = (applied[batch.device, default: []] + [batch.sequence ... batch.sequence])
            .sorted { $0.lowerBound < $1.lowerBound }
        var compacted: [ClosedRange<UInt64>] = []
        for range in ranges {
            if let last = compacted.last,
               range.lowerBound <= last.upperBound || range.lowerBound - last.upperBound == 1 {
                compacted[compacted.count - 1] = last.lowerBound ... max(last.upperBound, range.upperBound)
            } else {
                compacted.append(range)
            }
        }
        applied[batch.device] = compacted
    }
}
