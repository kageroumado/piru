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

    /// The exact bytes the signature covers.
    static func signingString(method: String, target: String, time: Int64, nonce: String, body: Data) -> Data {
        let bodyHash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        return Data([context, method, target, String(time), nonce, bodyHash].joined(separator: "\n").utf8)
    }

    /// The four authentication headers for one request. `target` is the path with its query.
    func headers(method: String, target: String, body: Data, time: Int64, nonce: Data) throws -> [String: String] {
        let nonceText = nonce.base64URLEncoded
        let signed = Self.signingString(method: method, target: target, time: time, nonce: nonceText, body: body)
        return try [
            "Piru-Key": key.publicKey.rawRepresentation.base64URLEncoded,
            "Piru-Time": String(time),
            "Piru-Nonce": nonceText,
            "Piru-Signature": key.signature(for: signed).base64URLEncoded,
        ]
    }

    /// 16 random bytes for `Piru-Nonce`.
    static func freshNonce() -> Data {
        SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }
}
