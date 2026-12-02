import CryptoKit
import Foundation

/// A batch as it travels: the encoded bytes and the sending device's signature over exactly
/// those bytes, under the batch signing context. The receiver checks the signature before
/// decoding, then requires the deterministic wire encoding of that decoded value.
nonisolated struct SignedSyncBatch: Hashable, Codable, Sendable {
    enum OpenError: Error, Equatable {
        case unknownDevice
        case badSignature
        case wrongDevice
    }

    /// What the signature covers ahead of the payload. The device key signs other things too
    /// (the relay's read challenge, an admission), each under its own context, so a signature
    /// given there never opens as a batch.
    private static let signingContext = Data("glass.kagerou.piru.sync.batch.v1\n".utf8)

    /// The sending device, outside the payload so its key is found before anything is decoded.
    let device: SyncDeviceID
    let payload: Data
    let signature: Data

    static func seal(_ batch: SyncBatch, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let payload = try batch.encodedPayload()
        return try Self(device: batch.device, payload: payload, signature: key.signature(for: signingContext + payload))
    }

    /// The batch, once the signature checks out against the signing key of the device it names.
    /// Every clock reading inside must name that device too: a device signs only its own writes.
    func open(signingKeys: (SyncDeviceID) -> Curve25519.Signing.PublicKey?) throws -> VerifiedSyncBatch {
        guard let key = signingKeys(device) else { throw OpenError.unknownDevice }
        guard key.isValidSignature(signature, for: Self.signingContext + payload) else { throw OpenError.badSignature }
        let batch = try SyncBatch.decodePayload(payload)
        guard batch.device == device,
              batch.changes.allSatisfy({ $0.stamps.allSatisfy { $0.device == device } })
        else { throw OpenError.wrongDevice }
        return VerifiedSyncBatch(batch: batch, signingKey: key.rawRepresentation)
    }
}

/// A signature-checked batch and the key that authenticated it. Construction is confined to
/// `SignedSyncBatch.open`; persisted or forwarded payloads pass through verification again.
nonisolated struct VerifiedSyncBatch: Sendable {
    let batch: SyncBatch
    fileprivate let signingKey: Data

    fileprivate func refusal(for replica: SyncReplica, membership: SyncMembership) -> SyncReplica.ReceiveOutcome? {
        guard batch.journal == replica.journal, batch.device != replica.device else { return .duplicate }
        guard let member = membership.devices[batch.device] else { return .deferred }
        guard member.signingKey == signingKey else { return .refused }
        return nil
    }
}

nonisolated extension SyncReplica {
    /// Receives authenticated content under the current membership's signing key.
    mutating func receive(_ verified: VerifiedSyncBatch, membership: SyncMembership, now: Int64) -> ReceiveOutcome {
        if let refusal = verified.refusal(for: self, membership: membership) { return refusal }
        return merge(verified.batch, membership: membership, now: now)
    }
}

nonisolated extension SyncStore {
    /// Checks the sender's current key before capturing local changes or touching the store.
    func receive(
        _ verified: VerifiedSyncBatch, into replica: inout SyncReplica, membership: SyncMembership, now: Int64,
    ) throws -> (outcome: SyncReplica.ReceiveOutcome, outgoing: [SyncBatch]) {
        if let refusal = verified.refusal(for: replica, membership: membership) { return (refusal, []) }
        return try merge(verified.batch, into: &replica, membership: membership, now: now)
    }
}
