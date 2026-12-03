import CryptoKit
import Foundation

/// The check code two paired phones show: one line of twelve digits per
/// public key, in the same order on both phones, so the two people can read
/// them to each other and see that each holds the other's real key.
///
/// Each line fingerprints one key on its own. A single hash over both keys
/// would let someone who swaps both codes in transit search for two keys of
/// their own whose combined hashes collide, which takes about a million tries
/// at twelve digits; with a line per key they have to match each person's
/// fingerprint, which takes about 10¹² tries of 1,024 hashes each.
nonisolated enum PairingCheck {
    private static let label = Data("piru-pairing-check-v1".utf8)
    private static let rounds = 1024
    private static let modulus: UInt64 = 1_000_000_000_000

    /// The check code for a pairing between the holders of `a` and `b`, as
    /// two lines of three four-digit groups. Swapping the arguments gives the
    /// same lines.
    static func lines(_ a: Data, _ b: Data) -> [String] {
        [fingerprint(a), fingerprint(b)].sorted()
    }

    /// The check code for the pairing between `identity` and `person`.
    static func lines(_ identity: ShareIdentity, _ person: PiruPerson) -> [String] {
        lines(identity.publicKey.rawRepresentation, person.publicKey)
    }

    /// Twelve digits for `key`, written as three groups of four.
    static func fingerprint(_ key: Data) -> String {
        var digest = Data(SHA256.hash(data: label + key))
        for _ in 1 ..< rounds {
            digest = Data(SHA256.hash(data: digest + key))
        }
        let value = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % modulus
        let digits = String(value)
        let padded = String(repeating: "0", count: 12 - digits.count) + digits
        return stride(from: 0, to: 12, by: 4).map { start in
            let from = padded.index(padded.startIndex, offsetBy: start)
            return String(padded[from ..< padded.index(from, offsetBy: 4)])
        }.joined(separator: " ")
    }
}
