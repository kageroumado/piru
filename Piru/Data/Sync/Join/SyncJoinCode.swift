import CryptoKit
import Foundation

/// The code the device that has the journal shows to a new device: a number from 0 to 99 and three
/// words from ``SyncJoinWords``, `4 orange tiger lemon`. It only finds the rendezvous slot; what
/// authenticates the exchange is the three check words both devices show afterwards, or for a
/// scanned code the secret its QR code holds beside it (``SyncJoinInvite``).
nonisolated struct SyncJoinCode: Hashable, Sendable, CustomStringConvertible {
    /// A slot lives this long from its first message.
    static let lifetime: Duration = .seconds(600)
    static let urlHost = "sync-join"

    let number: Int
    /// Positions in ``SyncJoinWords/all``.
    let words: [Int]

    init?(number: Int, words: [Int]) {
        guard (0 ... 99).contains(number), words.count == 3,
              words.allSatisfy({ (0 ..< SyncJoinWords.all.count).contains($0) })
        else { return nil }
        self.number = number
        self.words = words
    }

    /// A fresh code from the system's secure random source.
    static func random() -> Self {
        var generator = SystemRandomNumberGenerator()
        return random(using: &generator)
    }

    static func random(using generator: inout some RandomNumberGenerator) -> Self {
        let words = (0 ..< 3).map { _ in Int.random(in: 0 ..< SyncJoinWords.all.count, using: &generator) }
        // Both ranges are in bounds, so this never fails.
        return Self(number: Int.random(in: 0 ... 99, using: &generator), words: words)!
    }

    /// The code as typed or scanned: case, extra spaces and hyphens do not matter, and a
    /// `piru://sync-join?code=…` link or its query value is taken too.
    init?(parsing input: String) {
        var text = input
        if let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == DeepLink.scheme {
            guard url.host?.lowercased() == Self.urlHost, let value = Self.codeValue(in: url) else { return nil }
            text = value
        }
        let tokens = text.lowercased()
            .split { $0.isWhitespace || $0 == "-" || $0 == "_" || $0 == "," || $0 == "." }
            .map(String.init)
        guard tokens.count == 4, tokens[0].count <= 2, tokens[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(tokens[0])
        else { return nil }
        let words = tokens.dropFirst().compactMap(SyncJoinWords.number(of:))
        self.init(number: number, words: Array(words))
    }

    /// The link's first `code` value, percent-decoded and nothing else. A `+` stays a `+`, which
    /// no code contains, so `+4 …` is refused on every platform. Form decoding, which reads `+` as
    /// a space, would turn it into a valid code.
    private static func codeValue(in url: URL) -> String? {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else { return nil }
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "code" else { continue }
            return String(parts[1]).removingPercentEncoding
        }
        return nil
    }

    /// The canonical spelling, which the slot is derived from: `4 orange tiger lemon`.
    var text: String {
        ([String(number)] + words.map { SyncJoinWords.all[$0] }).joined(separator: " ")
    }

    var description: String {
        text
    }

    /// `base64url(SHA-256("glass.kagerou.piru.sync.join.slot.v1\n" + code))`, 43 characters.
    var slot: String {
        Data(SHA256.hash(data: Data("glass.kagerou.piru.sync.join.slot.v1\n".utf8) + Data(text.utf8))).base64URLEncoded
    }

    /// `piru://sync-join?code=4%20amber%20otter%20fig`: what the QR code holds.
    var url: URL {
        var components = URLComponents()
        components.scheme = DeepLink.scheme
        components.host = Self.urlHost
        components.queryItems = [URLQueryItem(name: "code", value: text)]
        // Every part is plain ASCII, so the URL always forms.
        return components.url!
    }
}

/// One side of a join, as the other side learns it from the slot.
nonisolated struct SyncJoinParty: Hashable, Codable, Sendable {
    let device: SyncDeviceID
    /// Ed25519, raw representation.
    let signingKey: Data
    /// X25519, raw representation.
    let agreementKey: Data
    let name: String
    let platform: String

    init(device: SyncDeviceID, signingKey: Data, agreementKey: Data, name: String, platform: String) {
        self.device = device
        self.signingKey = signingKey
        self.agreementKey = agreementKey
        self.name = name
        self.platform = platform
    }

    static let maxPlatformLength = 32

    init(_ identity: SyncIdentity, name: String, platform: String) {
        let cleaned = PairingCode.cleanName(name)
        self.init(
            device: identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation,
            name: cleaned.isEmpty ? "Device" : cleaned, platform: String(platform.prefix(Self.maxPlatformLength)),
        )
    }

    /// Whether a decoded value is one ``init(_:name:platform:)`` makes: two keys, a name as
    /// ``PairingCode/cleanName(_:)`` leaves it, and a platform no longer than it is cut to. The
    /// screens show the name as it came, so a name with direction overrides or line breaks is
    /// no party.
    var isWellFormed: Bool {
        hasValidKeys && !name.isEmpty && name == PairingCode.cleanName(name)
            && platform.count <= Self.maxPlatformLength
    }

    /// The relay mailbox this party posts from: `base64url(SHA-256(signing key))`.
    var mailbox: String {
        Self.mailbox(signingKey: signingKey)
    }

    static func mailbox(signingKey: Data) -> String {
        RelayRequestSigner.mailbox(of: signingKey)
    }

    var hasValidKeys: Bool {
        (try? Curve25519.Signing.PublicKey(rawRepresentation: signingKey)) != nil
            && (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: agreementKey)) != nil
    }

    /// Every field, each length-prefixed (u64 big-endian) in a fixed order: device id (16 bytes),
    /// signing key, agreement key, name (UTF-8), platform (UTF-8). The commit and the transcript
    /// hash these bytes, so a name or device id rewritten on the way changes both.
    var canonicalBytes: Data {
        var bytes = Data()
        bytes.appendLengthPrefixed(device.bytes)
        bytes.appendLengthPrefixed(signingKey)
        bytes.appendLengthPrefixed(agreementKey)
        bytes.appendLengthPrefixed(Data(name.utf8))
        bytes.appendLengthPrefixed(Data(platform.utf8))
        return bytes
    }
}

/// The owner profile's sharing identity as a pairing code carries it (``PairingCode``), sent
/// with a side's holdings: who the other side pairs with when the two journals turn out to be two
/// people's, and the join becomes a share between them (``SyncJoinMessage/shareInstead(_:)``).
nonisolated struct SyncJoinSharing: Hashable, Codable, Sendable {
    let personID: UUID
    /// Their X25519 public key, raw.
    let publicKey: Data
    let name: String
    /// The avatar's emoji or monogram letters.
    let avatar: String
    /// Whether ``avatar`` is an emoji.
    let emoji: Bool

    static let maxAvatarBytes = 64

    init(_ code: PairingCode) {
        personID = code.personID
        publicKey = code.publicKey
        name = PairingCode.cleanName(code.name)
        var text = code.avatar.text
        while text.utf8.count > Self.maxAvatarBytes {
            text.removeLast()
        }
        avatar = text
        emoji = code.avatar.kind == .emoji
    }

    /// Whether a decoded value is one ``init(_:)`` makes of a code that pairs.
    var isWellFormed: Bool {
        publicKey.count == 32 && !name.isEmpty && name == PairingCode.cleanName(name)
            && avatar.utf8.count <= Self.maxAvatarBytes
    }

    /// The code a scan of their pairing QR would give. `nil` for a key that is no X25519 key or
    /// an id no pairing code may carry.
    var pairingCode: PairingCode? {
        guard isWellFormed, personID != PiruProfile.legacyOwnerID,
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)) != nil
        else { return nil }
        let letters: ProfileAvatar = avatar.isEmpty ? .monogram(for: name) : .monogram(text: avatar)
        let shown = (emoji ? ProfileAvatar.emoji(avatar) : nil) ?? letters
        return PairingCode(personID: personID, publicKey: publicKey, name: name, avatar: shown)
    }

    /// Every field length-prefixed in a fixed order: person id (16 bytes), public key, name and
    /// avatar (UTF-8), then one byte for ``emoji``.
    var canonicalBytes: Data {
        var bytes = Data()
        bytes.appendLengthPrefixed(withUnsafeBytes(of: personID.uuid) { Data($0) })
        bytes.appendLengthPrefixed(publicKey)
        bytes.appendLengthPrefixed(Data(name.utf8))
        bytes.appendLengthPrefixed(Data(avatar.utf8))
        bytes.appendLengthPrefixed(Data([emoji ? 1 : 0]))
        return bytes
    }
}

/// What one side of a join holds, for the question both devices ask before two journals become
/// one: whose journal it is and how much is in it.
nonisolated struct SyncJoinHoldings: Hashable, Codable, Sendable {
    /// The owner profile's name, or empty while the owner has not named themselves.
    let owner: String
    /// Dose entries.
    let entries: Int
    let sessions: Int
    /// Daily medications.
    let medications: Int
    /// Whether the store holds any record a join merges (``SyncJoinLocalData/hasRecords(in:)``):
    /// stock, routines or custom substances count with no entry logged.
    let hasRecords: Bool
    /// The owner profile's sharing identity, for a join that ends as a share between two
    /// people. `nil` from a device that could not read its own.
    let sharing: SyncJoinSharing?

    static let maxCount = 100_000_000
    private static let nonceContext = Data("glass.kagerou.piru.sync.join.holdings.v1\n".utf8)
    private static let commitContext = Data("glass.kagerou.piru.sync.join.holdings.commit.v1\n".utf8)

    init(
        owner: String, entries: Int, sessions: Int, medications: Int, hasRecords: Bool, sharing: SyncJoinSharing? = nil,
    ) {
        self.owner = PairingCode.cleanName(owner)
        self.entries = min(max(0, entries), Self.maxCount)
        self.sessions = min(max(0, sessions), Self.maxCount)
        self.medications = min(max(0, medications), Self.maxCount)
        self.hasRecords = hasRecords
        self.sharing = sharing
    }

    /// Whether a decoded value is one a device sends: an owner name as
    /// ``PairingCode/cleanName(_:)`` leaves it, counts in range, and entries only in a store
    /// that says it holds records. A side that counted entries and claimed none would skip the
    /// merge question on the other device.
    var isWellFormed: Bool {
        let counts = [entries, sessions, medications]
        return owner == PairingCode.cleanName(owner)
            && counts.allSatisfy { (0 ... Self.maxCount).contains($0) }
            && (hasRecords || counts.allSatisfy { $0 == 0 })
            && sharing?.isWellFormed != false
    }

    /// Every field, each length-prefixed in a fixed order: owner (UTF-8), then entries, sessions
    /// and medications as u64 big-endian, then one byte for ``hasRecords``, then the sharing
    /// identity's ``SyncJoinSharing/canonicalBytes`` when there is one. The nonce and the commit
    /// hash these bytes, so the transcript fixes the identity with the counts.
    var canonicalBytes: Data {
        var bytes = Data()
        bytes.appendLengthPrefixed(Data(owner.utf8))
        for count in [entries, sessions, medications] {
            bytes.appendLengthPrefixed(withUnsafeBytes(of: UInt64(count).bigEndian) { Data($0) })
        }
        bytes.appendLengthPrefixed(Data([hasRecords ? 1 : 0]))
        if let sharing {
            bytes.appendLengthPrefixed(sharing.canonicalBytes)
        }
        return bytes
    }

    /// Whether the two sides name different owners: both named, and the names do not look alike
    /// (``PairingCode/namesLookAlike(_:_:)``). An unnamed owner differs from no one.
    static func ownersDiffer(_ one: Self, _ other: Self) -> Bool {
        guard !one.owner.isEmpty, !other.owner.isEmpty else { return false }
        return !PairingCode.namesLookAlike(one.owner, other.owner)
    }

    /// The new device's nonce: `SHA-256(context ‖ seed ‖ holdings)`, the seed length-prefixed and
    /// the holdings as their ``canonicalBytes``. Its commit covers the nonce, so the commit fixes
    /// the holdings too: a device that learned the old device's nonce cannot then pick holdings
    /// that steer the check words.
    static func nonce(seed: Data, holdings: Self) -> Data {
        var bytes = nonceContext
        bytes.appendLengthPrefixed(seed)
        bytes.append(holdings.canonicalBytes)
        return Data(SHA256.hash(data: bytes))
    }

    /// The old device's commit to what it holds, sent in its offer before it reads what the new
    /// device holds: `SHA-256(context ‖ seed ‖ holdings)`, laid out as ``nonce(seed:holdings:)``
    /// is. The fresh seed keeps the relay from testing guesses against it.
    static func commitment(seed: Data, holdings: Self) -> Data {
        var bytes = commitContext
        bytes.appendLengthPrefixed(seed)
        bytes.append(holdings.canonicalBytes)
        return Data(SHA256.hash(data: bytes))
    }
}

/// One side's holdings with the seed that opens what it sent first to them: the new device's
/// nonce (``SyncJoinHoldings/nonce(seed:holdings:)``) or the old device's commit
/// (``SyncJoinHoldings/commitment(seed:holdings:)``).
nonisolated struct SyncJoinOpenedHoldings: Hashable, Codable, Sendable {
    let holdings: SyncJoinHoldings
    let seed: Data
    /// The sealing device knows ``SyncJoinMessage/confirmed(_:)``: a new device posts it once its
    /// person says yes, and an old device admits it only after reading it. `nil` from a build
    /// before it, which a device keeps to the join without it. The transcript leaves it out, so
    /// only the seal protects it.
    let confirms: Bool?

    init(holdings: SyncJoinHoldings, seed: Data, confirms: Bool? = nil) {
        self.holdings = holdings
        self.seed = seed
        self.confirms = confirms
    }

    var isWellFormed: Bool {
        holdings.isWellFormed && seed.count == SyncJoinMessage.nonceLength
    }

    /// The new device's nonce, when these are its holdings.
    var nonce: Data {
        SyncJoinHoldings.nonce(seed: seed, holdings: holdings)
    }

    /// The old device's commit, when these are its holdings.
    var commitment: Data {
        SyncJoinHoldings.commitment(seed: seed, holdings: holdings)
    }
}

/// How each side's holdings cross the slot: sealed to the other device, so the relay that carries
/// them reads neither the owner's name nor the counts.
///
/// `key = HKDF-SHA256(ikm: X25519(own agreement key, other's agreement key) ‖ secret,
/// salt: old nonce ‖ new nonce, info: context ‖ direction, 32 bytes)`, where `secret` is the
/// scanned QR code's and a typed code has none, and direction is `old` or `new` for the device
/// that seals. The box is ChaChaPoly's nonce ‖ ciphertext ‖ tag over the sorted-key JSON of a
/// ``SyncJoinOpenedHoldings``, with a `pad` of spaces that brings every box this build seals to
/// ``paddedLength``: its length tells the relay neither the names' lengths nor the counts' digits.
/// A reader ignores `pad`, and takes a shorter box from a build that sends none.
///
/// A relay that swaps an agreement key shares a key with each side of a typed code and reads
/// what they seal; the check words then differ. With a scanned code it lacks the secret and
/// opens nothing.
nonisolated struct SyncJoinHoldingsSeal {
    /// Which device sealed the box.
    enum Direction: String, Sendable {
        case fromOld = "old"
        case fromNew = "new"
    }

    /// From ChaChaPoly's nonce and tag around no plaintext to the most a sealed
    /// ``SyncJoinOpenedHoldings`` takes.
    static let lengths = 28 ... 1280
    /// The length of every box this build seals: the most a reader takes, which the longest
    /// holdings a device sends fit with room to spare.
    static let paddedLength = lengths.upperBound
    /// ChaChaPoly's nonce and tag around the plaintext.
    private static let boxOverhead = 28
    private static let context = Data("glass.kagerou.piru.sync.join.holdings.seal.v1\n".utf8)

    private let material: SymmetricKey
    private let salt: Data

    /// This device's end of the key. `nil` when `theirs` is no X25519 key to agree with.
    init?(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, oldNonce: Data, newNonce: Data, secret: Data?) {
        guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let shared = try? mine.sharedSecretFromKeyAgreement(with: key)
        else { return nil }
        var bytes = shared.withUnsafeBytes { Data($0) }
        if let secret {
            bytes.append(secret)
        }
        material = SymmetricKey(data: bytes)
        salt = oldNonce + newNonce
    }

    func seal(_ opened: SyncJoinOpenedHoldings, _ direction: Direction) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bare = try encoder.encode(Padded(opened: opened, pad: ""))
        // A space is one byte in JSON, so the pad fills exactly the room left.
        let room = Self.paddedLength - Self.boxOverhead - bare.count
        let plain = room > 0 ? try encoder.encode(Padded(opened: opened, pad: String(repeating: " ", count: room))) : bare
        return try ChaChaPoly.seal(plain, using: key(direction)).combined
    }

    /// The holdings with their `pad`, encoded into the one JSON object.
    private struct Padded: Encodable {
        let opened: SyncJoinOpenedHoldings
        let pad: String

        private enum CodingKeys: String, CodingKey {
            case pad
        }

        func encode(to encoder: any Encoder) throws {
            try opened.encode(to: encoder)
            // A second keyed container at the same path writes into the same object.
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(pad, forKey: .pad)
        }
    }

    /// What the other device sealed, or `nil` for a box this key does not open or that holds
    /// anything but well-formed holdings.
    func open(_ sealed: Data, _ direction: Direction) -> SyncJoinOpenedHoldings? {
        guard Self.lengths.contains(sealed.count), let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key(direction)),
              let opened = try? JSONDecoder().decode(SyncJoinOpenedHoldings.self, from: plain), opened.isWellFormed
        else { return nil }
        return opened
    }

    private func key(_ direction: Direction) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: material, salt: salt, info: Self.context + Data(direction.rawValue.utf8), outputByteCount: 32,
        )
    }
}

/// "Share instead": what either device posts once both hold the confirmation, when the two
/// journals are two people's. It asks the other owner to pair as people
/// (``SyncJoinHoldings/sharing``) and ends the join with no device admitted.
///
/// `key = HKDF-SHA256(ikm: X25519(own agreement key, other's agreement key) ‖ secret,
/// salt: transcript, info: context ‖ direction, 32 bytes)`, with `secret` and direction as
/// ``SyncJoinHoldingsSeal`` takes them. The box is ChaChaPoly's nonce ‖ ciphertext ‖ tag over the
/// transcript, so it opens only for the other end of the exchange the transcript names.
///
/// Under a typed code a relay that swapped the agreement keys can make this box for each side,
/// as it can read their holdings; the check words then differ, so a device pairs from it only
/// once its person confirmed the words (``SyncJoinShareFlow/isAuthenticated``). Under a scanned
/// code the relay lacks the secret and makes none.
///
/// The device that reads one answers with a second box (``SyncJoinShareAnswer``), sealed the same
/// way under its own context over the transcript and one byte for the answer, so the device that
/// asked learns whether the other owner paired back.
///
/// The same keys seal the new device's "confirmed" (``SyncJoinMessage/confirmed(_:)``), under a
/// third context over the transcript.
nonisolated struct SyncJoinShareSeal {
    /// ChaChaPoly's nonce and tag around the 32-byte transcript.
    static let length = 60
    /// The same around the transcript and the answer's byte.
    static let answerLength = 61
    private static let context = Data("glass.kagerou.piru.sync.join.share.v1\n".utf8)
    private static let answerContext = Data("glass.kagerou.piru.sync.join.share.answer.v1\n".utf8)
    private static let confirmedContext = Data("glass.kagerou.piru.sync.join.confirmed.v1\n".utf8)

    private let material: SymmetricKey
    private let transcript: Data
    private let mine: SyncJoinHoldingsSeal.Direction

    /// This device's end for `confirmation`, in which it is the old device when `isHost`. `nil`
    /// when the other side's agreement key is no X25519 key.
    init?(_ confirmation: SyncJoinConfirmation, isHost: Bool, mine key: Curve25519.KeyAgreement.PrivateKey, secret: Data?) {
        let theirs = isHost ? confirmation.guest.agreementKey : confirmation.host.agreementKey
        guard let other = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let shared = try? key.sharedSecretFromKeyAgreement(with: other)
        else { return nil }
        var bytes = shared.withUnsafeBytes { Data($0) }
        if let secret {
            bytes.append(secret)
        }
        material = SymmetricKey(data: bytes)
        transcript = confirmation.transcript
        mine = isHost ? .fromOld : .fromNew
    }

    /// The box this device posts.
    func sealed() throws -> Data {
        try ChaChaPoly.seal(transcript, using: key(mine, Self.context)).combined
    }

    /// Whether `sealed` is the other device's box for this exchange.
    func opens(_ sealed: Data) -> Bool {
        guard sealed.count == Self.length, let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key(theirs, Self.context))
        else { return false }
        return plain == transcript
    }

    /// This device's owner's answer to the other device's "share instead", as the box it posts.
    func sealed(_ answer: SyncJoinShareAnswer) throws -> Data {
        try ChaChaPoly.seal(transcript + Data([answer.rawValue]), using: key(mine, Self.answerContext)).combined
    }

    /// The other owner's answer in `sealed`, or `nil` for anything but their device's answer box
    /// for this exchange: one from another exchange, one this device made, a "share instead" box.
    func answer(in sealed: Data) -> SyncJoinShareAnswer? {
        guard sealed.count == Self.answerLength, let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key(theirs, Self.answerContext)),
              plain.count == transcript.count + 1, plain.prefix(transcript.count) == transcript, let byte = plain.last
        else { return nil }
        return SyncJoinShareAnswer(rawValue: byte)
    }

    /// The new device's "confirmed", as the box it posts.
    func sealedConfirmation() throws -> Data {
        try ChaChaPoly.seal(transcript, using: key(mine, Self.confirmedContext)).combined
    }

    /// Whether `sealed` is the other device's "confirmed" for this exchange.
    func opensConfirmation(_ sealed: Data) -> Bool {
        guard sealed.count == Self.length, let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key(theirs, Self.confirmedContext))
        else { return false }
        return plain == transcript
    }

    private var theirs: SyncJoinHoldingsSeal.Direction {
        mine == .fromOld ? .fromNew : .fromOld
    }

    private func key(_ direction: SyncJoinHoldingsSeal.Direction, _ context: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: material, salt: transcript, info: context + Data(direction.rawValue.utf8),
            outputByteCount: 32,
        )
    }
}

/// What the other owner said to "share instead".
nonisolated enum SyncJoinShareAnswer: UInt8, Hashable, Sendable {
    /// They paired back.
    case accepted = 1
    /// They saved no one.
    case declined = 2
}

/// The messages of a join, in the order they must appear in the slot.
nonisolated enum SyncJoinMessage: Hashable, Codable, Sendable {
    /// 1, new device: `SHA-256(party ‖ nonce)` over its whole ``SyncJoinParty``, so once it sees
    /// the old device's nonce it can change neither its keys nor its name or device id.
    case commit(Data)
    /// 2, old device: its keys, the journal and a fresh nonce, sent after the commit fixes the
    /// new device's nonce, so neither side can choose the check words. `holdingsCommit` fixes
    /// what its journal holds (``SyncJoinHoldings/commitment(seed:holdings:)``) before it reads
    /// what the new device holds.
    case offer(SyncJoinParty, journal: UUID, nonce: Data, holdingsCommit: Data)
    /// 3, new device: its keys and the nonce, opening the commit, and what it holds, sealed to
    /// the old device (``SyncJoinHoldingsSeal``). A device that scanned the code adds its
    /// ``SyncJoinScanProof`` over the exchange; a typed code leaves `proof` out.
    case reveal(SyncJoinParty, nonce: Data, proof: Data? = nil, holdings: Data)
    /// 4, old device, after a reveal that checked out: what it holds, sealed to the new device,
    /// and its own proof when the reveal carried one.
    case holdings(Data, proof: Data? = nil)
    /// After the four above, either device: "share instead" (``SyncJoinShareSeal``).
    case shareInstead(Data)
    /// The device that read the other's "share instead": its owner's answer
    /// (``SyncJoinShareSeal/sealed(_:)``).
    case shareAnswer(Data)
    /// After the four above, the new device, once its person said yes: the old device may admit
    /// it (``SyncJoinShareSeal/sealedConfirmation()``). Sent only when both devices' holdings
    /// say they know it (``SyncJoinOpenedHoldings/confirms``); an earlier build passes over it.
    case confirmed(Data)

    static let nonceLength = 32
    /// How many messages the exchange takes before both devices confirm.
    static let exchangeLength = 4

    static func freshNonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// `SHA-256(canonical party ‖ length-prefixed nonce)`.
    static func commitment(_ party: SyncJoinParty, nonce: Data) -> Data {
        var bytes = party.canonicalBytes
        bytes.appendLengthPrefixed(nonce)
        return Data(SHA256.hash(data: bytes))
    }

    var encoded: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(self)
        }
    }

    /// The message, or `nil` for anything that is not exactly one well-formed message.
    static func decode(_ data: Data) -> Self? {
        guard data.count <= 4096, let message = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        switch message {
        case let .commit(commitment):
            return commitment.count == 32 ? message : nil
        case let .offer(party, _, nonce, holdingsCommit):
            guard holdingsCommit.count == 32 else { return nil }
            return party.isWellFormed && nonce.count == nonceLength ? message : nil
        case let .reveal(party, nonce, proof, sealed):
            guard proof == nil || proof?.count == SyncJoinScanProof.length else { return nil }
            guard SyncJoinHoldingsSeal.lengths.contains(sealed.count) else { return nil }
            return party.isWellFormed && nonce.count == nonceLength ? message : nil
        case let .holdings(sealed, proof):
            guard proof == nil || proof?.count == SyncJoinScanProof.length else { return nil }
            return SyncJoinHoldingsSeal.lengths.contains(sealed.count) ? message : nil
        case let .shareInstead(sealed):
            return sealed.count == SyncJoinShareSeal.length ? message : nil
        case let .shareAnswer(sealed):
            return sealed.count == SyncJoinShareSeal.answerLength ? message : nil
        case let .confirmed(sealed):
            return sealed.count == SyncJoinShareSeal.length ? message : nil
        }
    }
}

/// The check both devices show once the keys are exchanged.
nonisolated enum SyncJoinCheck {
    private static let context = Data("glass.kagerou.piru.sync.join.sas.v1\n".utf8)

    /// What the check words are drawn from, what the scan proofs cover, and what binds the welcome
    /// to this exchange:
    /// `SHA-256(context ‖ old party ‖ new party ‖ journal ‖ old nonce ‖ new nonce ‖ old holdings commit)`,
    /// each party as its ``SyncJoinParty/canonicalBytes`` and the rest length-prefixed. The names,
    /// device ids and journal the screens show are all in it, so the relay cannot rewrite one
    /// without changing the words and failing the proofs. The counts and owner names of the merge
    /// question are fixed by it too: the old device's by its commit
    /// (``SyncJoinHoldings/commitment(seed:holdings:)``), the new device's by its nonce
    /// (``SyncJoinHoldings/nonce(seed:holdings:)``).
    static func transcript(
        old: SyncJoinParty, new: SyncJoinParty, journal: UUID, oldNonce: Data, nonce: Data, holdingsCommit: Data,
    ) -> Data {
        var bytes = context + old.canonicalBytes + new.canonicalBytes
        bytes.appendLengthPrefixed(withUnsafeBytes(of: journal.uuid) { Data($0) })
        bytes.appendLengthPrefixed(oldNonce)
        bytes.appendLengthPrefixed(nonce)
        bytes.appendLengthPrefixed(holdingsCommit)
        return Data(SHA256.hash(data: bytes))
    }

    /// The first 33 bits of the transcript as three word positions, 11 bits each, high bits first.
    static func wordNumbers(transcript: Data) -> [Int] {
        let bytes = Array(transcript.prefix(5))
        let bits = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } >> 7
        return [Int(bits >> 22 & 0x7FF), Int(bits >> 11 & 0x7FF), Int(bits & 0x7FF)]
    }

    static func words(
        old: SyncJoinParty, new: SyncJoinParty, journal: UUID, oldNonce: Data, nonce: Data, holdingsCommit: Data,
    ) -> [String] {
        let transcript = transcript(
            old: old, new: new, journal: journal, oldNonce: oldNonce, nonce: nonce, holdingsCommit: holdingsCommit,
        )
        return wordNumbers(transcript: transcript).map { SyncJoinWords.all[$0] }
    }
}

/// What the QR code on the device that has the journal holds: the code and a 128-bit secret.
/// The secret rides in the link's fragment, `piru://sync-join?code=4%20amber%20otter%20fig#k=…`,
/// and stays on the two devices: the slot comes from the code alone, and the slot carries only
/// proofs keyed by the secret (``SyncJoinScanProof``) and holdings sealed under a key it is mixed
/// into (``SyncJoinHoldingsSeal``).
///
/// A device on a server other than Piru's names it in the link, `&relay=relay.example.org`. The
/// device that reads the link compares it with its own server and never dials the one named: a
/// code for another server ends as ``SyncJoinProblem/otherServer(_:)`` before any request.
nonisolated struct SyncJoinInvite: Hashable, Sendable {
    let code: SyncJoinCode
    /// ``SyncJoinScanProof/secretLength`` bytes, or `nil` for a typed code.
    let secret: Data?
    let source: Source
    /// The server the device that made the invite uses: Piru's for a link that names none, and
    /// `nil` for a typed code, which says nothing about it.
    let server: SyncServerChoice?

    static let serverItem = "relay"

    /// Where an invite reached this device. Only the in-app camera reading the other device's
    /// screen shows that the person is standing at that device; an opened link may have been sent
    /// by anyone.
    enum Source: Hashable, Sendable {
        case camera
        /// A deep link, universal link or paste.
        case link
    }

    init(code: SyncJoinCode, secret: Data?, source: Source = .link, server: SyncServerChoice? = nil) {
        self.code = code
        self.source = source
        self.secret = secret.flatMap { $0.count == SyncJoinScanProof.secretLength ? $0 : nil }
        self.server = server
    }

    /// A fresh code and secret from the system's secure random source, for a device on `server`.
    static func random(on server: SyncServerChoice? = SyncServerChoice.inUse) -> Self {
        Self(code: .random(), secret: SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }, server: server)
    }

    /// The server a link's `relay` item names: Piru's when the link has none.
    enum NamedServer: Equatable {
        case server(SyncServerChoice)
        /// The item is there and is no address.
        case unreadable
    }

    /// The server named by a `relay` item's value, `nil` for a link without the item.
    static func namedServer(_ value: String?) -> NamedServer {
        guard let value else { return .server(.piru) }
        guard case let .success(choice) = SyncServerChoice.parse(value), choice.host.name == value else { return .unreadable }
        return .server(choice)
    }

    /// A typed code, or a scanned link with its secret. A link whose fragment holds anything but
    /// a well-formed secret reads as its code alone, which falls back to the three words.
    init?(parsing input: String, source: Source = .link) {
        guard let code = SyncJoinCode(parsing: input) else { return nil }
        let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.scheme == DeepLink.scheme ? $0 : nil }
        guard let url else {
            self.init(code: code, secret: nil, source: source)
            return
        }
        let relay = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == Self.serverItem }?.value
        switch Self.namedServer(relay) {
        case let .server(server):
            self.init(code: code, secret: url.fragment.flatMap(Self.secret(inFragment:)), source: source, server: server)
        case .unreadable:
            // A link that names a server this build cannot read counts as its code alone.
            self.init(code: code, secret: nil, source: source)
        }
    }

    private static func secret(inFragment fragment: String) -> Data? {
        guard fragment.hasPrefix("k="), let secret = Data(base64URLEncoded: String(fragment.dropFirst(2))),
              secret.count == SyncJoinScanProof.secretLength
        else { return nil }
        return secret
    }

    /// The code's link, with the secret in its fragment when there is one and the server when
    /// it is the person's own: what the QR code holds.
    var url: URL {
        guard var components = URLComponents(url: code.url, resolvingAgainstBaseURL: false) else { return code.url }
        if case let .own(host) = server {
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: Self.serverItem, value: host.name)]
        }
        if let secret {
            components.fragment = "k=" + secret.base64URLEncoded
        }
        return components.url ?? code.url
    }
}

/// The check that stands in for the three words when the new device scanned the code: each side
/// proves it holds the invite's secret over the exchange it saw.
///
/// `key = HKDF-SHA256(ikm: secret, salt: empty, info: "glass.kagerou.piru.sync.join.scan.v1", 32 bytes)`
/// and `proof = HMAC-SHA256(key, role ‖ "\n" ‖ transcript)`, where role is `guest` or `host` and
/// the transcript is ``SyncJoinCheck/transcript(old:new:journal:oldNonce:nonce:holdingsCommit:)``,
/// over both devices' keys, names and ids, the journal, both nonces and the old device's commit
/// to what it holds. A side whose keys or name were
/// swapped on the way computes another transcript, and only a holder of the secret can make a
/// proof for it.
nonisolated enum SyncJoinScanProof {
    static let secretLength = 16
    static let length = 32
    private static let context = Data("glass.kagerou.piru.sync.join.scan.v1".utf8)

    enum Role: String, Sendable {
        case host
        case guest
    }

    static func proof(_ role: Role, transcript: Data, secret: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message(role, transcript), using: key(secret)))
    }

    /// Compares in constant time.
    static func verify(_ proof: Data, _ role: Role, transcript: Data, secret: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: message(role, transcript), using: key(secret))
    }

    private static func key(_ secret: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret), salt: Data(), info: context, outputByteCount: 32,
        )
    }

    private static func message(_ role: Role, _ transcript: Data) -> Data {
        Data("\(role.rawValue)\n".utf8) + transcript
    }
}
