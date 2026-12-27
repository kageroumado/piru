import Compression
import CryptoKit
import Foundation

/// Version 1 of the public share wire format: how a snapshot's JSON becomes the padded, sealed
/// blob a share server stores, and back.
///
/// ```
/// frame = uint32_be(len(deflated)) ‖ deflated ‖ zero bytes up to the bucket
/// aad   = UTF8("piru-public-share/1|" + id)
/// wire  = 0x01 ‖ nonce(12) ‖ AES-256-GCM(frame, key, nonce, aad) ‖ tag(16)
/// ```
///
/// A frame is 4096, 16384 or 65536 bytes, so a wire blob has one of three lengths and its size
/// says little about the session inside. Everything here is a pure function of its arguments.
nonisolated enum PublicShareWire {
    /// The frame sizes, smallest first.
    static let buckets = [4096, 16384, 65536]

    /// The most raw-DEFLATE bytes a share holds: the largest bucket less its length prefix.
    static let maxDeflatedBytes = 65532

    /// The most bytes a snapshot's JSON may inflate to.
    static let inflateLimit = 2 << 20

    /// The longest offline link the app offers, in characters.
    static let offlineLinkMaxLength = 6000

    private enum Layout {
        static let version: UInt8 = 0x01
        static let lengthBytes = 4
        static let nonceBytes = 12
        static let tagBytes = 16
        static let keyBytes = 32
        static let aadPrefix = "piru-public-share/1|"
        static let offlinePrefix = "v1:"
        static let sharePath = "/s/"
    }

    nonisolated enum WireError: Error, Equatable {
        /// The snapshot deflates to more than ``PublicShareWire/maxDeflatedBytes``.
        case tooLarge(deflatedBytes: Int)
        /// The id is not 16 base64url characters or the key is not 32 bytes.
        case badLink
        /// The bytes are not a share this key and id open. One case for every reason, so an
        /// error never tells a wrong key from a damaged blob.
        case unreadable
        /// The platform could not compress or seal.
        case sealFailed
    }

    // MARK: Sealing

    /// The wire blob for `json` under a fresh random nonce.
    static func seal(json: Data, id: String, key: Data) throws -> Data {
        try seal(frame: frame(deflate(json)), id: id, key: key, nonce: AES.GCM.Nonce())
    }

    /// The wire blob for a frame under `nonce`. Tests seal a vector with its own nonce through
    /// this; every other caller takes ``seal(json:id:key:)`` and its random one.
    static func seal(frame: Data, id: String, key: Data, nonce: AES.GCM.Nonce) throws -> Data {
        guard PublicShareLink.isShareID(id), key.count == Layout.keyBytes else { throw WireError.badLink }
        guard buckets.contains(frame.count) else { throw WireError.sealFailed }
        do {
            let box = try AES.GCM.seal(frame, using: SymmetricKey(data: key), nonce: nonce, authenticating: aad(for: id))
            // A 12-byte nonce always has a combined form: nonce ‖ ciphertext ‖ tag.
            guard let combined = box.combined else { throw WireError.sealFailed }
            return Data([Layout.version]) + combined
        } catch {
            throw WireError.sealFailed
        }
    }

    /// The snapshot JSON inside `wire`, which only the link's own id and key open.
    static func open(_ wire: Data, id: String, key: Data) throws -> Data {
        guard PublicShareLink.isShareID(id), key.count == Layout.keyBytes else { throw WireError.badLink }
        guard wireLengths.contains(wire.count), wire.first == Layout.version else { throw WireError.unreadable }
        let frame: Data
        do {
            let box = try AES.GCM.SealedBox(combined: Data(wire.dropFirst()))
            frame = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad(for: id))
        } catch {
            throw WireError.unreadable
        }
        guard let json = try RawInflate.inflate(unframe(frame), limit: inflateLimit) else { throw WireError.unreadable }
        return json
    }

    /// The three lengths a wire blob can have.
    static let wireLengths = buckets.map { 1 + Layout.nonceBytes + $0 + Layout.tagBytes }

    // MARK: Framing

    /// `json` as raw DEFLATE.
    static func deflate(_ json: Data) throws -> Data {
        do {
            return try (json as NSData).compressed(using: .zlib) as Data
        } catch {
            throw WireError.sealFailed
        }
    }

    /// The smallest bucket that holds `count` deflated bytes and their length prefix, `nil`
    /// when none does.
    static func bucket(forDeflatedCount count: Int) -> Int? {
        buckets.first { Layout.lengthBytes + count <= $0 }
    }

    /// `deflated` behind its length, zero-padded to its bucket.
    static func frame(_ deflated: Data) throws -> Data {
        guard let bucket = bucket(forDeflatedCount: deflated.count) else {
            throw WireError.tooLarge(deflatedBytes: deflated.count)
        }
        let length = UInt32(deflated.count)
        var frame = Data(capacity: bucket)
        frame.append(contentsOf: [UInt8(length >> 24), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)])
        frame.append(deflated)
        frame.append(Data(count: bucket - frame.count))
        return frame
    }

    /// The deflated bytes a frame holds. The padding after them is ignored.
    static func unframe(_ frame: Data) throws -> Data {
        guard buckets.contains(frame.count) else { throw WireError.unreadable }
        let length = frame.prefix(Layout.lengthBytes).reduce(0) { $0 << 8 | Int($1) }
        guard length <= frame.count - Layout.lengthBytes else { throw WireError.unreadable }
        let start = frame.startIndex + Layout.lengthBytes
        return frame.subdata(in: start ..< start + length)
    }

    private static func aad(for id: String) -> Data {
        Data((Layout.aadPrefix + id).utf8)
    }

    // MARK: Offline link

    /// The link that carries `json` itself in its fragment, `nil` when it would be longer than
    /// ``offlineLinkMaxLength``. Nothing in it is sealed: whoever has the link has the snapshot,
    /// and opening it asks no server for data.
    static func offlineLink(json: Data, base: URL) throws -> URL? {
        let deflated = try deflate(json)
        let text = PublicShareLink.origin(of: base) + Layout.sharePath + "#" + Layout.offlinePrefix
            + PublicShareBase64.encode(deflated)
        guard text.count <= offlineLinkMaxLength else { return nil }
        return URL(string: text)
    }

    /// The snapshot JSON an offline link carries, `nil` for any other link.
    static func json(offlineLink link: URL) -> Data? {
        // `URL.path` drops the trailing slash and reads "/s" here.
        guard link.path(percentEncoded: false) == Layout.sharePath, let fragment = link.fragment,
              fragment.hasPrefix(Layout.offlinePrefix),
              let deflated = PublicShareBase64.decode(String(fragment.dropFirst(Layout.offlinePrefix.count)))
        else { return nil }
        return RawInflate.inflate(deflated, limit: inflateLimit)
    }
}

/// Base64url without padding, read the one way a share server reads it.
nonisolated enum PublicShareBase64 {
    static func encode(_ data: Data) -> String {
        data.base64URLEncoded
    }

    /// The bytes `text` encodes, `nil` unless `text` is their one canonical spelling: no
    /// padding, no space, no `+` or `/`, and no stray bits after the last byte.
    static func decode(_ text: String) -> Data? {
        guard let data = Data(base64URLEncoded: text), data.base64URLEncoded == text else { return nil }
        return data
    }

    /// As ``decode(_:)``, for a value that is exactly `count` bytes.
    static func decode(_ text: String, count: Int) -> Data? {
        guard let data = decode(text), data.count == count else { return nil }
        return data
    }
}

/// The proof of work a share server asks of a create: a decimal counter that makes
/// `SHA-256(challenge ":" id ":" solution)` start with a number of zero bits.
nonisolated enum PublicShareProofOfWork {
    /// The most leading zero bits a server may ask for.
    static let maxBits = 32

    /// The most digits a solution has.
    static let maxSolutionLength = 20

    private enum Search {
        /// Counters tried between two looks at the task's cancellation.
        static let cancellationStride: UInt64 = 4096
    }

    /// A server asked for more than ``maxBits``.
    nonisolated struct TooHard: Error, Equatable {}

    /// The zero bits before the first one bit of `bytes`.
    static func leadingZeroBits(_ bytes: some Sequence<UInt8>) -> Int {
        var count = 0
        for byte in bytes {
            guard byte == 0 else { return count + byte.leadingZeroBitCount }
            count += 8
        }
        return count
    }

    /// Whether `solution` is 1 to 20 ASCII digits whose digest reaches `bits` for this
    /// challenge and this id.
    static func isSolved(challenge: String, id: String, solution: String, bits: Int) -> Bool {
        let digits = Array(solution.utf8)
        guard (1 ... maxSolutionLength).contains(digits.count),
              digits.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
        else { return false }
        return leadingZeroBits(SHA256.hash(data: Data("\(challenge):\(id):\(solution)".utf8))) >= bits
    }

    /// The smallest counter that solves `challenge` for `id`, about 2^`bits` hashes away. Runs
    /// off the caller's actor and ends with `CancellationError` when its task is cancelled.
    @concurrent
    static func solve(challenge: String, id: String, bits: Int) async throws -> String {
        guard (0 ... maxBits).contains(bits) else { throw TooHard() }
        var prefix = SHA256()
        prefix.update(data: Data("\(challenge):\(id):".utf8))
        var digits = [UInt8](repeating: 0, count: maxSolutionLength)
        var counter: UInt64 = 0
        while true {
            if counter % Search.cancellationStride == 0 { try Task.checkCancellation() }
            var start = digits.count
            var value = counter
            repeat {
                start -= 1
                digits[start] = UInt8(ascii: "0") + UInt8(value % 10)
                value /= 10
            } while value > 0
            var hasher = prefix
            hasher.update(data: digits[start...])
            if leadingZeroBits(hasher.finalize()) >= bits { return String(counter) }
            counter &+= 1
        }
    }
}
