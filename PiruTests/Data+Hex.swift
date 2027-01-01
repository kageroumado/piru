import Foundation

/// Bytes as lowercase hex and as UTF-8 text, the forms the sync protocol's vectors are written in.
nonisolated extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index ..< next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }

    var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// The bytes as UTF-8 text.
    var text: String? {
        String(bytes: self, encoding: .utf8)
    }
}
