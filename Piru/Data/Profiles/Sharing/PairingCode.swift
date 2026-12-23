import CryptoKit
import Foundation

/// A person's pairing code: the person id, the public key and the name to show,
/// shared as an `https://kagerou.glass/piru/pair` link (``url``) and shown as a
/// `piru://pair` QR code (``appURL``).
nonisolated struct PairingCode: Hashable, Sendable {
    let personID: UUID
    let publicKey: Data
    let name: String
    let avatar: ProfileAvatar
    /// The person this code is shown back to, right after scanning theirs: it
    /// tells them this side already holds their key, so their scan completes
    /// the pairing both ways. `nil` for a first scan. An app that predates the
    /// field ignores the query item.
    let shownTo: UUID?
    /// The relay mailbox this person reads hellos from (``SyncPersonLink/helloMailbox(of:)``):
    /// a phone that takes the code says hello there, and its owner is offered to this person to
    /// add, with no code going back. `nil` in a code from a profile that exchanges nothing, or
    /// from an app that predates the field.
    let hello: String?
    /// The server this person shares through, as ``serverMark(_:)`` gives it: `nil` for Piru's,
    /// and in a code from an app that predates the field. A link is passed around, and a home
    /// server's address is not for everyone who sees it; a mark is enough to tell the same server
    /// from another.
    let server: Data?

    /// The first 8 bytes of SHA-256 over `"glass.kagerou.piru.pair.server.v1\n"` and the
    /// server's address, or `nil` for Piru's server.
    ///
    /// With the server's address lost (`nil`) the mark is empty, which matches no server.
    static func serverMark(_ server: SyncServerChoice?) -> Data? {
        guard let server else { return Data() }
        guard case let .own(host) = server else { return nil }
        return Data(SHA256.hash(data: Data("glass.kagerou.piru.pair.server.v1\n\(host.name)".utf8)).prefix(8))
    }

    /// Whether this person shares through `server`, the only server a hello to them is sent on.
    func isOn(_ server: SyncServerChoice) -> Bool {
        self.server == Self.serverMark(server)
    }

    private static let host = "pair"
    /// Where a new link points. It stays on kagerou.glass while many installs read only that
    /// form: a link to `https://piruapp.com/pair` opens a browser on them instead of Piru. Move it
    /// once most installs are on a version whose ``DeepLink/webAction(of:)`` reads both.
    private static let webHost = "kagerou.glass"
    private static let webPath = "/piru/pair"

    init(
        personID: UUID, publicKey: Data, name: String, avatar: ProfileAvatar, shownTo: UUID? = nil, hello: String? = nil,
        server: Data? = nil,
    ) {
        self.personID = personID
        self.publicKey = publicKey
        self.name = name
        self.avatar = avatar
        self.shownTo = shownTo
        self.hello = hello
        self.server = server
    }

    init(
        identity: ShareIdentity, profile: PiruProfile, shownTo: UUID? = nil, hello: String? = nil,
        server: SyncServerChoice? = .piru,
    ) {
        self.init(
            personID: identity.personID,
            publicKey: identity.publicKey.rawRepresentation,
            name: profile.name,
            avatar: profile.avatar.withPhoto(nil),
            shownTo: shownTo,
            hello: hello,
            server: Self.serverMark(server),
        )
    }

    /// Whether `text` reads as a relay mailbox id: base64url of 32 bytes, as the relay names one.
    static func isMailbox(_ text: String) -> Bool {
        text.utf8.count == 43 && Data(base64URLEncoded: text)?.count == 32
    }

    /// The shared link: the code's fields in the fragment of the web page, so
    /// a messenger makes it tappable and the server never sees them.
    var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.webHost
        components.path = Self.webPath
        components.percentEncodedFragment = encodedFields
        return components.url ?? URL(fileURLWithPath: "/")
    }

    /// What the QR code holds: the `piru://pair` form, which the system Camera
    /// opens in Piru directly and every version's scanner reads.
    var appURL: URL {
        var components = URLComponents()
        components.scheme = "piru"
        components.host = Self.host
        components.percentEncodedQuery = encodedFields
        return components.url ?? URL(fileURLWithPath: "/")
    }

    private var encodedFields: String? {
        var items = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "id", value: personID.uuidString.lowercased()),
            URLQueryItem(name: "k", value: publicKey.base64URLEncoded),
            URLQueryItem(name: "n", value: name),
        ]
        items.append(URLQueryItem(name: avatar.kind == .emoji ? "e" : "m", value: avatar.text))
        if let shownTo {
            items.append(URLQueryItem(name: "p", value: shownTo.uuidString.lowercased()))
        }
        if let hello {
            items.append(URLQueryItem(name: "h", value: hello))
        }
        if let server {
            items.append(URLQueryItem(name: "r", value: server.base64URLEncoded))
        }
        var fields = URLComponents()
        fields.queryItems = items
        return fields.percentEncodedQuery
    }

    /// The code in a pairing link: `https://kagerou.glass/piru/pair#…` or
    /// `https://piruapp.com/pair#…`, or `piru://pair?…`, which stays readable because QR codes and links from
    /// Piru 1.15 and earlier use it and the web page hands it to older apps.
    /// `nil` for any other link or one that is missing a part or carries a key
    /// that isn't an X25519 key.
    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items: [URLQueryItem]
        switch parts.scheme?.lowercased() {
        case "piru" where parts.host?.lowercased() == Self.host:
            guard let query = parts.queryItems else { return nil }
            items = query
        case "https" where DeepLink.webAction(of: parts) == "pair":
            guard let fragment = parts.percentEncodedFragment, !fragment.isEmpty
            else { return nil }
            var fields = URLComponents()
            fields.percentEncodedQuery = fragment
            guard let query = fields.queryItems else { return nil }
            items = query
        default:
            return nil
        }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard value("v") == "1",
              let id = value("id").flatMap(UUID.init(uuidString:)), id != PiruProfile.legacyOwnerID,
              let key = value("k").flatMap(Data.init(base64URLEncoded:)),
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key)) != nil
        else { return nil }
        let name = Self.cleanName(value("n") ?? "")
        guard !name.isEmpty else { return nil }
        let avatar: ProfileAvatar = if let emoji = value("e").flatMap(ProfileAvatar.emoji) {
            emoji
        } else if let letters = value("m") {
            .monogram(text: letters)
        } else {
            .monogram(for: name)
        }
        self.init(
            personID: id, publicKey: key, name: name, avatar: avatar,
            shownTo: value("p").flatMap(UUID.init(uuidString:)),
            hello: value("h").flatMap { Self.isMailbox($0) ? $0 : nil },
            // An item that is no mark still says "a server other than Piru's": it matches none.
            server: value("r").map { Data(base64URLEncoded: $0).flatMap { $0.count == 8 ? $0 : nil } ?? Data() },
        )
    }

    /// A name from another phone as it is shown and stored, cut to 60
    /// characters and 120 bytes of UTF-8 at a character boundary so stacked
    /// combining marks cannot make one character arbitrarily long.
    ///
    /// Bidi controls and control characters go everywhere. An emoji or a
    /// keycap keeps its joiners, variation selectors and tags whole (🏳️‍🌈,
    /// 👩‍💻, 1️⃣, a subdivision flag). Elsewhere invisible characters go: format and
    /// default-ignorable characters, Hangul fillers and the blank braille
    /// cell, except a zero-width joiner or non-joiner between two letters,
    /// which Persian and Indic names spell with.
    ///
    /// Cleaning a cleaned name changes nothing, so `name == cleanName(name)` tells whether a
    /// received name is one a device sends.
    static func cleanName(_ raw: String) -> String {
        // Cutting a long name can leave a joiner at its end with no letter after it, which
        // the second pass drops.
        cleanedOnce(cleanedOnce(raw))
    }

    private static func cleanedOnce(_ raw: String) -> String {
        let all = Array(raw.unicodeScalars)
        var offset = 0
        var kept = String.UnicodeScalarView()
        for character in raw {
            let start = offset
            offset += character.unicodeScalars.count
            let drawn = character.unicodeScalars.contains { isPictographic($0) || $0 == "\u{20E3}" }
            for (index, scalar) in zip(start ..< offset, character.unicodeScalars)
                where !isBidiControl(scalar) && scalar.properties.generalCategory != .control {
                let joinsLetters = (scalar == "\u{200C}" || scalar == "\u{200D}")
                    && index > 0 && isLetterOrMark(all[index - 1])
                    && index + 1 < all.count && isLetterOrMark(all[index + 1])
                if drawn || joinsLetters || !isInvisible(scalar) { kept.append(scalar) }
            }
        }
        var name = ""
        var bytes = 0
        for character in String(kept).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60) {
            bytes += character.utf8.count
            guard bytes <= 120 else { break }
            name.append(character)
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether two names look alike to a person: letter by letter, some
    /// reading of each letter is the same (``foldedReadings(_:)``).
    static func namesLookAlike(_ name: String, _ other: String) -> Bool {
        let letters = foldedReadings(name)
        let others = foldedReadings(other)
        return letters.count == others.count
            && zip(letters, others).allSatisfy { !$0.isDisjoint(with: $1) }
    }

    /// The letters of `name`, each as every letter it can be read as, folded
    /// so two names that look alike read the same: what ``cleanName(_:)``
    /// keeps, compatibility-normalized (𝐄 is E), with every invisible
    /// character dropped and every kind of space one space, case, accents and
    /// width set aside, and the Cyrillic, Greek and Armenian letters drawn
    /// like Latin ones read as those. A letter drawn like one Latin letter as
    /// a capital and another in lowercase (Greek ν like N and v) reads as both.
    ///
    /// For comparing only: a stored name keeps its own spelling.
    static func foldedReadings(_ name: String) -> [Set<Unicode.Scalar>] {
        var skeleton = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in cleanName(name).decomposedStringWithCompatibilityMapping.unicodeScalars {
            if scalar.properties.generalCategory == .spaceSeparator || scalar.properties.isWhitespace {
                if !lastWasSpace { skeleton.append(" ") }
                lastWasSpace = true
            } else if !isInvisible(scalar), !isBidiControl(scalar) {
                skeleton.append(scalar)
                lastWasSpace = false
            }
        }
        return String(skeleton)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
            .unicodeScalars
            .map { [Self.latinLookalikes[$0] ?? $0, Self.lowercaseLookalikes[$0] ?? $0] }
    }

    /// `emoji` with its presentation selectors and skin tones removed, so 🐱︎,
    /// 🐱️ and 🐱 compare equal, and 👋🏽 matches 👋.
    static func emojiSkeleton(_ emoji: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: emoji.unicodeScalars.filter {
            $0 != "\u{FE0E}" && $0 != "\u{FE0F}" && !(0x1F3FB ... 0x1F3FF).contains($0.value)
        })
        return String(scalars)
    }

    /// `avatar` from another phone in the form this phone writes: one emoji,
    /// or up to two letters, with no photo.
    static func cleanAvatar(_ avatar: ProfileAvatar, name: String) -> ProfileAvatar {
        switch avatar.kind {
        case .emoji: ProfileAvatar.emoji(avatar.text) ?? .monogram(for: name)
        case .monogram: .monogram(text: cleanName(avatar.text))
        }
    }

    private static func isLetterOrMark(_ scalar: Unicode.Scalar) -> Bool {
        guard !isInvisible(scalar) else { return false }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark: return true
        default: return scalar.properties.isAlphabetic
        }
    }

    private static func isBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A ... 0x202E, 0x2066 ... 0x2069: true
        default: false
        }
    }

    /// Drawn as an emoji picture. Unicode's Extended_Pictographic is not a
    /// scalar property Swift exposes; emoji outside ASCII covers it, and
    /// leaves out the digits, `#` and `*` that keycaps start with.
    private static func isPictographic(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isEmoji && !scalar.isASCII
    }

    /// Takes no space and draws nothing, or draws a blank wider than a
    /// space: Hangul fillers and the blank braille cell are letters and
    /// symbols to Unicode, and pass as an empty name.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0: return true
        default:
            let properties = scalar.properties
            return properties.isDefaultIgnorableCodePoint || properties.generalCategory == .format
        }
    }

    /// Lowercase letters of other scripts drawn like a Latin letter, after
    /// Unicode's confusables table, for the scripts whose letters pass for
    /// Latin. Lowercase only, read after case folding: each maps where its
    /// capital is drawn (Cyrillic н and Greek η as H, ν as N), so a name
    /// matches itself in any case. ``lowercaseLookalikes`` reads the letters
    /// whose lowercase is drawn like another Latin letter.
    private static let latinLookalikes: [Unicode.Scalar: Unicode.Scalar] = [
        // Cyrillic
        "а": "a", "в": "b", "е": "e", "к": "k", "м": "m", "н": "h", "о": "o", "р": "p", "с": "c",
        "т": "t", "у": "y", "х": "x", "ѕ": "s", "і": "i", "ј": "j", "ԛ": "q", "ԝ": "w", "ү": "y",
        "һ": "h", "ԁ": "d", "ҽ": "e", "ӏ": "i",
        // Greek
        "α": "a", "β": "b", "ε": "e", "ζ": "z", "η": "h", "ι": "i", "κ": "k", "μ": "m", "ν": "n",
        "ο": "o", "ρ": "p", "τ": "t", "υ": "y", "χ": "x", "γ": "y", "ω": "w",
        // Armenian
        "ս": "u", "օ": "o", "հ": "h", "ո": "n", "ց": "g", "զ": "q",
        // Latin letters drawn like others
        "ı": "i", "ɡ": "g", "ɑ": "a", "ʏ": "y",
    ]

    /// ``latinLookalikes`` with the letters whose lowercase is drawn like a
    /// different Latin letter than their capital: Greek ν like v, υ and μ
    /// like u, η like n, Cyrillic п like n and ӏ like l.
    private static let lowercaseLookalikes: [Unicode.Scalar: Unicode.Scalar] = latinLookalikes.merging(
        ["ν": "v", "υ": "u", "μ": "u", "η": "n", "п": "n", "ӏ": "l"],
    ) { _, lowercase in lowercase }

    /// The first pairing link in `text`, such as a message the link was
    /// pasted from: a word, in either link form, that reads as a code.
    static func link(in text: String) -> URL? {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" })
            .lazy
            .compactMap { URL(string: String($0)) }
            .first { PairingCode(url: $0) != nil }
    }
}

nonisolated extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
