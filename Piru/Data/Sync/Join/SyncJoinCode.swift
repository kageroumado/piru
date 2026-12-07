import CryptoKit
import Foundation

/// The code the device that has the journal shows to a new device: a number from 0 to 99 and three
/// words from ``SyncJoinWords``, `4 orange tiger lemon`. It only finds the rendezvous slot; what
/// authenticates the exchange is the three check words both devices show afterwards.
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

    init(_ identity: SyncIdentity, name: String, platform: String) {
        self.init(
            device: identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: name, platform: platform,
        )
    }

    /// The relay mailbox this party posts from: `base64url(SHA-256(signing key))`.
    var mailbox: String {
        Self.mailbox(signingKey: signingKey)
    }

    static func mailbox(signingKey: Data) -> String {
        Data(SHA256.hash(data: signingKey)).base64URLEncoded
    }

    var hasValidKeys: Bool {
        (try? Curve25519.Signing.PublicKey(rawRepresentation: signingKey)) != nil
            && (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: agreementKey)) != nil
    }
}

/// The three messages of a join, in the order they must appear in the slot.
nonisolated enum SyncJoinMessage: Hashable, Codable, Sendable {
    /// 1, new device: `SHA-256(signing key ‖ agreement key ‖ nonce)`.
    case commit(Data)
    /// 2, old device: its keys, the journal and a fresh nonce, sent after the commit fixes the
    /// new device's nonce, so neither side can choose the check words.
    case offer(SyncJoinParty, journal: UUID, nonce: Data)
    /// 3, new device: its keys and the nonce, opening the commit.
    case reveal(SyncJoinParty, nonce: Data)

    static let nonceLength = 32
    /// Names, the longest field a device chooses, are cut to this many characters.
    static let maxNameLength = 64

    static func freshNonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func commitment(signingKey: Data, agreementKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: signingKey + agreementKey + nonce))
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
        case let .offer(party, _, nonce):
            return party.hasValidKeys && party.name.count <= maxNameLength && nonce.count == nonceLength ? message : nil
        case let .reveal(party, nonce):
            return party.hasValidKeys && party.name.count <= maxNameLength && nonce.count == nonceLength ? message : nil
        }
    }
}

/// The check both devices show once the keys are exchanged.
nonisolated enum SyncJoinCheck {
    private static let context = Data("glass.kagerou.piru.sync.join.sas.v1\n".utf8)

    /// What the check words are drawn from, and what binds the welcome to this exchange:
    /// `SHA-256(context ‖ old keys ‖ new keys ‖ old nonce ‖ new nonce)`.
    static func transcript(old: SyncJoinParty, new: SyncJoinParty, oldNonce: Data, nonce: Data) -> Data {
        Data(SHA256.hash(
            data: context + old.signingKey + old.agreementKey + new.signingKey + new.agreementKey + oldNonce + nonce,
        ))
    }

    /// The first 33 bits of the transcript as three word positions, 11 bits each, high bits first.
    static func wordNumbers(transcript: Data) -> [Int] {
        let bytes = Array(transcript.prefix(5))
        let bits = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } >> 7
        return [Int(bits >> 22 & 0x7FF), Int(bits >> 11 & 0x7FF), Int(bits & 0x7FF)]
    }

    static func words(old: SyncJoinParty, new: SyncJoinParty, oldNonce: Data, nonce: Data) -> [String] {
        wordNumbers(transcript: transcript(old: old, new: new, oldNonce: oldNonce, nonce: nonce))
            .map { SyncJoinWords.all[$0] }
    }
}
