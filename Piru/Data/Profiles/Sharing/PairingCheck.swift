import CryptoKit
import Foundation

/// The check code two paired phones show: thirty digits per public key, in the
/// same order on both phones, so the two people can read them to each other
/// and see that each holds the other's real key.
///
/// Signal's safety-number construction (`NumericFingerprintGenerator`): each
/// key's digits come from 5,200 rounds of SHA-512 over the key and its person
/// id, and each group of five digits is five bytes of the result modulo
/// 100,000. Each key is fingerprinted on its own, so someone who swaps a code
/// in transit has to find a key of their own whose thirty digits match that
/// person's, about 10³⁰ tries of 5,200 hashes each.
nonisolated enum PairingCheck {
    /// One side of a pairing: a public key and the person id its code
    /// carries. Both phones hold the same id for each key (the code's `id`
    /// becomes the paired person's id), which is what lets it be hashed in.
    struct Party: Hashable, Sendable {
        let key: Data
        let id: UUID

        init(key: Data, id: UUID) {
            self.key = key
            self.id = id
        }

        init(_ identity: ShareIdentity) {
            self.init(key: identity.publicKey.rawRepresentation, id: identity.personID)
        }

        init(_ person: PiruPerson) {
            self.init(key: person.publicKey, id: person.id)
        }
    }

    private static let version: UInt16 = 0
    private static let iterations = 5200
    static let groupsPerKey = 6

    /// The check code for a pairing between `a` and `b`: twelve groups of five
    /// digits, the six of one key and then the six of the other, in the order
    /// that sorts first. Swapping the arguments gives the same code.
    static func code(_ a: Party, _ b: Party) -> [String] {
        [fingerprint(a), fingerprint(b)].sorted { $0.joined() < $1.joined() }.flatMap(\.self)
    }

    /// ``code(_:_:)`` away from the main actor: the two fingerprints take
    /// about ten thousand hashes.
    @concurrent
    static func computeCode(_ a: Party, _ b: Party) async -> [String] {
        code(a, b)
    }

    /// Thirty digits for `party`, as six groups of five.
    static func fingerprint(_ party: Party) -> [String] {
        let id = withUnsafeBytes(of: party.id.uuid) { Data($0) }
        var hash = Data([UInt8(version >> 8), UInt8(version & 0xFF)]) + party.key + id
        for _ in 0 ..< iterations {
            hash = Data(SHA512.hash(data: hash + party.key))
        }
        return (0 ..< groupsPerKey).map { group in
            let chunk = hash.dropFirst(group * 5).prefix(5).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let digits = String(chunk % 100_000)
            return String(repeating: "0", count: 5 - digits.count) + digits
        }
    }
}
