import CryptoKit
import Foundation

/// The parts of a public link: `https://<host>/s/<id>#<key>`.
///
/// The id names the sealed blob on the share server. The key stays in the fragment, which a
/// browser never sends, so the server holds bytes it cannot open.
nonisolated enum PublicShareLink {
    private enum Size {
        static let idBytes = 12
        static let idCharacters = 16
        static let keyBytes = 32
        static let tokenBytes = 32
    }

    private enum Path {
        static let share = "/s/"
    }

    /// A link taken apart.
    nonisolated struct Parts: Equatable, Sendable {
        let id: String
        let key: Data
    }

    // MARK: New values

    /// A fresh id: 12 random bytes as 16 base64url characters.
    static func newShareID() -> String {
        PublicShareBase64.encode(randomBytes(Size.idBytes))
    }

    /// A fresh 32-byte AES-256 key.
    static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// A fresh 32-byte manage token.
    static func newManageToken() -> Data {
        randomBytes(Size.tokenBytes)
    }

    private static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    // MARK: Checks

    /// Whether `text` is 16 characters of the base64url alphabet.
    static func isShareID(_ text: String) -> Bool {
        let bytes = text.utf8
        return bytes.count == Size.idCharacters && bytes.allSatisfy(isBase64URLByte)
    }

    /// Whether a link's four stored parts have the shapes a link has: an id, a 32-byte key, a
    /// 32-byte manage token and a server this build can name.
    static func isWellFormed(shareID: String, key: Data, manageToken: Data, host: String) -> Bool {
        isShareID(shareID) && key.count == Size.keyBytes && manageToken.count == Size.tokenBytes
            && PublicShareServer(stored: host) != nil
    }

    private static func isBase64URLByte(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
            || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
            || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
            || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
    }

    // MARK: The link

    /// `base` as `scheme://host[:port]`, with no trailing slash.
    static func origin(of base: URL) -> String {
        var text = base.absoluteString
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }

    /// The link to share `id` on the server at `base`, `nil` unless the id and key have a
    /// link's shapes.
    static func url(base: URL, id: String, key: Data) -> URL? {
        guard isShareID(id), key.count == Size.keyBytes else { return nil }
        return URL(string: origin(of: base) + Path.share + id + "#" + PublicShareBase64.encode(key))
    }

    /// The id and key in a link, `nil` unless its path is `/s/<id>` and its fragment is one
    /// 32-byte key in canonical base64url.
    static func parts(of link: URL) -> Parts? {
        let path = link.path
        guard path.hasPrefix(Path.share), link.query == nil, let fragment = link.fragment else { return nil }
        let id = String(path.dropFirst(Path.share.count))
        guard isShareID(id), let key = PublicShareBase64.decode(fragment, count: Size.keyBytes) else { return nil }
        return Parts(id: id, key: key)
    }

    // MARK: The manage token

    /// What a create sends in `X-Manage-Token-Hash`: SHA-256 of the token as 64 lower-case hex
    /// characters. The server keeps this and never the token.
    static func manageTokenHash(_ token: Data) -> String {
        SHA256.hash(data: token).map { String(format: "%02x", $0) }.joined()
    }

    /// What an update or a delete sends after `Bearer`.
    static func bearer(_ token: Data) -> String {
        PublicShareBase64.encode(token)
    }
}
