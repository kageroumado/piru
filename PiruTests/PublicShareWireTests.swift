import CryptoKit
import Foundation
import Testing
@testable import Piru

/// The public link's wire format against the share server's own vectors
/// (`PiruTests/Fixtures/public-share-vectors.json`, copied from piru-shares), and the rules a
/// link, a manage token and a proof of work are read by.
@Suite("Public links: wire format")
struct PublicShareWireTests {
    // MARK: Fixtures

    private struct VectorFile: Decodable {
        struct Seal: Decodable {
            let name: String
            let id: String
            let manageTokenBase64URL: String
            let key: String
            let nonceHex: String
            let link: String
            let json: String
            let deflatedBase64: String
            let bucket: Int
            let wireLength: Int
            let wireSHA256: String
            let wireBase64: String
        }

        struct Manage: Decodable {
            let tokenBase64URL: String
            let id: String
            let hashHex: String
        }

        struct ProofOfWork: Decodable {
            let challenge: String
            let id: String
            let bits: Int
            let solution: String
            let digestHex: String
        }

        struct Offline: Decodable {
            let json: String
            let link: String
        }

        let aadPrefix: String
        let buckets: [Int]
        let wireLengths: [Int]
        let seal: [Seal]
        let manage: Manage
        let pow: ProofOfWork
        let offline: Offline
    }

    private static func fixture(file: StaticString = #filePath) throws -> VectorFile {
        let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            .appending(path: "Fixtures").appending(path: "public-share-vectors.json")
        return try JSONDecoder().decode(VectorFile.self, from: Data(contentsOf: url))
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(hex: String) throws -> Data {
        try #require(hex.count.isMultiple(of: 2))
        var data = Data()
        var rest = Substring(hex)
        while !rest.isEmpty {
            try data.append(#require(UInt8(rest.prefix(2), radix: 16)))
            rest = rest.dropFirst(2)
        }
        return data
    }

    /// JSON whose deflated form is about half its `randomBytes` in hex: random hex does not
    /// compress below four bits a character.
    private static func json(randomBytes count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        let filler = Self.hex((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        return Data(#"{"v":1,"filler":"\#(filler)"}"#.utf8)
    }

    private static let key = Data(repeating: 7, count: 32)
    private static let id = "AAECAwQFBgcICQoL"

    // MARK: Vectors

    @Test
    func `The sizes match the server's`() throws {
        let vectors = try Self.fixture()
        #expect(PublicShareWire.buckets == vectors.buckets)
        #expect(PublicShareWire.wireLengths == vectors.wireLengths)
    }

    @Test
    func `Each vector opens to its JSON, and sealing its frame under its nonce gives its bytes`() throws {
        let vectors = try Self.fixture()
        #expect(vectors.aadPrefix == "piru-public-share/1|")
        for vector in vectors.seal {
            let key = try #require(PublicShareBase64.decode(vector.key, count: 32))
            let wire = try #require(Data(base64Encoded: vector.wireBase64))
            #expect(wire.count == vector.wireLength, "\(vector.name)")
            #expect(Self.hex(SHA256.hash(data: wire)) == vector.wireSHA256, "\(vector.name)")

            let json = try PublicShareWire.open(wire, id: vector.id, key: key)
            #expect(json == Data(vector.json.utf8), "\(vector.name)")

            let deflated = try #require(Data(base64Encoded: vector.deflatedBase64))
            #expect(PublicShareWire.bucket(forDeflatedCount: deflated.count) == vector.bucket, "\(vector.name)")
            let nonce = try AES.GCM.Nonce(data: Self.bytes(hex: vector.nonceHex))
            let sealed = try PublicShareWire.seal(frame: PublicShareWire.frame(deflated), id: vector.id, key: key, nonce: nonce)
            #expect(sealed == wire, "\(vector.name)")

            let link = try #require(URL(string: vector.link))
            #expect(PublicShareLink.parts(of: link) == PublicShareLink.Parts(id: vector.id, key: key), "\(vector.name)")
            #expect(PublicShareLink.url(base: PublicShareServer.piru.base, id: vector.id, key: key) == link, "\(vector.name)")
        }
    }

    @Test
    func `Changing any one byte of a vector's wire, or its id, makes it unreadable`() throws {
        let vectors = try Self.fixture()
        for vector in vectors.seal {
            let key = try #require(PublicShareBase64.decode(vector.key, count: 32))
            let wire = try #require(Data(base64Encoded: vector.wireBase64))
            // The version byte, the whole nonce, a stride through the ciphertext, and the whole tag.
            let positions = Array(0 ..< 13) + Array(stride(from: 13, to: wire.count - 16, by: 97)) + Array(wire.count - 16 ..< wire.count)
            for position in positions {
                var mutated = wire
                mutated[position] ^= 0x01
                #expect(throws: PublicShareWire.WireError.unreadable, "\(vector.name) byte \(position)") {
                    try PublicShareWire.open(mutated, id: vector.id, key: key)
                }
            }
            for position in vector.id.indices {
                var id = vector.id
                let replacement: Character = id[position] == "A" ? "B" : "A"
                id.replaceSubrange(position ... position, with: [replacement])
                #expect(throws: PublicShareWire.WireError.unreadable, "\(vector.name) id \(id)") {
                    try PublicShareWire.open(wire, id: id, key: key)
                }
            }
            var otherKey = key
            otherKey[0] ^= 0x01
            #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.open(wire, id: vector.id, key: otherKey) }
            #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.open(wire.dropLast(), id: vector.id, key: key) }
        }
    }

    @Test
    func `A manage token names the id its share lives at, and travels as base64url`() throws {
        let vectors = try Self.fixture()
        let token = try #require(PublicShareBase64.decode(vectors.manage.tokenBase64URL, count: 32))
        #expect(PublicShareLink.shareID(for: token) == vectors.manage.id)
        #expect(PublicShareLink.bearer(token) == vectors.manage.tokenBase64URL)
        for vector in vectors.seal {
            let token = try #require(PublicShareBase64.decode(vector.manageTokenBase64URL, count: 32))
            #expect(PublicShareLink.shareID(for: token) == vector.id, "\(vector.name)")
        }
    }

    @Test
    func `The offline vector's link reads back to its JSON`() throws {
        let offline = try Self.fixture().offline
        let link = try #require(URL(string: offline.link))
        #expect(PublicShareWire.json(offlineLink: link) == Data(offline.json.utf8))
        // An offline link is no stored share: it has no id to take apart.
        #expect(PublicShareLink.parts(of: link) == nil)
    }

    // MARK: Sealing

    @Test(arguments: [(1000, 0), (10000, 1), (50000, 2)])
    func `A snapshot seals into the bucket its size needs and opens again`(randomBytes: Int, bucket: Int) throws {
        let json = Self.json(randomBytes: randomBytes)
        let wire = try PublicShareWire.seal(json: json, id: Self.id, key: Self.key)
        #expect(wire.count == PublicShareWire.wireLengths[bucket])
        #expect(wire.first == 0x01)
        #expect(try PublicShareWire.open(wire, id: Self.id, key: Self.key) == json)
    }

    @Test
    func `Two seals of one snapshot share no nonce`() throws {
        let json = Data(#"{"v":1}"#.utf8)
        let one = try PublicShareWire.seal(json: json, id: Self.id, key: Self.key)
        let two = try PublicShareWire.seal(json: json, id: Self.id, key: Self.key)
        #expect(one[1 ..< 13] != two[1 ..< 13])
        #expect(one != two)
    }

    @Test
    func `A snapshot too large for the largest bucket is refused with its size`() {
        let json = Self.json(randomBytes: 200_000)
        let error = #expect(throws: PublicShareWire.WireError.self) {
            try PublicShareWire.seal(json: json, id: Self.id, key: Self.key)
        }
        guard case let .tooLarge(deflatedBytes) = error else {
            Issue.record("refused as \(String(describing: error))")
            return
        }
        #expect(deflatedBytes > PublicShareWire.maxDeflatedBytes)
        #expect(PublicShareWire.bucket(forDeflatedCount: PublicShareWire.maxDeflatedBytes) == 65536)
        #expect(PublicShareWire.bucket(forDeflatedCount: PublicShareWire.maxDeflatedBytes + 1) == nil)
    }

    @Test
    func `A share that inflates past two MiB is unreadable`() throws {
        let json = Data(repeating: UInt8(ascii: "a"), count: 3 << 20)
        let wire = try PublicShareWire.seal(json: json, id: Self.id, key: Self.key)
        #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.open(wire, id: Self.id, key: Self.key) }
    }

    @Test
    func `A frame whose length runs past its bucket is unreadable`() {
        var frame = Data(count: 4096)
        frame[0] = 0xFF
        #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.unframe(frame) }
        #expect(throws: PublicShareWire.WireError.unreadable) { try PublicShareWire.unframe(Data(count: 4095)) }
    }

    // MARK: Offline links

    @Test
    func `An offline link carries its snapshot and nothing else`() throws {
        let json = Data(#"{"v":1,"kind":"piru-public-session","title":"A night in"}"#.utf8)
        let link = try #require(try PublicShareWire.offlineLink(json: json, base: PublicShareServer.piru.base))
        #expect(link.absoluteString.hasPrefix("https://piruapp.com/s/#v1:"))
        #expect(link.query == nil)
        #expect(PublicShareWire.json(offlineLink: link) == json)
    }

    @Test
    func `A snapshot whose offline link would pass 6,000 characters gets none`() throws {
        let json = Self.json(randomBytes: 6000)
        #expect(try PublicShareWire.offlineLink(json: json, base: PublicShareServer.piru.base) == nil)
    }

    // MARK: Ids, keys and links

    @Test
    func `An id is 16 base64url characters`() {
        #expect(PublicShareLink.isShareID(Self.id))
        #expect(PublicShareLink.isShareID(PublicShareLink.shareID(for: PublicShareLink.newManageToken())))
        #expect(!PublicShareLink.isShareID("AAECAwQFBgcICQo"))
        #expect(!PublicShareLink.isShareID("AAECAwQFBgcICQoLM"))
        #expect(!PublicShareLink.isShareID("AAECAwQFBgcICQo+"))
        #expect(!PublicShareLink.isShareID("AAECAwQFBgcICQo="))
        #expect(PublicShareLink.shareID(for: PublicShareLink.newManageToken()) != PublicShareLink.shareID(for: PublicShareLink.newManageToken()))
        #expect(PublicShareLink.newKey().count == 32)
        #expect(PublicShareLink.newManageToken().count == 32)
    }

    @Test
    func `A link is taken apart only when its id and key have their exact shapes`() throws {
        let key = try #require(PublicShareBase64.decode("EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk", count: 32))
        let good = "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk"
        let goodURL = try #require(URL(string: good))
        #expect(PublicShareLink.parts(of: goodURL) == PublicShareLink.Parts(id: Self.id, key: key))
        for bad in [
            // A short id, a long id.
            "https://piruapp.com/s/AAECAwQFBgcICQo#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk",
            "https://piruapp.com/s/AAECAwQFBgcICQoLM#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk",
            // A 31-byte key, a 33-byte key.
            "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4g",
            "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4unw",
            // Padding, stray bits after the last byte, the standard alphabet.
            "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk=",
            "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4ul",
            "https://piruapp.com/s/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL/GzdTb4uk",
            // No key, a query, another path.
            "https://piruapp.com/s/AAECAwQFBgcICQoL",
            "https://piruapp.com/s/AAECAwQFBgcICQoL?x=1#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk",
            "https://piruapp.com/x/AAECAwQFBgcICQoL#EBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL_GzdTb4uk",
        ] {
            guard let url = URL(string: bad) else { continue }
            #expect(PublicShareLink.parts(of: url) == nil, "\(bad)")
        }
        #expect(PublicShareLink.url(base: PublicShareServer.piru.base, id: "short", key: key) == nil)
        #expect(PublicShareLink.url(base: PublicShareServer.piru.base, id: Self.id, key: key.dropLast()) == nil)
    }

    @Test
    func `A stored row is well formed only with an id, two 32-byte secrets and a server this build names`() {
        let key = Data(repeating: 1, count: 32)
        let token = Data(repeating: 2, count: 32)
        #expect(PublicShareLink.isWellFormed(shareID: Self.id, key: key, manageToken: token, host: "piruapp.com"))
        #expect(!PublicShareLink.isWellFormed(shareID: "short", key: key, manageToken: token, host: "piruapp.com"))
        #expect(!PublicShareLink.isWellFormed(shareID: Self.id, key: key.dropLast(), manageToken: token, host: "piruapp.com"))
        #expect(!PublicShareLink.isWellFormed(shareID: Self.id, key: key, manageToken: token + [0], host: "piruapp.com"))
        #expect(!PublicShareLink.isWellFormed(shareID: Self.id, key: key, manageToken: token, host: "https://piruapp.com"))
        #expect(!PublicShareLink.isWellFormed(shareID: Self.id, key: key, manageToken: token, host: ""))
    }

    // MARK: Proof of work

    @Test
    func `The vector's solution reaches its bits, and the solver finds the same counter`() async throws {
        let pow = try Self.fixture().pow
        #expect(PublicShareProofOfWork.isSolved(challenge: pow.challenge, id: pow.id, solution: pow.solution, bits: pow.bits))
        let digest = SHA256.hash(data: Data("\(pow.challenge):\(pow.id):\(pow.solution)".utf8))
        #expect(Self.hex(digest) == pow.digestHex)
        #expect(PublicShareProofOfWork.leadingZeroBits(digest) >= pow.bits)
        let solved = try await PublicShareProofOfWork.solve(challenge: pow.challenge, id: pow.id, bits: pow.bits)
        #expect(solved == pow.solution)
    }

    @Test
    func `A solution is one to twenty digits`() throws {
        let pow = try Self.fixture().pow
        #expect(!PublicShareProofOfWork.isSolved(challenge: pow.challenge, id: pow.id, solution: "", bits: 0))
        #expect(!PublicShareProofOfWork.isSolved(challenge: pow.challenge, id: pow.id, solution: "+21074", bits: 0))
        #expect(!PublicShareProofOfWork.isSolved(challenge: pow.challenge, id: pow.id, solution: String(repeating: "1", count: 21), bits: 0))
        #expect(PublicShareProofOfWork.isSolved(challenge: pow.challenge, id: pow.id, solution: "0", bits: 0))
    }

    @Test
    func `More bits than the solver searches for are refused at once`() async {
        await #expect(throws: PublicShareProofOfWork.TooHard.self) {
            try await PublicShareProofOfWork.solve(challenge: "c", id: Self.id, bits: PublicShareProofOfWork.maxBits + 1)
        }
    }

    @Test
    func `A cancelled search stops`() async {
        let search = Task { try await PublicShareProofOfWork.solve(challenge: "c", id: Self.id, bits: PublicShareProofOfWork.maxBits) }
        search.cancel()
        await #expect(throws: CancellationError.self) { try await search.value }
    }
}
