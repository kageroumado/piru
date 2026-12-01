import CryptoKit
import Foundation

/// A batch as it travels: the encoded bytes and the sending device's signature over exactly
/// those bytes. The receiver checks the signature before decoding, so nothing is canonicalized
/// and nothing unsigned is ever parsed into a change.
nonisolated struct SignedSyncBatch: Hashable, Codable, Sendable {
    enum OpenError: Error, Equatable {
        case unknownDevice
        case badSignature
        case wrongDevice
    }

    /// The sending device, outside the payload so its key is found before anything is decoded.
    let device: SyncDeviceID
    let payload: Data
    let signature: Data

    static func seal(_ batch: SyncBatch, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let payload = try encoder.encode(batch)
        return try Self(device: batch.device, payload: payload, signature: key.signature(for: payload))
    }

    /// The batch, once the signature checks out against the signing key of the device it names.
    /// Every clock reading inside must name that device too: a device signs only its own writes.
    func open(signingKeys: (SyncDeviceID) -> Curve25519.Signing.PublicKey?) throws -> SyncBatch {
        guard let key = signingKeys(device) else { throw OpenError.unknownDevice }
        guard key.isValidSignature(signature, for: payload) else { throw OpenError.badSignature }
        let batch = try JSONDecoder().decode(SyncBatch.self, from: payload)
        guard batch.device == device,
              batch.changes.allSatisfy({ $0.stamps.allSatisfy { $0.device == device } })
        else { throw OpenError.wrongDevice }
        return batch
    }
}
