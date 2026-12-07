import CryptoKit
import Foundation

/// How two paired people's devices reach each other to share a journal, with no code: through
/// a relay mailbox only the two paired devices can name, carrying messages sealed with their
/// pairing keys (``ShareEnvelope``, HPKE auth mode), so a message proves it came from the person
/// paired with (relay protocol, "Linked people").
///
/// The mailbox for messages to person R from person S is the Ed25519 key whose seed is
/// `HKDF-SHA256(ikm: X25519(S, R), salt: empty, info: "glass.kagerou.piru.sync.link.mailbox.v1\n" ‖ R)`,
/// so both paired devices derive it, and nobody else can read it.
nonisolated enum SyncPersonLink {
    static let mailboxInfo = Data("glass.kagerou.piru.sync.link.mailbox.v1\n".utf8)
    static let purpose = "glass.kagerou.piru.sync.link.v1"
    static let magic = Data("PIRULINK".utf8)

    /// One of a person's devices as an accept names it: what the sharer admits.
    struct Party: Codable, Hashable, Sendable {
        let device: SyncDeviceID
        let signingKey: Data
        let agreementKey: Data
        let name: String
        let platform: String
    }

    /// Share My Journal: the sharer's journal, its membership record (which already shares with
    /// the recipient) and what the recipient reads.
    struct Invite: Codable, Hashable, Sendable {
        let id: UUID
        let journal: UUID
        let record: SyncMembershipRecord
        let scope: SyncShareScope
    }

    /// The recipient's answer to an invite: their devices, which the sharer admits.
    struct Accept: Codable, Hashable, Sendable {
        let invite: UUID
        let journal: UUID
        let devices: [Party]
    }

    enum Message: Codable, Hashable, Sendable {
        case invite(Invite)
        case accept(Accept)
    }

    private struct Wrapped: Codable {
        let purpose: String
        let message: Message
    }

    enum LinkError: Error, Equatable {
        case malformed
        case wrongSender
        case tooLarge
    }

    /// The key whose mailbox holds messages to `recipient` from the person `identity` is paired
    /// with as `peerKey`, or the other way round: both sides derive the same key.
    static func mailboxKey(
        to recipient: UUID, identity: ShareIdentity, peerKey: Curve25519.KeyAgreement.PublicKey,
    ) throws -> Curve25519.Signing.PrivateKey {
        let secret = try identity.privateKey.sharedSecretFromKeyAgreement(with: peerKey)
        var info = mailboxInfo
        withUnsafeBytes(of: recipient.uuid) { info.append(contentsOf: $0) }
        let seed = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: info, outputByteCount: 32)
        return try seed.withUnsafeBytes { try Curve25519.Signing.PrivateKey(rawRepresentation: Data($0)) }
    }

    /// The relay mailbox id of messages to `recipient`.
    static func mailbox(to recipient: UUID, identity: ShareIdentity, peerKey: Curve25519.KeyAgreement.PublicKey) throws -> String {
        try RelayRequestSigner.mailbox(of: mailboxKey(to: recipient, identity: identity, peerKey: peerKey).publicKey.rawRepresentation)
    }

    /// `message` sealed from `identity` to the paired person, padded to a relay bucket.
    static func seal(
        _ message: Message, from identity: ShareIdentity, to person: UUID, key: Curve25519.KeyAgreement.PublicKey,
    ) throws -> Data {
        let plaintext = try JSONEncoder().encode(Wrapped(purpose: purpose, message: message))
        let envelope = try ShareEnvelope.seal(plaintext, from: identity, to: [(person, key)]).encoded()
        var blob = magic
        var length = UInt32(envelope.count).bigEndian
        withUnsafeBytes(of: &length) { blob.append(contentsOf: $0) }
        blob.append(envelope)
        guard let bucket = SyncSealedEnvelope.bucket(for: blob.count) else { throw LinkError.tooLarge }
        blob.append(Data(count: bucket - blob.count))
        return blob
    }

    /// The message in `blob`, when `identity` can open it and it was sealed by `person` holding
    /// `key`: the paired person's pairing key, never the one the envelope claims.
    static func open(_ blob: Data, with identity: ShareIdentity, from person: UUID, key: Data) throws -> Message {
        let header = magic.count + 4
        guard blob.count >= header, blob.prefix(magic.count) == magic else { throw LinkError.malformed }
        let length = blob.dropFirst(magic.count).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, header + length <= blob.count,
              blob.dropFirst(header + length).allSatisfy({ $0 == 0 })
        else { throw LinkError.malformed }
        let envelope = try ShareEnvelope.decode(Data(blob.dropFirst(header).prefix(length)))
        guard envelope.sender.id == person, envelope.sender.key == key else { throw LinkError.wrongSender }
        let wrapped = try JSONDecoder().decode(Wrapped.self, from: envelope.open(with: identity))
        guard wrapped.purpose == purpose else { throw LinkError.malformed }
        return wrapped.message
    }
}

/// A paired person as linking needs them: who they are and the pairing keys on both sides.
nonisolated struct SyncPairedPeer: Sendable {
    /// Their person id.
    let person: UUID
    /// Their X25519 pairing key, raw.
    let key: Data
    let name: String
    /// This device's identity for the profile they paired with: the owner's.
    let identity: ShareIdentity

    var publicKey: Curve25519.KeyAgreement.PublicKey? {
        try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key)
    }

    /// The mailbox key for messages to this device's person from them.
    func inboxKey() throws -> Curve25519.Signing.PrivateKey? {
        guard let publicKey else { return nil }
        return try SyncPersonLink.mailboxKey(to: identity.personID, identity: identity, peerKey: publicKey)
    }

    /// Their mailbox for messages from this device's person.
    func outboxMailbox() throws -> String? {
        guard let publicKey else { return nil }
        return try SyncPersonLink.mailbox(to: person, identity: identity, peerKey: publicKey)
    }
}
