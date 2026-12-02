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

/// A reconciliation message as it travels, signed the way a batch is under a context of its own.
nonisolated struct SignedSyncReconcile: Hashable, Codable, Sendable {
    private static let signingContext = Data("glass.kagerou.piru.sync.reconcile.v1\n".utf8)

    let device: SyncDeviceID
    let payload: Data
    let signature: Data

    static func seal(_ message: SyncReconcile.Message, device: SyncDeviceID, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let payload = try canonicalEncoder.encode(message)
        return try Self(device: device, payload: payload, signature: key.signature(for: signingContext + payload))
    }

    /// The message, once the signature checks out and the payload is the one encoding of what it
    /// decodes to (the same rule as a batch's), and the message names the signing device.
    func open(key: Curve25519.Signing.PublicKey) -> SyncReconcile.Message? {
        guard key.isValidSignature(signature, for: Self.signingContext + payload),
              let message = try? JSONDecoder().decode(SyncReconcile.Message.self, from: payload),
              (try? Self.canonicalEncoder.encode(message)) == payload,
              message.sender == device
        else { return nil }
        return message
    }

    private static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

nonisolated extension SyncReconcile.Message {
    var sender: SyncDeviceID {
        switch self {
        case let .summary(summary): summary.device
        case let .prints(prints): prints.device
        case let .state(state): state.device
        }
    }
}

/// What travels between devices: a sealed batch or a sealed reconciliation step.
nonisolated enum SyncEnvelope: Codable, Sendable {
    case batch(SignedSyncBatch)
    case reconcile(SignedSyncReconcile)
}

/// Seals with this device's Ed25519 key and opens with the keys the membership lists.
nonisolated struct SignedSyncCodec: SyncEnvelopeCodec {
    let device: SyncDeviceID
    let signingKey: Curve25519.Signing.PrivateKey

    func seal(_ batch: SyncBatch) throws -> Data {
        try JSONEncoder().encode(SyncEnvelope.batch(SignedSyncBatch.seal(batch, with: signingKey)))
    }

    func seal(_ message: SyncReconcile.Message) throws -> Data {
        try JSONEncoder().encode(SyncEnvelope.reconcile(SignedSyncReconcile.seal(message, device: device, with: signingKey)))
    }

    func open(_ envelope: Data, membership: SyncMembership) -> SyncOpened {
        guard let decoded = try? JSONDecoder().decode(SyncEnvelope.self, from: envelope) else { return .refused }
        let keys = { (device: SyncDeviceID) in
            membership.devices[device].flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0.signingKey) }
        }
        let sender = switch decoded {
        case let .batch(signed): signed.device
        case let .reconcile(signed): signed.device
        }
        guard let member = membership.devices[sender] else { return .deferred }
        guard !member.retired else { return .refused }
        switch decoded {
        case let .batch(signed):
            guard let verified = try? signed.open(signingKeys: keys) else { return .refused }
            return .batch(verified.batch)
        case let .reconcile(signed):
            guard let key = keys(signed.device), let message = signed.open(key: key) else { return .refused }
            return .reconcile(message, from: signed.device)
        }
    }
}
