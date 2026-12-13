import Foundation

/// A relay's name as requests are signed for it and as two devices compare their servers:
/// `host[:port]` in the one spelling the relay matches byte for byte (relay protocol, auth v2;
/// `wire.CanonicalHost` in the relay's source).
///
/// The name always comes from the address this device dials. What a relay says about itself
/// (`GET /v1/health`) is written by the relay, and a request signed for a name taken from there
/// would be a signature made out to another relay.
nonisolated struct RelayHost: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Lower case, no trailing dot, and no port when it is 443.
    let name: String

    static let piru = RelayHost(name: "relay.kagerou.glass")

    private enum Limit {
        static let hostLength = 253
        static let labelLength = 63
    }

    private init(name: String) {
        self.name = name
    }

    /// The name in `text` when it is a DNS name or IPv4 address with an optional decimal port,
    /// and nothing else: no scheme, path, user, space, bracketed address or character outside
    /// ASCII. Only A–Z change case, byte by byte, so the result is the same under every locale.
    init?(canonicalizing text: String) {
        var host = Array(text.utf8)
        var port: [UInt8]?
        if let colon = host.lastIndex(of: UInt8(ascii: ":")) {
            let digits = Array(host[(colon + 1)...])
            // Plain decimal, 1…65535, no sign and no leading zero.
            guard !digits.isEmpty, digits.count <= 5, digits.first != UInt8(ascii: "0"),
                  digits.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }),
                  let number = String(bytes: digits, encoding: .utf8).flatMap(Int.init), number <= 65535
            else { return nil }
            port = digits
            host = Array(host[..<colon])
        }
        if host.last == UInt8(ascii: ".") { host.removeLast() }
        guard !host.isEmpty, host.count <= Limit.hostLength else { return nil }
        for index in host.indices where host[index] >= UInt8(ascii: "A") && host[index] <= UInt8(ascii: "Z") {
            host[index] += UInt8(ascii: "a") - UInt8(ascii: "A")
        }
        for label in host.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.count <= Limit.labelLength,
                  label.first != UInt8(ascii: "-"), label.last != UInt8(ascii: "-"),
                  label.allSatisfy(Self.isNameByte)
            else { return nil }
        }
        guard var name = String(bytes: host, encoding: .utf8) else { return nil }
        if let port, port != Array("443".utf8), let digits = String(bytes: port, encoding: .utf8) {
            name += ":" + digits
        }
        self.name = name
    }

    /// The name requests to `base` are signed for. An http address, which only a local test relay
    /// has, names its port even when it is 80.
    init?(base: URL) {
        guard let scheme = base.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = base.host(percentEncoded: true), !host.isEmpty
        else { return nil }
        if let port = base.port {
            host += ":\(port)"
        } else if scheme == "http" {
            host += ":80"
        }
        self.init(canonicalizing: host)
    }

    /// The address every request to this relay goes to.
    var url: URL {
        // A canonical name holds only letters, digits, hyphens, dots and a port.
        URL(string: "https://\(name)")!
    }

    var description: String {
        name
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
            || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
            || byte == UInt8(ascii: "-")
    }
}
