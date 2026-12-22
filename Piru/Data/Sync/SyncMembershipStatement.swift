import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names the newest statements that device held when it signed (`seen`):
/// with everything they saw in turn, that is every statement it held, which is what lets a removal
/// say which of the removed device's statements stand. An admission may
/// instead be signed by the journal's admission key (``SyncAdmissionKey``), which the founding
/// statement and each `rekey` name, and every removal retires.
///
/// The same shape carries the journal's links (``SyncLinksRecord``) under the links context:
/// `share`, `stop`, and linked devices' `admit` and `remove`, ordered by `epoch`, `under` and
/// `prior` with an empty `seen`.
nonisolated struct SyncMembershipStatement: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The journal's first device, signed by itself. A record trusts exactly one: its anchor.
        case found
        case admit
        case remove
        /// A fresh admission key, signed by an active device about itself: Turn On Automatic
        /// Joining, after a removal retired the journal's key.
        case rekey
        /// A device's own statement in its journal's record, signed with its key, changing
        /// nothing: what shows a sharer that the device holds the key it was admitted with.
        case present
        /// In the links record: the journal shared with a linked person (`person`) in a `scope`,
        /// signed by an owner device. Share My Journal.
        case share
        /// In the links record: sharing with `person` stopped, signed by an owner device.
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
    /// `stop`, and a linked device's `remove`).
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
    /// On a `share`: the anchor of the person's own journal record whose devices the share's
    /// signer admits (``SyncLinkedFollow``).
    var follows: String?
    /// On a `share` or `stop`: one more than the highest epoch of the person's shares and stops
    /// its signer held. The latest are those of the highest epoch.
    var epoch: Int64?
    /// On a linked device's `admit` or `remove`: the `share` it is signed under, whose signer is
    /// the person's steward.
    var under: String?
    /// On a links statement: the signer's previous links statement about the same person.
    var prior: String?
    /// On a membership removal of an owner device: the removed device's shares and stops that the
    /// remover's links record kept. Those count once it is out, when every standing removal of it
    /// names them; nothing else it signed in the links record does.
    var links: [String]?
    /// The signer's wall clock in milliseconds. Shown as the added date; never ordered by.
    let at: Int64
    /// The frontier of what the signer's record held when it signed, sorted: the ids of the
    /// statements no other statement it held had seen. The statement's past is these and,
    /// transitively, everything they saw. Empty on a links statement.
    let seen: [String]

    /// A field a statement sets or leaves out, beside the ones every statement carries (`kind`,
    /// `journal`, `device`, `signer`, `at` and `seen`).
    enum Field: Sendable {
        case person
        case signingKey
        case agreementKey
        case name
        case platform
        case admissionKey
        case admissionAgreementKey
        case scope
        case follows
        case epoch
        case under
        case prior
        case links
    }

    /// The optional fields the statement sets.
    var fields: Set<Field> {
        let all: [(field: Field, isSet: Bool)] = [
            (.person, person != nil), (.signingKey, signingKey != nil), (.agreementKey, agreementKey != nil),
            (.name, name != nil), (.platform, platform != nil), (.admissionKey, admissionKey != nil),
            (.admissionAgreementKey, admissionAgreementKey != nil), (.scope, scope != nil), (.follows, follows != nil),
            (.epoch, epoch != nil), (.under, under != nil), (.prior, prior != nil), (.links, links != nil),
        ]
        var fields: Set<Field> = []
        for entry in all where entry.isSet {
            fields.insert(entry.field)
        }
        return fields
    }

    /// The optional fields a statement of `kind` may set in the record whose statements are
    /// signed under `context` (``SignedSyncMembershipStatement/linksContext`` for the links
    /// record, any other for the membership record), as the relay protocol lists them for each
    /// kind. A field outside them only adds bytes, so a statement that sets one is malformed.
    static func fields(of kind: Kind, context: Data) -> Set<Field> {
        if context == SignedSyncMembershipStatement.linksContext {
            return switch kind {
            case .share: [.person, .scope, .follows, .epoch, .prior]
            case .stop: [.person, .epoch, .prior]
            case .admit: [.person, .signingKey, .agreementKey, .name, .platform, .under, .prior]
            case .remove: [.person, .under, .prior]
            case .found, .rekey, .present: []
            }
        }
        return switch kind {
        case .found: [.person, .signingKey, .agreementKey, .name, .platform, .admissionKey, .admissionAgreementKey]
        case .admit: [.person, .signingKey, .agreementKey, .name, .platform]
        case .remove: [.links]
        case .rekey: [.admissionKey, .admissionAgreementKey]
        case .present, .share, .stop: []
        }
    }
}

/// A statement as it travels and is stored: the canonical encoding and the signer's signature
/// over the membership context (or the links context) and those bytes.
nonisolated struct SignedSyncMembershipStatement: Hashable, Codable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.membership.v1\n".utf8)
    /// What links statements (``SyncLinksRecord``) are signed under, so neither record takes the
    /// other's statements.
    static let linksContext = Data("glass.kagerou.piru.sync.links.v1\n".utf8)

    let payload: Data
    let signature: Data

    /// The statement's name in `seen` lists: base64url SHA-256 of the payload.
    var id: String {
        Data(SHA256.hash(data: payload)).base64URLEncoded
    }

    static func sign(
        _ statement: SyncMembershipStatement, with key: Curve25519.Signing.PrivateKey, context: Data = signingContext,
    ) throws -> Self {
        let payload = try canonicalEncoder.encode(statement)
        return try Self(payload: payload, signature: key.signature(for: context + payload))
    }

    /// The statement, when the payload is the one encoding of what it decodes to. The signature is
    /// checked by ``isSigned(by:context:)`` once the signer's key is known from the record.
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

    /// Whether `statement`, which this payload decodes to, keeps the statement limits of the
    /// record whose statements are signed under `context`: it sets only the fields its kind
    /// carries there (``SyncMembershipStatement/fields(of:context:)``, so `links` only on a
    /// membership removal), its name and platform within ``SyncMembershipRecord/maxNameBytes``
    /// and ``SyncMembershipRecord/maxPlatformBytes``, at most
    /// ``SyncMembershipRecord/maxSeenCount`` `seen` ids and as many `links` ids, each within
    /// ``SyncMembershipRecord/maxSeenIDBytes``, and the payload beside those ids within
    /// ``SyncMembershipRecord/maxStatementBytes``.
    func keepsLimits(_ statement: SyncMembershipStatement, context: Data = signingContext) -> Bool {
        typealias Record = SyncMembershipRecord
        guard statement.fields.isSubset(of: SyncMembershipStatement.fields(of: statement.kind, context: context)),
              (statement.name?.utf8.count ?? 0) <= Record.maxNameBytes,
              (statement.platform?.utf8.count ?? 0) <= Record.maxPlatformBytes,
              statement.seen.count <= Record.maxSeenCount,
              (statement.links?.count ?? 0) <= Record.maxSeenCount,
              signature.count == 64
        else { return false }
        var idBytes = 0
        for id in statement.seen + (statement.links ?? []) {
            guard id.utf8.count <= Record.maxSeenIDBytes else { return false }
            // The id, its quotes and its comma.
            idBytes += id.utf8.count + 3
        }
        return payload.count - idBytes <= Record.maxStatementBytes
    }

    func isSigned(by key: Data, context: Data = signingContext) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { return false }
        return key.isValidSignature(signature, for: context + payload)
    }

    static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
