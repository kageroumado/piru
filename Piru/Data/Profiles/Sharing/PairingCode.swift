import CryptoKit
import Foundation

/// What a pairing QR code holds: a `piru://pair` link with the person id, the
/// public key and the name to show. The system Camera opens it in Piru as well
/// as the in-app scanner does.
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

    private static let host = "pair"

    init(personID: UUID, publicKey: Data, name: String, avatar: ProfileAvatar, shownTo: UUID? = nil) {
        self.personID = personID
        self.publicKey = publicKey
        self.name = name
        self.avatar = avatar
        self.shownTo = shownTo
    }

    init(identity: ShareIdentity, profile: PiruProfile, shownTo: UUID? = nil) {
        self.init(
            personID: identity.personID,
            publicKey: identity.publicKey.rawRepresentation,
            name: profile.name,
            avatar: profile.avatar.withPhoto(nil),
            shownTo: shownTo,
        )
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = "piru"
        components.host = Self.host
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
        components.queryItems = items
        return components.url ?? URL(fileURLWithPath: "/")
    }

    /// The code in a `piru://pair` link; `nil` for any other link or one that
    /// is missing a part or carries a key that isn't an X25519 key.
    init?(url: URL) {
        guard url.scheme?.lowercased() == "piru", url.host?.lowercased() == Self.host,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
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
        )
    }

    /// A name from another phone as it is shown and stored: format
    /// characters (bidi overrides, zero-width joiners and spaces) and control
    /// characters removed, trimmed, then cut to 60 characters and 120 bytes
    /// of UTF-8 at a character boundary, so stacked combining marks cannot
    /// make one character arbitrarily long.
    static func cleanName(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: raw.unicodeScalars.filter {
            $0.properties.generalCategory != .format && $0.properties.generalCategory != .control
        })
        var name = ""
        var bytes = 0
        for character in String(scalars).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60) {
            bytes += character.utf8.count
            guard bytes <= 120 else { break }
            name.append(character)
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `name` folded for comparing two people's names: case, accents and
    /// character width set aside.
    static func foldedName(_ name: String) -> String {
        cleanName(name).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The first pairing link in `text`, such as a message the link was
    /// pasted from: a `piru://pair` word that reads as a code.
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
