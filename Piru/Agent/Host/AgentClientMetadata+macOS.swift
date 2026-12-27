import Foundation

// A remote client is known by its Client ID Metadata Document: its client_id
// is the https URL of a JSON document that names it and lists where its
// codes may be sent (draft-ietf-oauth-client-id-metadata-document-00). These
// are the rules that document, its URL, its redirects and the address Piru
// fetches it from must meet. The fetch itself is in
// AgentClientMetadataFetcher+macOS.swift.

/// A client id: an https URL with a path, and no dot segment, fragment,
/// user name, password or query.
nonisolated enum AgentClientID {
    static let maxLength = 2_048

    static func isValid(_ text: String) -> Bool {
        url(text) != nil
    }

    /// The URL `text` names when it is a valid client id.
    static func url(_ text: String) -> URL? {
        guard text.utf8.count <= maxLength, text.hasPrefix("https://"),
              text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }),
              let components = URLComponents(string: text), components.scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.percentEncodedPath.count > 1,
              !components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
                  .contains(where: { $0 == "." || $0 == ".." || $0.lowercased() == "%2e" || $0.lowercased() == "%2e%2e" }),
              let url = components.url
        else { return nil }
        return url
    }
}

/// A redirect URI: https, or http on a loopback address for a client on the
/// person's own computer (OAuth 2.1 §1.5). Never a fragment or user name.
nonisolated enum AgentRedirectURI {
    private static let loopbackHosts: Set = ["127.0.0.1", "::1", "localhost"]

    static func isValid(_ text: String) -> Bool {
        guard text.utf8.count <= AgentClientID.maxLength, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }),
              let components = URLComponents(string: text), let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.fragment == nil
        else { return false }
        switch components.scheme {
        case "https": return true
        case "http": return loopbackHosts.contains(host.lowercased())
        default: return false
        }
    }

    /// Whether `text` sends the code to the person's own computer, where any
    /// app can listen: the consent sheet warns about such a client.
    static func isLoopback(_ text: String) -> Bool {
        guard let host = URLComponents(string: text)?.host?.lowercased() else { return false }
        return loopbackHosts.contains(host)
    }
}

/// A client's metadata document, as far as Piru reads it.
nonisolated struct AgentClientMetadata: Equatable, Sendable {
    let clientID: String
    /// Control characters removed, cut to 100 characters.
    let clientName: String
    let redirectURIs: [String]

    enum Problem: Error, Equatable {
        case notJSON
        case clientIDMismatch
        case missing(String)
        case invalid(String)
        /// It names a client secret, or a way to authenticate Piru doesn't support.
        case notPublic
    }

    private enum Limits {
        static let nameCharacters = 100
        static let redirects = 20
    }

    /// Read `body`, fetched from `clientID`.
    static func parse(_ body: Data, clientID: String) -> Result<AgentClientMetadata, Problem> {
        guard MCPWire.isPlainUTF8(body), JSONShape.scan(body, maxDepth: 8) == .other,
              let text = String(bytes: body, encoding: .utf8), let document = AgentJSON(text: text)?.objectValue
        else { return .failure(.notJSON) }
        guard let id = document["client_id"]?.stringValue else { return .failure(.missing("client_id")) }
        // Simple string comparison (RFC 3986 §6.2.1): no normalization.
        guard id == clientID else { return .failure(.clientIDMismatch) }
        guard document["client_secret"] == nil, document["client_secret_expires_at"] == nil else { return .failure(.notPublic) }
        if let method = document["token_endpoint_auth_method"] {
            guard method.stringValue == "none" else { return .failure(.notPublic) }
        }
        guard let rawName = document["client_name"]?.stringValue else { return .failure(.missing("client_name")) }
        let name = String(
            String(rawName.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !$0.properties.isDefaultIgnorableCodePoint })
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.nameCharacters),
        )
        guard !name.isEmpty else { return .failure(.invalid("client_name")) }
        guard let redirects = document["redirect_uris"]?.arrayValue else { return .failure(.missing("redirect_uris")) }
        let uris = redirects.compactMap(\.stringValue)
        guard !uris.isEmpty, uris.count == redirects.count, uris.count <= Limits.redirects, uris.allSatisfy(AgentRedirectURI.isValid) else {
            return .failure(.invalid("redirect_uris"))
        }
        if let grants = document["grant_types"] {
            guard grants.arrayValue?.contains(.string("authorization_code")) == true else { return .failure(.invalid("grant_types")) }
        }
        if let responses = document["response_types"] {
            guard responses.arrayValue?.contains(.string("code")) == true else { return .failure(.invalid("response_types")) }
        }
        return .success(AgentClientMetadata(clientID: clientID, clientName: name, redirectURIs: uris))
    }

    /// Whether `redirectURI` is one the document lists, exactly.
    func allows(_ redirectURI: String) -> Bool {
        redirectURIs.contains(redirectURI)
    }

    /// The client id's host, which the consent sheet shows beside the name.
    var host: String {
        URL(string: clientID)?.host() ?? clientID
    }
}

/// Which addresses Piru fetches a metadata document from: public unicast
/// only. Loopback, private, link-local, shared, documentation, multicast
/// and reserved ranges are refused, so a stranger's client id can't make
/// Piru reach into the person's own network.
nonisolated enum AgentPublicAddress {
    static func isPublic(ipv4 bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let (a, b, c) = (bytes[0], bytes[1], bytes[2])
        switch a {
        case 0, 10, 127: return false
        case 100 where (64 ... 127).contains(b): return false
        case 169 where b == 254: return false
        case 172 where (16 ... 31).contains(b): return false
        case 192 where b == 0 && (c == 0 || c == 2): return false
        case 192 where b == 88 && c == 99: return false
        case 192 where b == 168: return false
        case 198 where b == 18 || b == 19: return false
        case 198 where b == 51 && c == 100: return false
        case 203 where b == 0 && c == 113: return false
        case 224...: return false
        default: return true
        }
    }

    static func isPublic(ipv6 bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        // An IPv4 address mapped (::ffff:0:0/96) or translated by NAT64
        // (64:ff9b::/96) is judged as that IPv4 address.
        if bytes[0 ..< 10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isPublic(ipv4: Array(bytes[12 ..< 16]))
        }
        if bytes[0 ..< 12].elementsEqual([0x00, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0]) {
            return isPublic(ipv4: Array(bytes[12 ..< 16]))
        }
        // Global unicast is 2000::/3, less documentation (2001:db8::/32),
        // Teredo (2001::/32), the other IETF special ranges in 2001::/23,
        // and 6to4 (2002::/16).
        guard bytes[0] & 0xE0 == 0x20 else { return false }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x0D, bytes[3] == 0xB8 { return false }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] < 0x02 { return false }
        if bytes[0] == 0x20, bytes[1] == 0x02 { return false }
        return true
    }
}

/// The response to a metadata fetch, read strictly: a 200, JSON, within the
/// size limit, by Content-Length, chunks, or the connection's close.
nonisolated enum AgentMetadataResponse {
    enum Problem: Error, Equatable {
        case malformed
        /// Any status but 200; a redirect is never followed.
        case status(Int)
        case notJSON
        case tooLarge
        case incomplete
    }

    /// The document and how long it may be kept.
    struct Document: Equatable {
        let body: Data
        /// `nil` when the response says not to keep it.
        let maxAge: TimeInterval?
    }

    static let maxHeadBytes = 8 * 1_024
    /// The draft recommends 5 KB.
    static let maxBodyBytes = 5 * 1_024
    static let defaultMaxAge: TimeInterval = 300
    static let longestMaxAge: TimeInterval = 3_600

    /// Read `bytes`, everything the server sent before closing.
    static func parse(_ bytes: Data) -> Result<Document, Problem> {
        let buffer = [UInt8](bytes)
        let blank: [UInt8] = [13, 10, 13, 10]
        guard buffer.count >= 4,
              let end = (0 ... min(buffer.count - 4, maxHeadBytes)).first(where: { buffer[$0 ..< $0 + 4].elementsEqual(blank) }),
              let head = String(bytes: buffer[0 ..< end], encoding: .ascii)
        else { return .failure(buffer.count > maxHeadBytes ? .tooLarge : .malformed) }
        var lines = head.components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ", maxSplits: 2)
        guard status.count >= 2, status[0] == "HTTP/1.1" || status[0] == "HTTP/1.0", let code = Int(status[1]) else {
            return .failure(.malformed)
        }
        guard code == 200 else { return .failure(.status(code)) }
        var fields: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .failure(.malformed) }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[name] = fields[name].map { "\($0), \(value)" } ?? value
        }
        let type = fields["content-type"]?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        guard type == "application/json" || (type.hasPrefix("application/") && type.hasSuffix("+json")) else {
            return .failure(.notJSON)
        }
        let rest = Data(buffer[(end + 4)...])
        let body: Data
        if let encoding = fields["transfer-encoding"] {
            guard encoding.lowercased() == "chunked", fields["content-length"] == nil else { return .failure(.malformed) }
            switch dechunk(rest) {
            case let .success(data): body = data
            case let .failure(problem): return .failure(problem)
            }
        } else if let length = fields["content-length"] {
            guard let count = Int(length), count >= 0, !length.contains(",") else { return .failure(.malformed) }
            guard count <= maxBodyBytes else { return .failure(.tooLarge) }
            guard rest.count >= count else { return .failure(.incomplete) }
            body = rest.prefix(count)
        } else {
            body = rest
        }
        guard body.count <= maxBodyBytes else { return .failure(.tooLarge) }
        return .success(Document(body: body, maxAge: maxAge(fields["cache-control"])))
    }

    /// How long the response may be kept, within Piru's bounds.
    static func maxAge(_ cacheControl: String?) -> TimeInterval? {
        guard let cacheControl else { return defaultMaxAge }
        var age = defaultMaxAge
        for directive in cacheControl.lowercased().split(separator: ",") {
            let parts = directive.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            switch parts[0] {
            case "no-store", "no-cache": return nil
            case "max-age":
                guard parts.count == 2, let seconds = Int(parts[1]), seconds > 0 else { return nil }
                age = min(TimeInterval(seconds), longestMaxAge)
            default: continue
            }
        }
        return age
    }

    /// A chunked body, whole, within the size limit.
    static func dechunk(_ data: Data) -> Result<Data, Problem> {
        let bytes = [UInt8](data)
        var body = Data()
        var index = 0
        while true {
            guard let lineEnd = (index ..< max(index, bytes.count - 1)).first(where: { bytes[$0] == 13 && bytes[$0 + 1] == 10 }),
                  lineEnd - index <= 64,
                  let line = String(bytes: bytes[index ..< lineEnd], encoding: .ascii)
            else { return .failure(.incomplete) }
            let sizeText = line.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            guard !sizeText.isEmpty, sizeText.count <= 8, let size = Int(sizeText, radix: 16) else { return .failure(.malformed) }
            index = lineEnd + 2
            if size == 0 { return .success(body) }
            guard body.count + size <= maxBodyBytes else { return .failure(.tooLarge) }
            guard index + size + 2 <= bytes.count else { return .failure(.incomplete) }
            body.append(contentsOf: bytes[index ..< index + size])
            guard bytes[index + size] == 13, bytes[index + size + 1] == 10 else { return .failure(.malformed) }
            index += size + 2
        }
    }
}
