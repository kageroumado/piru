import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A device-local HTTPS origin. The relay cannot choose the host covered by a signature.
nonisolated struct SyncRelayEndpoint: Equatable, Sendable {
    static let key = "sync.customRelayOrigin"
    let url: URL
    let authority: String

    init?(_ text: String) {
        let input = text
        guard input.allSatisfy(\.isASCII), input.lowercased().hasPrefix("https://") else { return nil }
        var origin = input.dropFirst(8)
        if origin.last == "/" { origin = origin.dropLast() }
        let parts = origin.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        var host = parts[0].lowercased()
        if host.last == "." { host.removeLast() }
        guard host.utf8.count <= 253, !host.isEmpty,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  (1 ... 63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                      && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              })
        else { return nil }
        var name = host
        if parts.count == 2 {
            guard let port = UInt16(parts[1]), port > 0, String(port) == parts[1] else { return nil }
            if port != 443 { name += ":\(port)" }
        }
        guard let url = URL(string: "https://\(name)"), url.host == host else { return nil }
        self.url = url
        authority = name
    }

    /// Missing means the built-in service. An unreadable preference must never silently
    /// send traffic back to that service.
    static func selected(in defaults: UserDefaults) -> URL? {
        guard let value = defaults.object(forKey: key) else { return SyncRelayTransport.defaultBaseURL }
        guard let text = value as? String else { return nil }
        return SyncRelayEndpoint(text)?.url
    }

    func accepts(_ data: Data) -> Bool {
        guard let reply = try? JSONDecoder().decode(Health.self, from: data) else { return false }
        return reply.version == 1 && reply.auth.contains(2) && reply.hosts.contains(authority)
    }

    private struct Health: Decodable {
        let version: Int
        let auth: [Int]
        let hosts: [String]
    }

    /// No identity, token or journal data goes into this explicit connection test.
    func check() async -> Bool {
        let request = URLRequest(url: url.appendingPathComponent("v1/health"), timeoutInterval: 10)
        let session = SyncRelayTransport.makeSession()
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return false }
        return accepts(data)
    }
}

/// A redirect must never forward an authenticated request to a different origin.
final nonisolated class SyncRelayRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void,
    ) {
        completionHandler(nil)
    }
}
