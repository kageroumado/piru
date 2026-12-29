import Foundation

nonisolated extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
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

nonisolated extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }
}

nonisolated extension Data {
    mutating func appendUUID(_ uuid: UUID?) {
        guard let uuid else {
            append(0)
            return
        }
        append(1)
        Swift.withUnsafeBytes(of: uuid.uuid) { append(contentsOf: $0) }
    }

    mutating func appendStamp(_ stamp: HybridTimestamp?) {
        guard let stamp else {
            append(0)
            return
        }
        append(1)
        appendBigEndian(UInt64(bitPattern: stamp.millis))
        appendBigEndian(UInt64(stamp.counter))
        appendUUID(stamp.device.rawValue)
    }
}
