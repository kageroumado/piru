import CryptoKit
import Foundation

/// One device taking part in a journal's sync. Its id breaks ties between hybrid timestamps
/// and names the device's mailbox, so it is never reused: an install's id is derived from its
/// signing key (``derived(from:)``), which is random per install.
nonisolated struct SyncDeviceID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    let rawValue: UUID

    init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(UUID.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue.uuidString < rhs.rawValue.uuidString
    }

    var description: String {
        String(rawValue.uuidString.prefix(8))
    }

    /// The id of the device whose Ed25519 key is `signingKey` (raw): the first 16 bytes of
    /// `SHA-256("glass.kagerou.piru.sync.device.v1\n" ‖ key)` as a version 4 UUID. A device's id
    /// names its key, so nobody can bring another device's id under a key of their own.
    static func derived(from signingKey: Data) -> Self {
        var bytes = Array(SHA256.hash(data: Data("glass.kagerou.piru.sync.device.v1\n".utf8) + signingKey).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return Self(UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15],
        )))
    }
}

/// A hybrid logical clock reading: wall-clock milliseconds, a counter for events within one
/// millisecond (or while the wall clock lags a remote reading), and the device that made it.
/// Readings are totally ordered, so two devices that saw the same writes pick the same winner.
nonisolated struct HybridTimestamp: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    var millis: Int64
    var counter: UInt32
    var device: SyncDeviceID

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.millis, lhs.counter, lhs.device) < (rhs.millis, rhs.counter, rhs.device)
    }

    var description: String {
        "\(millis).\(counter)@\(device)"
    }
}

/// The clock one device stamps its writes with (Kulkarni et al., 2014). Local events move it
/// past both the wall clock and every reading it has received, so a write made after seeing
/// another always orders after it, whatever the two devices' wall clocks say.
nonisolated struct HybridClock: Hashable, Codable, Sendable {
    /// A remote reading further ahead of the local wall clock than this is refused. A device whose
    /// clock is set years ahead would otherwise win every conflict for as long as it is wrong.
    static let maxDriftMillis: Int64 = 60 * 60 * 1000

    /// A counter past this marks a reading no honest clock makes: it would take two billion
    /// writes inside one millisecond.
    static let maxCounter = UInt32.max / 2

    enum ReceiveError: Error, Equatable {
        case tooFarAhead(remote: Int64, local: Int64)
        case counterExhausted
    }

    let device: SyncDeviceID
    private(set) var latest: HybridTimestamp

    init(device: SyncDeviceID) {
        self.device = device
        latest = HybridTimestamp(millis: 0, counter: 0, device: device)
    }

    static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    /// The reading for a local write.
    mutating func tick(now: Int64) -> HybridTimestamp {
        if now > latest.millis {
            latest = HybridTimestamp(millis: now, counter: 0, device: device)
        } else {
            latest = reading(millis: latest.millis, after: latest.counter)
        }
        return latest
    }

    /// The reading that follows `counter` within `millis`. A counter at the limit carries into
    /// the next millisecond, so every reading this clock makes passes another clock's
    /// ``maxCounter`` check, however high the counters it has received.
    private func reading(millis: Int64, after counter: UInt32) -> HybridTimestamp {
        counter >= Self.maxCounter - 1
            ? HybridTimestamp(millis: millis + 1, counter: 0, device: device)
            : HybridTimestamp(millis: millis, counter: counter + 1, device: device)
    }

    /// Moves the clock past a reading that arrived from another device.
    mutating func receive(_ remote: HybridTimestamp, now: Int64) throws(ReceiveError) {
        guard remote.millis <= now + Self.maxDriftMillis else {
            throw .tooFarAhead(remote: remote.millis, local: now)
        }
        guard remote.counter < Self.maxCounter else { throw .counterExhausted }
        let millis = max(latest.millis, remote.millis, now)
        let seen: UInt32? = switch millis {
        case latest.millis where millis == remote.millis: max(latest.counter, remote.counter)
        case latest.millis: latest.counter
        case remote.millis: remote.counter
        default: nil
        }
        latest = seen.map { reading(millis: millis, after: $0) } ?? HybridTimestamp(millis: millis, counter: 0, device: device)
    }
}

/// A synced record: its model's sync name and its stable id.
nonisolated struct SyncRecordKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    let type: String
    let id: UUID

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.type, lhs.id.uuidString) < (rhs.type, rhs.id.uuidString)
    }

    var description: String {
        "\(type)/\(id.uuidString.prefix(8))"
    }
}

/// One stored field's value, in the forms Piru's models persist. Doubles and dates compare and
/// travel by bit pattern, so a value survives the wire exactly and a NaN equals itself: a field
/// that compared unequal to its own copy would be sent again on every pass.
nonisolated enum SyncValue: Hashable, Codable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case date(Date)
    case uuid(UUID)
    case data(Data)
    case strings([String])

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.canonicalBytes == rhs.canonicalBytes
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(canonicalBytes)
    }

    /// FNV-1a over ``canonicalBytes``: what the ledger keeps to tell a changed field from an
    /// unchanged one. It decides only whether to send a local edit, and a linked person writes
    /// only to records they created, so no one gains by crafting a collision.
    var digest: UInt64 {
        canonicalBytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }

    /// A tag byte, then the payload in a fixed layout.
    var canonicalBytes: Data {
        var bytes = Data()
        switch self {
        case .null: bytes.append(0)
        case let .bool(value): bytes.append(contentsOf: [1, value ? 1 : 0])
        case let .int(value): bytes.append(2); bytes.appendBigEndian(UInt64(bitPattern: value))
        case let .double(value): bytes.append(3); bytes.appendBigEndian(value.bitPattern)
        case let .string(value): bytes.append(4); bytes.appendLengthPrefixed(Data(value.utf8))
        case let .date(value): bytes.append(5); bytes.appendBigEndian(value.timeIntervalSinceReferenceDate.bitPattern)
        case let .uuid(value): bytes.append(6); withUnsafeBytes(of: value.uuid) { bytes.append(contentsOf: $0) }
        case let .data(value): bytes.append(7); bytes.appendLengthPrefixed(value)
        case let .strings(values):
            bytes.append(8)
            bytes.appendBigEndian(UInt64(values.count))
            for value in values {
                bytes.appendLengthPrefixed(Data(value.utf8))
            }
        }
        return bytes
    }

    private enum CodingKeys: String, CodingKey {
        case null = "n"
        case bool = "b"
        case int = "i"
        case double = "f"
        case string = "s"
        case date = "t"
        case uuid = "u"
        case data = "d"
        case strings = "a"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = container.allKeys.first, container.allKeys.count == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "One tag expected"))
        }
        self = switch key {
        case .null: .null
        case .bool: try .bool(container.decode(Bool.self, forKey: key))
        case .int: try .int(container.decode(Int64.self, forKey: key))
        case .double: try .double(Double(bitPattern: Self.decodeBits(container, key)))
        case .string: try .string(container.decode(String.self, forKey: key))
        case .date: try .date(Date(timeIntervalSinceReferenceDate: Double(bitPattern: Self.decodeBits(container, key))))
        case .uuid: try .uuid(container.decode(UUID.self, forKey: key))
        case .data: try .data(container.decode(Data.self, forKey: key))
        case .strings: try .strings(container.decode([String].self, forKey: key))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .null: try container.encode(true, forKey: .null)
        case let .bool(value): try container.encode(value, forKey: .bool)
        case let .int(value): try container.encode(value, forKey: .int)
        case let .double(value): try container.encode(Self.hex(value.bitPattern), forKey: .double)
        case let .string(value): try container.encode(value, forKey: .string)
        case let .date(value): try container.encode(Self.hex(value.timeIntervalSinceReferenceDate.bitPattern), forKey: .date)
        case let .uuid(value): try container.encode(value, forKey: .uuid)
        case let .data(value): try container.encode(value, forKey: .data)
        case let .strings(values): try container.encode(values, forKey: .strings)
        }
    }

    /// Bit patterns travel as hex: a JSON number past 2^53 is not read back exactly everywhere.
    private static func hex(_ bits: UInt64) -> String {
        String(bits, radix: 16)
    }

    private static func decodeBits(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> UInt64 {
        let text = try container.decode(String.self, forKey: key)
        guard let bits = UInt64(text, radix: 16) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Not a hex bit pattern")
        }
        return bits
    }
}

nonisolated extension Data {
    mutating func appendBigEndian(_ value: UInt64) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    mutating func appendLengthPrefixed(_ bytes: Data) {
        appendBigEndian(UInt64(bytes.count))
        append(bytes)
    }
}
