import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("Sync relay: sealed envelopes")
struct SyncSealedEnvelopeTests {
    private func identity() throws -> SyncIdentity {
        try SyncIdentity.load(from: InMemorySecretStorage())
    }

    private func seal(_ payload: Data, from sender: SyncIdentity, to recipients: [SyncIdentity]) throws -> Data {
        try SyncSealedEnvelope.seal(
            payload, from: sender, to: recipients.map { ($0.device, $0.agreementKey.publicKey) },
        )
    }

    private func open(_ data: Data, as identity: SyncIdentity, knowing senders: [SyncIdentity]) throws -> (payload: Data, sender: SyncDeviceID) {
        try SyncSealedEnvelope.open(data, with: identity) { device in
            senders.first { $0.device == device }?.agreementKey.publicKey
        }
    }

    private static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }

    /// Where the body starts and how long it is, read the way the layout lays it out.
    private static func bodyRange(_ data: Data) -> Range<Int> {
        let count = Int(data[25])
        let lengthAt = 26 + count * 96
        let length = data[lengthAt ..< lengthAt + 4].reduce(0) { $0 << 8 | Int($1) }
        return lengthAt + 4 ..< lengthAt + 4 + length
    }

    @Test(arguments: [1, 2, 10])
    func `Every recipient opens the payload and learns the sender`(recipients count: Int) throws {
        let sender = try identity()
        let recipients = try (0 ..< count).map { _ in try identity() }
        let payload = Data("a signed batch, as the engine sealed it".utf8)
        let sealed = try seal(payload, from: sender, to: recipients)
        #expect(SyncSealedEnvelope.buckets.contains(sealed.count))
        #expect(try SyncSealedEnvelope.header(of: sealed) == .init(sender: sender.device, recipients: recipients.map(\.device)))
        for recipient in recipients {
            let opened = try open(sealed, as: recipient, knowing: [sender])
            #expect(opened.payload == payload)
            #expect(opened.sender == sender.device)
        }
    }

    @Test
    func `A device the envelope does not name cannot open it`() throws {
        let sender = try identity(), recipient = try identity(), stranger = try identity()
        let sealed = try seal(Data("for one device".utf8), from: sender, to: [recipient])
        #expect(throws: SyncSealedEnvelope.OpenError.notForThisDevice) {
            try open(sealed, as: stranger, knowing: [sender])
        }
    }

    @Test
    func `A sender this device holds no key for waits`() throws {
        let sender = try identity(), recipient = try identity()
        let sealed = try seal(Data("early".utf8), from: sender, to: [recipient])
        #expect(throws: SyncSealedEnvelope.OpenError.unknownSender) {
            try open(sealed, as: recipient, knowing: [])
        }
    }

    @Test
    func `A sender claiming another device's id fails the seal`() throws {
        let sender = try identity(), recipient = try identity(), impostor = try identity()
        let sealed = try seal(Data("from the impostor".utf8), from: impostor, to: [recipient])
        var relabeled = sealed
        relabeled.replaceSubrange(9 ..< 25, with: sender.device.bytes)
        #expect(throws: SyncSealedEnvelope.OpenError.damaged) {
            try open(relabeled, as: recipient, knowing: [sender, impostor])
        }
    }

    @Test
    func `Changing any byte of the header, a wrap or the body fails for the device it reaches`() throws {
        let sender = try identity(), first = try identity(), second = try identity()
        let sealed = try seal(Data("tamper with me".utf8), from: sender, to: [first, second])
        let end = Self.bodyRange(sealed).upperBound
        // The second wrap's HPKE bytes: a change there fails the second device and leaves the
        // first device's own wrap and the body whole, the same as a relay dropping the copy.
        let secondWrap = 26 + 96 + 16 ..< 26 + 2 * 96
        for index in 0 ..< end {
            var tampered = sealed
            tampered[index] ^= 0x01
            if secondWrap.contains(index) {
                #expect(throws: SyncSealedEnvelope.OpenError.damaged, "byte \(index)") {
                    try open(tampered, as: second, knowing: [sender])
                }
                #expect(throws: Never.self, "byte \(index)") { try open(tampered, as: first, knowing: [sender]) }
            } else {
                #expect(throws: (any Error).self, "byte \(index)") {
                    try open(tampered, as: first, knowing: [sender, first, second])
                }
            }
        }
    }

    @Test
    func `Padding that is not zero, a cut or an extension is refused`() throws {
        let sender = try identity(), recipient = try identity()
        let sealed = try seal(Data("padded".utf8), from: sender, to: [recipient])
        let end = Self.bodyRange(sealed).upperBound
        for index in [end, (end + sealed.count) / 2, sealed.count - 1] {
            var tampered = sealed
            tampered[index] = 1
            #expect(throws: SyncSealedEnvelope.OpenError.malformed) { try open(tampered, as: recipient, knowing: [sender]) }
        }
        #expect(throws: SyncSealedEnvelope.OpenError.malformed) {
            try open(sealed.dropLast(), as: recipient, knowing: [sender])
        }
        #expect(throws: SyncSealedEnvelope.OpenError.malformed) {
            try open(sealed + Data(count: 4096 - sealed.count + 1), as: recipient, knowing: [sender])
        }
    }

    @Test
    func `An unknown version or magic is refused before anything opens`() throws {
        let sender = try identity(), recipient = try identity()
        let sealed = try seal(Data("v1".utf8), from: sender, to: [recipient])
        var newer = sealed
        newer[8] = 2
        #expect(throws: SyncSealedEnvelope.OpenError.unsupportedVersion) { try SyncSealedEnvelope.header(of: newer) }
        var other = sealed
        other[0] = UInt8(ascii: "Q")
        #expect(throws: SyncSealedEnvelope.OpenError.malformed) { try SyncSealedEnvelope.header(of: other) }
        var noRecipients = sealed
        noRecipients[25] = 0
        #expect(throws: SyncSealedEnvelope.OpenError.malformed) { try SyncSealedEnvelope.header(of: noRecipients) }
    }

    @Test
    func `A recipient cannot seal another body under the key it learned`() throws {
        let sender = try identity(), mallory = try identity(), victim = try identity()
        let sealed = try seal(Data("dose: 10 mg".utf8), from: sender, to: [mallory, victim])
        let body = Self.bodyRange(sealed)

        // Mallory opens her own wrap by hand and learns the content key.
        let malloryWrap = 26
        var hpke = try HPKE.Recipient(
            privateKey: mallory.agreementKey, ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: Data("glass.kagerou.piru.sync.envelope.v1".utf8),
            encapsulatedKey: sealed[malloryWrap + 16 ..< malloryWrap + 48],
            authenticatedBy: sender.agreementKey.publicKey,
        )
        let key = try SymmetricKey(data: hpke.open(
            sealed[malloryWrap + 48 ..< malloryWrap + 96], authenticating: Data(SHA256.hash(data: sealed[body])),
        ))

        // She seals a body of her own, the same length, under that key and the same header, and
        // passes it on beside the wrap the sender made for the victim.
        var aad = Data(sealed[0 ..< 26])
        aad.append(sealed[26 ..< 42])
        aad.append(sealed[122 ..< 138])
        aad.append(sealed[body.lowerBound - 4 ..< body.lowerBound])
        aad.append(contentsOf: [0, 0, 0x04, 0])
        let forgedPlain = Data(repeating: 0x41, count: body.count - 28)
        let forgedBody = try ChaChaPoly.seal(forgedPlain, using: key, authenticating: aad).combined
        #expect(forgedBody.count == body.count)
        // The forgery is right in every part but the wrap's binding: the associated data rebuilt
        // here opens the sender's body.
        #expect((try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: sealed[body]), using: key, authenticating: aad)) != nil)
        var forged = sealed
        forged.replaceSubrange(body, with: forgedBody)
        #expect(throws: SyncSealedEnvelope.OpenError.damaged) {
            try open(forged, as: victim, knowing: [sender])
        }
    }

    @Test
    func `Buckets are exact at their edges`() {
        #expect(SyncSealedEnvelope.buckets == [1024, 4096, 16384, 65536, 262_144, 1_048_576])
        #expect(SyncSealedEnvelope.bucket(for: 1) == 1024)
        #expect(SyncSealedEnvelope.bucket(for: 1024) == 1024)
        #expect(SyncSealedEnvelope.bucket(for: 1025) == 4096)
        #expect(SyncSealedEnvelope.bucket(for: 262_145) == 1_048_576)
        #expect(SyncSealedEnvelope.bucket(for: 1_048_576) == 1_048_576)
        #expect(SyncSealedEnvelope.bucket(for: 1_048_577) == nil)
        #expect(SyncSealedEnvelope.overhead(recipients: 1) == 8 + 1 + 16 + 1 + 96 + 4 + 12 + 16)
    }

    @Test(arguments: [10, 2000, 10000, 40000, 200_000, 900_000])
    func `An envelope fills exactly the smallest bucket it fits`(size: Int) throws {
        let sender = try identity(), recipient = try identity()
        let payload = Self.random(size)
        let compressed = try (payload as NSData).compressed(using: .zlib) as Data
        let sealed = try seal(payload, from: sender, to: [recipient])
        #expect(sealed.count == SyncSealedEnvelope.bucket(for: SyncSealedEnvelope.overhead(recipients: 1) + compressed.count))
        #expect(try open(sealed, as: recipient, knowing: [sender]).payload == payload)
    }

    @Test
    func `A payload past the largest bucket is refused for the caller to split`() throws {
        let sender = try identity(), recipient = try identity()
        #expect(throws: SyncSealedEnvelope.SealError.tooLarge) {
            try seal(Self.random(SyncSealedEnvelope.maxBytes), from: sender, to: [recipient])
        }
        #expect(throws: SyncSealedEnvelope.SealError.tooLarge) {
            try seal(Data(count: SyncSealedEnvelope.maxPayloadBytes + 1), from: sender, to: [recipient])
        }
        let compressible = Data(count: SyncSealedEnvelope.maxPayloadBytes)
        let sealed = try seal(compressible, from: sender, to: [recipient])
        #expect(try open(sealed, as: recipient, knowing: [sender]).payload == compressible)
    }

    @Test
    func `Recipient lists are checked`() throws {
        let sender = try identity(), recipient = try identity()
        #expect(throws: SyncSealedEnvelope.SealError.noRecipients) { try seal(Data([1]), from: sender, to: []) }
        #expect(throws: SyncSealedEnvelope.SealError.duplicateRecipient) {
            try seal(Data([1]), from: sender, to: [recipient, recipient])
        }
        let many = try (0 ... SyncSealedEnvelope.maxRecipients).map { _ in try identity() }
        #expect(throws: SyncSealedEnvelope.SealError.tooManyRecipients) { try seal(Data([1]), from: sender, to: many) }
    }
}
