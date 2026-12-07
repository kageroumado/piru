import Compression
import CryptoKit
import Foundation

/// One payload sealed for a set of devices, as the relay carries it (relay protocol v1,
/// `Specs/sync-relay-protocol.md`, "Envelope"). The relay stores these bytes and never parses them.
///
/// ```
/// "PIRUSYNC" | version u8 = 1 | sender device id (16) | recipient count u8 |
/// per recipient: device id (16), HPKE enc (32), sealed content key (48) |
/// body length u32 BE | nonce (12) | ChaChaPoly ciphertext + tag | zero padding to the bucket
/// ```
///
/// - The body is the payload compressed (zlib) and sealed with ChaChaPoly under a random content
///   key. Its associated data is the header with each wrap's HPKE bytes left out (magic, version,
///   sender, count, every recipient's device id, body length), then the padded length as u32 BE.
/// - The content key is sealed to each recipient with HPKE auth mode from the sender's X25519 key,
///   authenticating SHA-256 of the sealed body (nonce, ciphertext and tag). Every recipient learns
///   the content key; that hash stops one of them sealing a body of their own under it for another.
/// - A wrap's HPKE bytes stay out of the body's associated data because each wrap authenticates
///   the body: the two cannot cover each other. A changed wrap fails its own HPKE open, so it
///   costs only the device it was for that copy, as a relay dropping it would.
/// - The body length is in the header because the ciphertext's end cannot be read from the
///   padding: a tag may end in zero bytes.
nonisolated enum SyncSealedEnvelope {
    enum SealError: Error, Equatable {
        /// The compressed payload does not fit the largest bucket; the caller splits it.
        case tooLarge
        case noRecipients
        case tooManyRecipients
        case duplicateRecipient
    }

    enum OpenError: Error, Equatable {
        /// The bytes are no sync envelope: wrong magic, a length outside the buckets, a field
        /// running past the end, a repeated recipient, or padding that is not zero.
        case malformed
        /// A version this build does not read.
        case unsupportedVersion
        /// No wrap names this device.
        case notForThisDevice
        /// The sender is a device whose key this one does not hold yet.
        case unknownSender
        /// A seal failed: a changed byte, or a sender that does not hold its key.
        case damaged
    }

    /// The parts of an envelope read before anything is opened.
    struct Header: Equatable, Sendable {
        let sender: SyncDeviceID
        let recipients: [SyncDeviceID]
    }

    static let magic = Data("PIRUSYNC".utf8)
    static let version: UInt8 = 1
    private static let info = Data("glass.kagerou.piru.sync.envelope.v1".utf8)
    private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    /// The sizes an envelope is padded to: 1, 4, 16, 64, 256 and 1024 KiB.
    static let buckets = [1, 4, 16, 64, 256, 1024].map { $0 * 1024 }
    /// The largest envelope. A payload that cannot fit it after compression is refused.
    static let maxBytes = 1024 * 1024
    /// The most recipients one envelope names, as many as the relay takes in one send.
    static let maxRecipients = 32
    /// The most a body may inflate to. Anyone holding a device's public key can seal to it, so
    /// the inflated size is capped before it is believed.
    static let maxPayloadBytes = SyncEngine.maxEnvelopeBytes

    private static let idBytes = 16
    private static let encBytes = 32
    private static let sealedKeyBytes = 48
    private static let wrapBytes = idBytes + encBytes + sealedKeyBytes
    private static let nonceBytes = 12
    private static let tagBytes = 16

    /// The bytes an envelope to `recipients` devices spends besides its compressed payload.
    static func overhead(recipients: Int) -> Int {
        magic.count + 1 + idBytes + 1 + recipients * wrapBytes + 4 + nonceBytes + tagBytes
    }

    /// The bucket an envelope of `length` bytes is padded to, or `nil` past the largest.
    static func bucket(for length: Int) -> Int? {
        buckets.first { $0 >= length }
    }

    // MARK: Sealing

    /// Seals `payload` from `sender` to each of `recipients`, padded to its bucket. Throws
    /// ``SealError/tooLarge`` when the compressed payload would not fit ``maxBytes``, or the
    /// payload is larger than a recipient inflates (``maxPayloadBytes``).
    static func seal(
        _ payload: Data,
        from sender: SyncIdentity,
        to recipients: [(device: SyncDeviceID, key: Curve25519.KeyAgreement.PublicKey)],
    ) throws -> Data {
        guard !recipients.isEmpty else { throw SealError.noRecipients }
        guard recipients.count <= maxRecipients else { throw SealError.tooManyRecipients }
        guard Set(recipients.map(\.device)).count == recipients.count else { throw SealError.duplicateRecipient }
        guard payload.count <= maxPayloadBytes else { throw SealError.tooLarge }
        let compressed = try (payload as NSData).compressed(using: .zlib) as Data
        guard let padded = bucket(for: overhead(recipients: recipients.count) + compressed.count) else {
            throw SealError.tooLarge
        }
        let bodyLength = UInt32(nonceBytes + compressed.count + tagBytes)

        let contentKey = SymmetricKey(size: .bits256)
        let aad = bodyAAD(
            sender: sender.device, recipients: recipients.map(\.device), bodyLength: bodyLength, padded: padded,
        )
        let body = try ChaChaPoly.seal(compressed, using: contentKey, authenticating: aad).combined
        let keyAAD = Data(SHA256.hash(data: body))
        let keyBytes = contentKey.withUnsafeBytes { Data($0) }

        var out = magic
        out.append(version)
        out.append(sender.device.bytes)
        out.append(UInt8(recipients.count))
        for recipient in recipients {
            var hpke = try HPKE.Sender(
                recipientKey: recipient.key, ciphersuite: suite, info: info, authenticatedBy: sender.agreementKey,
            )
            let sealedKey = try hpke.seal(keyBytes, authenticating: keyAAD)
            out.append(recipient.device.bytes)
            out.append(hpke.encapsulatedKey)
            out.append(sealedKey)
        }
        out.appendBigEndian(bodyLength)
        out.append(body)
        out.append(Data(count: padded - out.count))
        return out
    }

    // MARK: Opening

    /// The sender and recipients of `data`, after every length, the version and the padding check
    /// out. Nothing is opened.
    static func header(of data: Data) throws -> Header {
        try Parsed(data).header
    }

    /// The payload of `data` and the device that sealed it, opened with `identity`.
    /// `senderKey` answers the X25519 key of the device the header names as sender, or `nil`
    /// when that device is unknown here (``OpenError/unknownSender``).
    static func open(
        _ data: Data,
        with identity: SyncIdentity,
        senderKey: (SyncDeviceID) -> Curve25519.KeyAgreement.PublicKey?,
    ) throws -> (payload: Data, sender: SyncDeviceID) {
        let parsed = try Parsed(data)
        guard let wrap = parsed.wraps.first(where: { $0.device == identity.device }) else {
            throw OpenError.notForThisDevice
        }
        guard let key = senderKey(parsed.header.sender) else { throw OpenError.unknownSender }
        let aad = bodyAAD(
            sender: parsed.header.sender, recipients: parsed.header.recipients,
            bodyLength: UInt32(parsed.body.count), padded: data.count,
        )
        let compressed: Data
        do {
            var hpke = try HPKE.Recipient(
                privateKey: identity.agreementKey, ciphersuite: suite, info: info,
                encapsulatedKey: wrap.enc, authenticatedBy: key,
            )
            let keyBytes = try hpke.open(wrap.sealedKey, authenticating: Data(SHA256.hash(data: parsed.body)))
            guard keyBytes.count == 32 else { throw OpenError.damaged }
            let box = try ChaChaPoly.SealedBox(combined: parsed.body)
            compressed = try ChaChaPoly.open(box, using: SymmetricKey(data: keyBytes), authenticating: aad)
        } catch {
            throw OpenError.damaged
        }
        guard let payload = inflate(compressed, limit: maxPayloadBytes) else { throw OpenError.damaged }
        return (payload, parsed.header.sender)
    }

    // MARK: Parts

    private static func bodyAAD(sender: SyncDeviceID, recipients: [SyncDeviceID], bodyLength: UInt32, padded: Int) -> Data {
        var aad = magic
        aad.append(version)
        aad.append(sender.bytes)
        aad.append(UInt8(recipients.count))
        for recipient in recipients {
            aad.append(recipient.bytes)
        }
        aad.appendBigEndian(bodyLength)
        aad.appendBigEndian(UInt32(padded))
        return aad
    }

    private struct Wrap {
        let device: SyncDeviceID
        let enc: Data
        let sealedKey: Data
    }

    /// An envelope's fields, read strictly: every length is checked against what is left, and
    /// everything after the body must be zero.
    private struct Parsed {
        let header: Header
        let wraps: [Wrap]
        /// Nonce, ciphertext and tag.
        let body: Data

        init(_ data: Data) throws {
            let bytes = [UInt8](data)
            guard buckets.contains(bytes.count) else { throw OpenError.malformed }
            var reader = ByteReader(bytes: bytes)
            guard try reader.take(magic.count) == [UInt8](magic) else { throw OpenError.malformed }
            guard try reader.take(1)[0] == version else { throw OpenError.unsupportedVersion }
            let sender = try SyncDeviceID(bytes: reader.take(idBytes))
            let count = try Int(reader.take(1)[0])
            guard (1 ... maxRecipients).contains(count) else { throw OpenError.malformed }
            var wraps: [Wrap] = []
            for _ in 0 ..< count {
                try wraps.append(Wrap(
                    device: SyncDeviceID(bytes: reader.take(idBytes)),
                    enc: Data(reader.take(encBytes)), sealedKey: Data(reader.take(sealedKeyBytes)),
                ))
            }
            guard Set(wraps.map(\.device)).count == wraps.count else { throw OpenError.malformed }
            let length = try reader.take(4).reduce(0) { $0 << 8 | Int($1) }
            guard length >= nonceBytes + tagBytes else { throw OpenError.malformed }
            let body = try Data(reader.take(length))
            guard reader.rest.allSatisfy({ $0 == 0 }) else { throw OpenError.malformed }
            header = Header(sender: sender, recipients: wraps.map(\.device))
            self.wraps = wraps
            self.body = body
        }
    }

    private struct ByteReader {
        let bytes: [UInt8]
        var offset = 0

        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - offset else { throw OpenError.malformed }
            defer { offset += count }
            return Array(bytes[offset ..< offset + count])
        }

        var rest: ArraySlice<UInt8> {
            bytes[offset...]
        }
    }

    /// Raw-deflate `data` into at most `limit` bytes; `nil` when it is empty, malformed, or would
    /// inflate past `limit`.
    private static func inflate(_ data: Data, limit: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        var output = Data(count: limit + 1)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                guard let out = destination.bindMemory(to: UInt8.self).baseAddress,
                      let input = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(out, limit + 1, input, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written <= limit else { return nil }
        output.count = written
        return output
    }
}

nonisolated extension SyncDeviceID {
    /// The id's 16 UUID bytes, in order.
    var bytes: Data {
        withUnsafeBytes(of: rawValue.uuid) { Data($0) }
    }

    init(bytes: some Collection<UInt8>) throws {
        let array = [UInt8](bytes)
        guard array.count == 16 else { throw SyncSealedEnvelope.OpenError.malformed }
        self.init(UUID(uuid: (
            array[0], array[1], array[2], array[3], array[4], array[5], array[6], array[7],
            array[8], array[9], array[10], array[11], array[12], array[13], array[14], array[15],
        )))
    }
}

private nonisolated extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }
}
