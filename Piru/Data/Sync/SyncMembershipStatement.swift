import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names the newest statements that device held when it signed (`seen`):
/// with everything they saw in turn, that is every statement it held, which is what lets a removal
/// say which of the removed device's statements stand. An admission may
/// instead be signed by the journal's admission key (``SyncAdmissionKey``), which the founding
/// statement and each `rekey` name, and every removal retires.
nonisolated struct SyncMembershipStatement: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The journal's first device, signed by itself. A record trusts exactly one: its anchor.
        case found
        case admit
        case remove
        /// A fresh admission key, signed by an active device about itself: Turn On Automatic
        /// Joining, after a removal retired the journal's key.
        case rekey
        /// The journal shared with a linked person (`person`) in a `scope`, signed by an owner
        /// device: Share My Journal (rule 7).
        case share
        /// Sharing with `person` stopped, signed by an owner device: Stop Sharing (rule 7).
        case stop
    }

    let kind: Kind
    let journal: UUID
    /// The device the statement is about.
    let device: SyncDeviceID
    /// The signing device. For `found` it is `device` itself; for an admission signed by an
    /// admission key it is that key's ``SyncDeviceID/admission(_:)`` id.
    let signer: SyncDeviceID
    /// The person the device belongs to (`found`, `admit`), or the person shared with (`share`,
    /// `stop`).
    var person: UUID?
    /// Ed25519, raw representation (`found`, `admit`).
    var signingKey: Data?
    /// X25519, raw representation (`found`, `admit`).
    var agreementKey: Data?
    /// The device's own name for itself, as its owner sees it in the device list.
    var name: String?
    /// `iOS`, `macOS`, `Android`, …: what the device list shows beside the name.
    var platform: String?
    /// The admission key that `found` or `rekey` makes current: Ed25519, raw
    /// representation.
    var admissionKey: Data?
    /// X25519 beside ``admissionKey``, raw representation: what a device joining with the key
    /// seals its admission from.
    var admissionAgreementKey: Data?
    /// What a `share` lets the person read: ``SyncShareScope``'s raw value.
    var scope: String?
    /// On an owner device's admission of a linked person's device: the anchor of that person's
    /// own journal record, the record the admission follows (rule 7).
    var follows: String?
    /// On a follower's admission or removal of a linked person's device: the copy of their own
    /// record it was decided from, as how many statements there each active device of theirs and
    /// each current admission key had signed, by signer id (rule 7).
    var basis: [String: Int]?
    /// The signer's wall clock in milliseconds. Shown as the added date; never ordered by.
    let at: Int64
    /// The frontier of what the signer's record held when it signed, sorted: the ids of the
    /// statements no other statement it held had seen. The statement's past is these and,
    /// transitively, everything they saw.
    let seen: [String]
}

/// A statement as it travels and is stored: the canonical encoding and the signer's signature
/// over the membership context and those bytes.
nonisolated struct SignedSyncMembershipStatement: Hashable, Codable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.membership.v1\n".utf8)

    let payload: Data
    let signature: Data

    /// The statement's name in `seen` lists: base64url SHA-256 of the payload.
    var id: String {
        Data(SHA256.hash(data: payload)).base64URLEncoded
    }

    static func sign(_ statement: SyncMembershipStatement, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let payload = try canonicalEncoder.encode(statement)
        return try Self(payload: payload, signature: key.signature(for: signingContext + payload))
    }

    /// The statement, when the payload is the one encoding of what it decodes to. The signature is
    /// checked by ``isSigned(by:)`` once the signer's key is known from the record.
    var statement: SyncMembershipStatement? {
        guard let statement = try? JSONDecoder().decode(SyncMembershipStatement.self, from: payload),
              (try? Self.canonicalEncoder.encode(statement)) == payload
        else { return nil }
        return statement
    }

    /// What the statement counts for against ``SyncMembershipRecord/maxRecordBytes``.
    var size: Int {
        payload.count + signature.count
    }

    /// Whether `statement`, which this payload decodes to, keeps the statement limits: its name
    /// and platform within ``SyncMembershipRecord/maxNameBytes`` and
    /// ``SyncMembershipRecord/maxPlatformBytes``, at most ``SyncMembershipRecord/maxSeenCount``
    /// `seen` ids, each within ``SyncMembershipRecord/maxSeenIDBytes``, at most
    /// ``SyncMembershipRecord/maxBasisHeads`` `basis` entries, and the payload beside its `seen`
    /// ids within ``SyncMembershipRecord/maxStatementBytes``.
    func keepsLimits(_ statement: SyncMembershipStatement) -> Bool {
        typealias Record = SyncMembershipRecord
        guard (statement.name?.utf8.count ?? 0) <= Record.maxNameBytes,
              (statement.platform?.utf8.count ?? 0) <= Record.maxPlatformBytes,
              statement.seen.count <= Record.maxSeenCount,
              (statement.basis?.count ?? 0) <= Record.maxBasisHeads,
              signature.count == 64
        else { return false }
        var seenBytes = 0
        for id in statement.seen {
            guard id.utf8.count <= Record.maxSeenIDBytes else { return false }
            // The id, its quotes and its comma.
            seenBytes += id.utf8.count + 3
        }
        return payload.count - seenBytes <= Record.maxStatementBytes
    }

    func isSigned(by key: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { return false }
        return key.isValidSignature(signature, for: Self.signingContext + payload)
    }

    static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
