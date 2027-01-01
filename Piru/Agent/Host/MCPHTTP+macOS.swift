import Foundation

// The Streamable HTTP transport's rules, kept apart from the socket that
// carries them so a test reaches every one without a listener: a strict
// HTTP/1.1 request-head parser, the response writer, and the checks an MCP
// POST passes before its body is dispatched.

/// The head of one HTTP/1.1 request.
nonisolated struct HTTPRequestHead: Equatable, Sendable {
    let method: String
    let target: String
    /// Every field in order, names lowercased, values as sent less the
    /// whitespace around them.
    let fields: [Field]
    /// The bytes the head took, its blank line among them.
    let length: Int
    /// The body's length, from `Content-Length`.
    let bodyLength: Int

    nonisolated struct Field: Equatable, Sendable {
        let name: String
        let value: String
    }

    func values(_ name: String) -> [String] {
        fields.filter { $0.name == name }.map(\.value)
    }

    func value(_ name: String) -> String? {
        fields.first { $0.name == name }?.value
    }

    /// The client asked for 100 Continue before it sends the body.
    var expectsContinue: Bool {
        value("expect") != nil
    }

    /// The client asked to close the connection after this response.
    var closes: Bool {
        values("connection").contains { $0.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "close" } }
    }
}

/// One HTTP response, written whole.
nonisolated struct HTTPResponse: Equatable, Sendable {
    let status: Int
    var headers: [(name: String, value: String)] = []
    var body = Data()
    /// The connection closes once this is written.
    var closes = false

    static func == (lhs: HTTPResponse, rhs: HTTPResponse) -> Bool {
        lhs.status == rhs.status && lhs.body == rhs.body && lhs.closes == rhs.closes
            && lhs.headers.map(\.name) == rhs.headers.map(\.name) && lhs.headers.map(\.value) == rhs.headers.map(\.value)
    }

    func header(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name.lowercased() }?.value
    }

    /// A JSON-RPC message as the body.
    static func json(_ reply: MCPReply, status: Int? = nil) -> HTTPResponse {
        guard let line = reply.line else { return HTTPResponse(status: 202) }
        return HTTPResponse(
            status: status ?? reply.status.rawValue, headers: [("Content-Type", "application/json")], body: line,
        )
    }

    /// An HTTP-level refusal, with a JSON-RPC error saying why.
    static func failure(_ status: Int, code: Int = MCPErrorCode.invalidRequest, _ message: String) -> HTTPResponse {
        var response = json(.error(nil, code: code, message: message), status: status)
        response.closes = true
        return response
    }

    /// The bytes on the wire.
    var serialized: Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "X-Content-Type-Options: nosniff\r\n"
        if closes { head += "Connection: close\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }

    static let continueLine = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 302: "Found"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 406: "Not Acceptable"
        case 408: "Request Timeout"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 417: "Expectation Failed"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 503: "Service Unavailable"
        case 505: "HTTP Version Not Supported"
        default: "Status"
        }
    }
}

// MARK: - Parsing a request head

nonisolated enum HTTPHeadParser {
    nonisolated enum Outcome: Equatable, Sendable {
        /// The head has not all arrived.
        case incomplete
        case head(HTTPRequestHead)
        /// The request is refused; the connection closes after the response.
        case refused(HTTPResponse)
    }

    static let maxHeadBytes = 16 * 1_024
    static let maxFields = 64

    /// Fields a request may carry once at most: two copies would let a check
    /// read one and the dispatcher the other.
    private static let singular: Set = [
        "host", "content-length", "content-type", "authorization", "expect", "origin",
        MCPHTTP.versionHeader, MCPHTTP.methodHeader, MCPHTTP.nameHeader,
    ]

    private enum Byte {
        static let cr = UInt8(ascii: "\r")
        static let lf = UInt8(ascii: "\n")
        static let space = UInt8(ascii: " ")
        static let tab = UInt8(ascii: "\t")
        static let colon = UInt8(ascii: ":")
    }

    /// Read the head at the start of `buffer`, whose body may be at most
    /// `maxBodyBytes`.
    static func parse(_ buffer: Data, maxBodyBytes: Int) -> Outcome {
        let bytes = [UInt8](buffer.prefix(maxHeadBytes + 4))
        guard let end = headEnd(bytes) else {
            if bytes.count > maxHeadBytes { return .refused(.failure(431, "The request head is larger than 16 KiB.")) }
            // A lone LF is refused as soon as it arrives, not when the head ends.
            if hasBareLineFeed(bytes[...]) { return .refused(.failure(400, "Lines end in CRLF.")) }
            return .incomplete
        }
        let head = bytes[0 ..< end]
        guard !hasBareLineFeed(head) else { return .refused(.failure(400, "Lines end in CRLF.")) }
        var lines = split(head)
        guard !lines.isEmpty else { return .refused(.failure(400, "The request has no request line.")) }
        let requestLine = lines.removeFirst()
        guard lines.count <= maxFields else { return .refused(.failure(431, "The request has more than 64 header fields.")) }

        let parts = requestLine.split(separator: Byte.space, omittingEmptySubsequences: false)
        guard parts.count == 3, let method = token(parts[0]), let target = visible(parts[1]), target.hasPrefix("/") else {
            return .refused(.failure(400, "The request line is not METHOD /path HTTP/1.1."))
        }
        guard String(bytes: parts[2], encoding: .ascii) == "HTTP/1.1" else {
            return .refused(.failure(505, "Piru speaks HTTP/1.1."))
        }

        var fields: [HTTPRequestHead.Field] = []
        for line in lines {
            guard let first = line.first, first != Byte.space, first != Byte.tab else {
                return .refused(.failure(400, "Folded header lines are not accepted."))
            }
            guard let colon = line.firstIndex(of: Byte.colon), let name = token(line[line.startIndex ..< colon]) else {
                return .refused(.failure(400, "A header field has no name, or whitespace before its colon."))
            }
            let rawValue = line[line.index(after: colon)...]
            guard rawValue.allSatisfy({ $0 == Byte.tab || ($0 >= 0x20 && $0 < 0x7F) }),
                  let value = String(bytes: rawValue, encoding: .ascii)
            else {
                return .refused(.failure(400, "Header values are printable ASCII."))
            }
            fields.append(.init(name: name.lowercased(), value: value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))))
        }
        for name in singular where fields.count(where: { $0.name == name }) > 1 {
            return .refused(.failure(400, "The \(name) field appears more than once."))
        }
        let lookup = { (name: String) in fields.first { $0.name == name }?.value }
        guard lookup("host") != nil else { return .refused(.failure(400, "The request has no Host field.")) }
        if fields.contains(where: { $0.name == "transfer-encoding" }) {
            return lookup("content-length") == nil
                ? .refused(.failure(501, "Piru reads bodies by Content-Length only."))
                : .refused(.failure(400, "Transfer-Encoding and Content-Length are both set."))
        }
        if let expect = lookup("expect"), expect.lowercased() != "100-continue" {
            return .refused(.failure(417, "Piru meets only Expect: 100-continue."))
        }

        var bodyLength = 0
        if let length = lookup("content-length") {
            guard !length.isEmpty, length.count <= 9, length.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let value = Int(length) else {
                return .refused(.failure(400, "Content-Length is not a number."))
            }
            guard value <= maxBodyBytes else { return .refused(.failure(413, "The body is larger than 1 MiB.")) }
            bodyLength = value
        } else if method == "POST" {
            return .refused(.failure(411, "A POST carries Content-Length."))
        }
        return .head(HTTPRequestHead(method: method, target: target, fields: fields, length: end + 4, bodyLength: bodyLength))
    }

    /// Where the head's blank line starts.
    private static func headEnd(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        let blank: [UInt8] = [Byte.cr, Byte.lf, Byte.cr, Byte.lf]
        return (0 ... bytes.count - 4).first { bytes[$0 ..< $0 + 4].elementsEqual(blank) }
    }

    private static func hasBareLineFeed(_ bytes: ArraySlice<UInt8>) -> Bool {
        for index in bytes.indices where bytes[index] == Byte.lf {
            if index == bytes.startIndex || bytes[index - 1] != Byte.cr { return true }
        }
        for index in bytes.indices where bytes[index] == Byte.cr {
            if index + 1 < bytes.endIndex, bytes[index + 1] != Byte.lf { return true }
        }
        return false
    }

    private static func split(_ head: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
        var lines: [ArraySlice<UInt8>] = []
        var start = head.startIndex
        var index = head.startIndex
        while index < head.endIndex {
            if head[index] == Byte.cr {
                lines.append(head[start ..< index])
                index += 2
                start = index
            } else {
                index += 1
            }
        }
        lines.append(head[start ..< head.endIndex])
        return lines
    }

    /// An RFC 9110 token, or `nil`.
    private static func token(_ bytes: ArraySlice<UInt8>) -> String? {
        let extra = Set("!#$%&'*+-.^_`|~".utf8)
        guard !bytes.isEmpty, bytes.allSatisfy({ (0x30 ... 0x39).contains($0) || (0x41 ... 0x5A).contains($0) || (0x61 ... 0x7A).contains($0) || extra.contains($0) })
        else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }

    /// Visible ASCII with no spaces, or `nil`.
    private static func visible(_ bytes: ArraySlice<UInt8>) -> String? {
        guard !bytes.isEmpty, bytes.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }
}

// MARK: - The MCP checks

/// What Piru checks of an MCP POST, in the order it checks them.
nonisolated enum MCPHTTP {
    static let path = MCPHTTPPath.value
    static let versionHeader = "mcp-protocol-version"
    static let methodHeader = "mcp-method"
    static let nameHeader = "mcp-name"

    /// The checks on the head, before the body is read: the target, the
    /// method, the Host a browser cannot forge into this port, no Origin at
    /// all, the bearer token, and the media types.
    static func checkHead(_ head: HTTPRequestHead, port: UInt16) -> HeadCheck {
        // A page in a browser can reach 127.0.0.1 only under another host
        // name (DNS rebinding) or with an Origin: refuse both before anything else.
        let hosts: Set = ["127.0.0.1:\(port)", "localhost:\(port)", "[::1]:\(port)"]
        guard let host = head.value("host"), hosts.contains(host.lowercased()) else {
            return .refused(.failure(403, "Piru answers only http://127.0.0.1:\(port)\(path)."))
        }
        guard head.value("origin") == nil else {
            return .refused(.failure(403, "Piru answers no request made from a web page."))
        }
        return checkRequest(head, challenge: localChallenge)
    }

    /// The challenge of a 401 on this Mac, where a token comes from Settings.
    static let localChallenge = "Bearer realm=\"piru\""

    /// The checks on an MCP request's head past its Host and Origin: the
    /// target, the method, the bearer token, and the media types. A missing
    /// token is answered with `challenge`.
    static func checkRequest(_ head: HTTPRequestHead, challenge: String) -> HeadCheck {
        guard head.target == path else { return .refused(.failure(404, "Piru answers MCP at \(path).")) }
        guard head.method == "POST" else {
            var response = HTTPResponse.failure(405, "Piru takes one JSON-RPC message per POST, and keeps no session or stream.")
            response.headers.append(("Allow", "POST"))
            return .refused(response)
        }
        guard let token = bearer(head.value("authorization")) else {
            return .refused(unauthorized(.unauthorized, challenge: challenge))
        }
        guard let type = head.value("content-type"), mediaType(type) == "application/json",
              charset(type).map({ $0 == "utf-8" }) ?? true
        else {
            return .refused(.failure(415, "The body is application/json in UTF-8."))
        }
        if let accept = head.value("accept"), !accepts(accept) {
            return .refused(.failure(406, "Piru answers in application/json."))
        }
        return .accepted(token: token)
    }

    nonisolated enum HeadCheck: Equatable, Sendable {
        /// The head passed; the token is still to be checked.
        case accepted(token: String)
        case refused(HTTPResponse)
    }

    /// The 401 for a token Piru refused, with the refusal as its body.
    static func unauthorized(_ error: AgentError, challenge: String = localChallenge) -> HTTPResponse {
        var response = HTTPResponse.json(.refusal(nil, error), status: 401)
        response.headers.append(("WWW-Authenticate", challenge))
        return response
    }

    /// What to do with a body whose head passed and whose token names a grant.
    nonisolated enum Routed: Equatable, Sendable {
        case respond(HTTPResponse)
        case dispatch(MCPRequest)
    }

    /// Parse the body and check the MCP headers against it.
    static func route(_ body: Data, head: HTTPRequestHead) -> Routed {
        let incoming = MCPWire.parse(body)
        let method: String
        let id: MCPRequestID?
        switch incoming {
        case let .malformed(reply):
            return .respond(.json(reply, status: 400))
        case .response:
            return .respond(HTTPResponse(status: 202))
        case let .notification(notification):
            method = notification.method
            id = nil
        case let .request(request):
            method = request.method
            id = request.id
        }

        guard let versionHeader = head.value(versionHeader).flatMap(decoded) else {
            return mismatch(id, "MCP-Protocol-Version is required.")
        }
        guard let methodHeader = head.value(methodHeader).flatMap(decoded) else {
            return mismatch(id, "Mcp-Method is required.")
        }
        guard methodHeader == method else {
            return mismatch(id, "Mcp-Method does not match the body's method.")
        }
        guard MCPProtocol.supportedVersions.contains(versionHeader) else {
            return .respond(.json(MCPDispatcher.unsupportedVersion(id, requested: versionHeader), status: 400))
        }
        guard case let .request(request) = incoming else {
            // A notification is taken and answered by nothing. A cancellation
            // means nothing here: an HTTP request is cancelled by closing it.
            return .respond(HTTPResponse(status: 202))
        }
        if let declared = request.protocolVersion, declared != versionHeader {
            return mismatch(id, "MCP-Protocol-Version does not match params._meta.")
        }
        if case let .required(name) = request.mirroredName {
            guard let nameHeader = head.value(nameHeader).flatMap(decoded) else {
                return mismatch(id, "Mcp-Name is required for \(method).")
            }
            // A body without the name is the dispatcher's -32602 to give.
            if let name, name != nameHeader {
                return mismatch(id, "Mcp-Name does not match the body.")
            }
        }
        return .dispatch(request)
    }

    private static func mismatch(_ id: MCPRequestID?, _ message: String) -> Routed {
        .respond(.json(.error(id, code: MCPErrorCode.headerMismatch, message: message), status: 400))
    }

    /// A header value with the `=?base64?…?=` sentinel decoded; `nil` when
    /// the sentinel holds no valid base64 of UTF-8.
    static func decoded(_ value: String) -> String? {
        let prefix = "=?base64?"
        let suffix = "?="
        guard value.hasPrefix(prefix), value.hasSuffix(suffix), value.count >= prefix.count + suffix.count else {
            return value
        }
        let encoded = String(value.dropFirst(prefix.count).dropLast(suffix.count))
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    /// The token of `Authorization: Bearer <token>`.
    static func bearer(_ value: String?) -> String? {
        guard let value else { return nil }
        let parts = value.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer", parts[1].utf8.count <= AgentSocketAddress.maxTokenLineBytes
        else { return nil }
        return String(parts[1])
    }

    private static func mediaType(_ value: String) -> String {
        value.split(separator: ";", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    private static func charset(_ value: String) -> String? {
        for parameter in value.split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if pair.count == 2, pair[0] == "charset" { return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return nil
    }

    private static func accepts(_ value: String) -> Bool {
        value.split(separator: ",").contains { range in
            let type = mediaType(String(range))
            return type == "application/json" || type == "application/*" || type == "*/*"
        }
    }
}
