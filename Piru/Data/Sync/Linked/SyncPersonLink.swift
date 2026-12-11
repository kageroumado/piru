import CryptoKit
import Foundation

/// How two paired people's devices reach each other to share a journal, with no code: through
/// a relay mailbox only the two paired devices can name, carrying messages sealed with their
/// pairing keys (``ShareEnvelope``, HPKE auth mode), so a message proves it came from the person
/// paired with (relay protocol, "Linked people"), and an accept also from which of their devices.
///
/// The mailbox for messages to person R from person S is the Ed25519 key whose seed is
/// `HKDF-SHA256(ikm: X25519(S, R), salt: empty, info: "glass.kagerou.piru.sync.link.mailbox.v1\n" ‖ R)`,
/// so both paired devices derive it, and nobody else can read it.
nonisolated enum SyncPersonLink {
    static let mailboxInfo = Data("glass.kagerou.piru.sync.link.mailbox.v1\n".utf8)
    static let helloMailboxInfo = Data("glass.kagerou.piru.sync.hello.mailbox.v1\n".utf8)
    static let purpose = "glass.kagerou.piru.sync.link.v1"
    static let magic = Data("PIRULINK".utf8)

    /// Share My Journal: the sharer's journal, its membership record, the part of its links record
    /// about the recipient (which already shares with them), the share it was sent under, and what
    /// the recipient reads.
    struct Invite: Codable, Hashable, Sendable {
        let id: UUID
        let journal: UUID
        let record: SyncMembershipRecord
        let links: SyncLinksRecord
        /// The id of the share it was sent under, which the accept answers.
        let share: String
        let scope: SyncShareScope
    }

    /// The recipient's answer to an invite: their own journal's membership record, whose devices
    /// the sharer admits and follows from then on (``SyncLinkedFollow``), signed by the answering
    /// device, which that record holds active. It comes from the person paired with, so its
    /// anchor is theirs.
    struct Accept: Codable, Hashable, Sendable {
        static let signingContext = Data("glass.kagerou.piru.sync.accept.v1\n".utf8)

        let invite: UUID
        let journal: UUID
        /// The id of the share the invite was sent under: the accept counts only while it is in
        /// force.
        let share: String
        let record: SyncMembershipRecord
        /// The answering device.
        let device: SyncDeviceID
        /// Its Ed25519 signature over ``signingContext``, the invite id, the sharer's journal,
        /// the share's id, a newline and the record's anchor.
        let signature: Data

        fileprivate static func signed(invite: UUID, journal: UUID, share: String, anchor: String) -> Data {
            var data = signingContext
            withUnsafeBytes(of: invite.uuid) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: journal.uuid) { data.append(contentsOf: $0) }
            data.append(Data(share.utf8))
            data.append(Data("\n".utf8))
            data.append(Data(anchor.utf8))
            return data
        }

        /// Whether the answering device is an active device of the record's owner there, and
        /// signed this answer with the key the record holds for it.
        var isSigned: Bool {
            guard let resolved = try? record.resolve(), let member = resolved.members[device], !member.removed,
                  member.person == resolved.owner,
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: member.signingKey)
            else { return false }
            return key.isValidSignature(signature, for: Self.signed(invite: invite, journal: journal, share: share, anchor: record.anchor))
        }
    }

    /// A device's word, sealed to the owner's rotated pairing key in its mailbox, that it took
    /// that key (``SyncPairingRotation``): the owner's devices stop using the keys it replaced
    /// with the sender. A build that predates it fails to decode the message and drops it.
    struct Holds: Codable, Hashable, Sendable {
        /// The owner's X25519 public key the sender now holds, raw.
        let key: Data
    }

    /// What one paired person's device sends the other's. A build that reads none of a kind fails
    /// to decode the message, and drops it as it drops any that does not open.
    enum Message: Codable, Hashable, Sendable {
        case invite(Invite)
        case accept(Accept)
        case holds(Holds)
        /// The sender's profile card (``SyncPersonCard``).
        case card(SyncPersonCard)
        /// The sender took the recipient's invite and holds their key: who the sender is, as an
        /// invite of theirs would say it. It goes to the hello mailbox the invite named
        /// (``helloMailbox(of:)``) and carries no photo.
        case hello(SyncPersonCard)
    }

    /// A hello as it opened: the person who sealed it, the pairing key it proves they hold, and
    /// the card they go by.
    struct Hello: Hashable, Sendable {
        let person: UUID
        let key: Data
        let card: SyncPersonCard
    }

    private struct Wrapped: Codable {
        let purpose: String
        let message: Message
    }

    enum LinkError: Error, Equatable {
        case malformed
        case wrongSender
        case tooLarge
        /// This device's server address is lost, so no mailbox can be named.
        case noServer
    }

    /// What a mailbox key's derivation ends with on `server`: nothing on Piru's, and a line
    /// feed and the server's address on any other. A person's hello and pairing mailboxes so
    /// have different ids on every server, and two servers' operators cannot match one person
    /// by them.
    static func serverInfo(_ server: SyncServerChoice) -> Data {
        switch server {
        case .piru: Data()
        case let .own(host): Data("\n\(host.name)".utf8)
        }
    }

    /// The key whose mailbox holds messages to `recipient` from the person `identity` is paired
    /// with as `peerKey`, or the other way round: both sides derive the same key, on the server
    /// both use.
    static func mailboxKey(
        to recipient: UUID, identity: ShareIdentity, peerKey: Curve25519.KeyAgreement.PublicKey,
        on server: SyncServerChoice? = SyncServerChoice.inUse,
    ) throws -> Curve25519.Signing.PrivateKey {
        guard let server else { throw LinkError.noServer }
        let secret = try identity.privateKey.sharedSecretFromKeyAgreement(with: peerKey)
        var info = mailboxInfo
        withUnsafeBytes(of: recipient.uuid) { info.append(contentsOf: $0) }
        info.append(serverInfo(server))
        let seed = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: info, outputByteCount: 32)
        return try seed.withUnsafeBytes { try Curve25519.Signing.PrivateKey(rawRepresentation: Data($0)) }
    }

    /// The relay mailbox id of messages to `recipient`.
    static func mailbox(to recipient: UUID, identity: ShareIdentity, peerKey: Curve25519.KeyAgreement.PublicKey) throws -> String {
        try RelayRequestSigner.mailbox(of: mailboxKey(to: recipient, identity: identity, peerKey: peerKey).publicKey.rawRepresentation)
    }

    /// The key whose mailbox holds hellos to `identity`: an Ed25519 key whose seed is
    /// `HKDF-SHA256(ikm: the identity's X25519 private key, salt: empty,
    /// info: "glass.kagerou.piru.sync.hello.mailbox.v1\n" ‖ person id)`. Only the identity's
    /// holder derives it, so only they read the mailbox; its id travels in their invite
    /// (``PairingCode/hello``), and anyone holding the invite can send there.
    static func helloKey(
        of identity: ShareIdentity, on server: SyncServerChoice? = SyncServerChoice.inUse,
    ) throws -> Curve25519.Signing.PrivateKey {
        guard let server else { throw LinkError.noServer }
        var info = helloMailboxInfo
        withUnsafeBytes(of: identity.personID.uuid) { info.append(contentsOf: $0) }
        info.append(serverInfo(server))
        let seed = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: identity.privateKey.rawRepresentation), info: info, outputByteCount: 32,
        )
        return try seed.withUnsafeBytes { try Curve25519.Signing.PrivateKey(rawRepresentation: Data($0)) }
    }

    /// The relay mailbox id of hellos to `identity`.
    static func helloMailbox(of identity: ShareIdentity) throws -> String {
        try RelayRequestSigner.mailbox(of: helloKey(of: identity).publicKey.rawRepresentation)
    }

    /// The hello in `blob`, when `identity` can open it: sealed by whoever holds the key the
    /// envelope names, which the seal proves. Any other message throws, since a hello mailbox
    /// takes nothing else.
    static func openHello(_ blob: Data, with identity: ShareIdentity) throws -> Hello {
        let envelope = try envelope(in: blob)
        guard envelope.sender.id != identity.personID, envelope.senderKey != nil else { throw LinkError.wrongSender }
        guard case let .hello(card) = try message(in: envelope, with: identity) else { throw LinkError.malformed }
        return Hello(person: envelope.sender.id, key: envelope.sender.key, card: card)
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
        let envelope = try envelope(in: blob)
        guard envelope.sender.id == person, envelope.sender.key == key else { throw LinkError.wrongSender }
        return try message(in: envelope, with: identity)
    }

    /// The envelope a blob frames: the magic, a length, the envelope, then zero padding.
    private static func envelope(in blob: Data) throws -> ShareEnvelope {
        let header = magic.count + 4
        guard blob.count >= header, blob.prefix(magic.count) == magic else { throw LinkError.malformed }
        let length = blob.dropFirst(magic.count).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, header + length <= blob.count,
              blob.dropFirst(header + length).allSatisfy({ $0 == 0 })
        else { throw LinkError.malformed }
        return try ShareEnvelope.decode(Data(blob.dropFirst(header).prefix(length)))
    }

    private static func message(in envelope: ShareEnvelope, with identity: ShareIdentity) throws -> Message {
        let wrapped = try JSONDecoder().decode(Wrapped.self, from: envelope.open(with: identity))
        guard wrapped.purpose == purpose else { throw LinkError.malformed }
        return wrapped.message
    }
}

nonisolated extension SyncPersonLink.Accept {
    /// The answer to `invite`, sent under `share`, from `identity`, a device `record` holds active.
    init(invite: UUID, journal: UUID, share: String, record: SyncMembershipRecord, identity: SyncIdentity) throws {
        try self.init(
            invite: invite, journal: journal, share: share, record: record, device: identity.device,
            signature: identity.signingKey.signature(for: Self.signed(invite: invite, journal: journal, share: share, anchor: record.anchor)),
        )
    }
}

/// A paired person as linking needs them: who they are and the pairing keys on both sides.
nonisolated struct SyncPairedPeer: Sendable {
    /// Their person id.
    let person: UUID
    /// Their X25519 pairing key, raw.
    let key: Data
    let name: String
    /// This device's identity for the profile they paired with: the owner's, with its current key.
    let identity: ShareIdentity
    /// The keys the identity was rotated out of that they may still hold, oldest first: empty once
    /// they acknowledged the current one (``SyncPairingAcknowledgments``). The owner's devices read
    /// and send under each of these as well until then.
    var earlier: [ShareIdentity] = []

    /// Every identity the owner's devices use with them: the current one, then the earlier ones.
    var identities: [ShareIdentity] {
        [identity] + earlier
    }

    /// The same person reached under `identity` alone.
    func through(_ identity: ShareIdentity) -> Self {
        SyncPairedPeer(person: person, key: key, name: name, identity: identity)
    }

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
