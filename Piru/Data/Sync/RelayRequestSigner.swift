import CryptoKit
import Foundation

/// Signs relay requests with a device's Ed25519 key (relay protocol v1, "Request
/// authentication"). The signature covers, as UTF-8 joined by newlines:
///
/// ```
/// glass.kagerou.piru.relay.auth.v1
/// METHOD
/// path?query          (the path alone when there is no query)
/// Piru-Time           (decimal unix seconds)
/// Piru-Nonce          (the header's base64url text)
/// hex(SHA-256(body))  (lowercase; the hash of zero bytes when there is no body)
/// ```
///
/// with no newline after the hash. The context line keeps a request signature from ever opening as
/// a batch or any other statement the same key makes.
nonisolated struct RelayRequestSigner: Sendable {
    static let context = "glass.kagerou.piru.relay.auth.v1"

    let key: Curve25519.Signing.PrivateKey

    /// The mailbox a request signed by `publicKey` reads and writes: base64url, without padding,
    /// of SHA-256 over the raw Ed25519 public key.
    static func mailbox(of publicKey: Data) -> String {
        Data(SHA256.hash(data: publicKey)).base64URLEncoded
    }

    /// Custom relays use auth v2, which inserts the intended host before the body hash.
    /// The built-in relay retains its existing auth v1 contract.
    static func signingString(method: String, target: String, time: Int64, nonce: String, body: Data, host: String? = nil) -> Data {
        let bodyHash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        if let host {
            let lines = ["glass.kagerou.piru.relay.auth.v2", method, target, String(time), nonce, host, bodyHash]
            return Data(lines.joined(separator: "\n").utf8)
        }
        return Data([context, method, target, String(time), nonce, bodyHash].joined(separator: "\n").utf8)
    }

    /// The authentication headers for one request. `target` is the path with its query.
    func headers(method: String, target: String, body: Data, time: Int64, nonce: Data, host: String? = nil) throws -> [String: String] {
        let nonceText = nonce.base64URLEncoded
        let signed = Self.signingString(method: method, target: target, time: time, nonce: nonceText, body: body, host: host)
        var fields = try [
            "Piru-Key": key.publicKey.rawRepresentation.base64URLEncoded,
            "Piru-Time": String(time),
            "Piru-Nonce": nonceText,
            "Piru-Signature": key.signature(for: signed).base64URLEncoded,
        ]
        fields["Piru-Host"] = host
        return fields
    }

    /// 16 random bytes for `Piru-Nonce`.
    static func freshNonce() -> Data {
        SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }
}
