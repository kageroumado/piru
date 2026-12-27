import Foundation
import Network
import Security
import Synchronization

/// Why a client's metadata document could not be had.
nonisolated enum AgentClientMetadataFailure: Error, Equatable, Sendable {
    case invalidClientID
    /// The name resolves to no address, or to one that is not public.
    case unreachableAddress
    case connection
    case timedOut
    case busy
    case response(AgentMetadataResponse.Problem)
    case document(AgentClientMetadata.Problem)
}

/// Fetches a client's metadata document over https, with every limit the
/// fetch of a URL a stranger chose needs:
///
/// - the name is resolved here, every address it resolves to must be
///   public, and the connection goes to that address, so a second lookup
///   (DNS rebinding) can't send it inside the person's network;
/// - TLS 1.2 or later, the certificate checked against the name;
/// - one GET, no redirect followed, no proxy, no cookie;
/// - 5 seconds in all, 16 KiB read at most, a 5 KB document;
/// - two fetches at a time; a valid document kept as its Cache-Control
///   allows, within an hour; a failure never kept.
actor AgentClientMetadataFetcher {
    private var cache: [String: (metadata: AgentClientMetadata, until: Date)] = [:]
    private var inFlight = 0

    private enum Limits {
        static let deadline: Duration = .seconds(5)
        static let maxBytes = 16 * 1_024
        static let concurrent = 2
        static let cached = 64
    }

    func metadata(for clientID: String, now: Date = .now) async -> Result<AgentClientMetadata, AgentClientMetadataFailure> {
        if let entry = cache[clientID], entry.until > now { return .success(entry.metadata) }
        guard let url = AgentClientID.url(clientID), let host = url.host() else { return .failure(.invalidClientID) }
        guard inFlight < Limits.concurrent else { return .failure(.busy) }
        inFlight += 1
        defer { inFlight -= 1 }

        let port = url.port ?? 443
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        let fetched = await Self.withDeadline(Limits.deadline) {
            await Self.fetch(host: host, port: port, path: path)
        }
        let bytes: Data
        switch fetched {
        case nil: return .failure(.timedOut)
        case let .failure(failure)?: return .failure(failure)
        case let .success(data)?: bytes = data
        }
        let document: AgentMetadataResponse.Document
        switch AgentMetadataResponse.parse(bytes) {
        case let .failure(problem): return .failure(.response(problem))
        case let .success(value): document = value
        }
        switch AgentClientMetadata.parse(document.body, clientID: clientID) {
        case let .failure(problem):
            return .failure(.document(problem))
        case let .success(metadata):
            if let age = document.maxAge {
                if cache.count >= Limits.cached { cache.removeAll() }
                cache[clientID] = (metadata, now.addingTimeInterval(age))
            }
            return .success(metadata)
        }
    }

    // MARK: Resolving

    /// Every address `host` resolves to, or `nil` when one of them is not public.
    @concurrent
    static func publicAddresses(of host: String) async -> [NWEndpoint.Host]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        var hosts: [NWEndpoint.Host] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ai_next }
            guard let address = entry.pointee.ai_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
                }
                guard AgentPublicAddress.isPublic(ipv4: bytes), let ipv4 = IPv4Address(Data(bytes)) else { return nil }
                hosts.append(.ipv4(ipv4))
            case AF_INET6:
                let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
                }
                guard AgentPublicAddress.isPublic(ipv6: bytes), let ipv6 = IPv6Address(Data(bytes)) else { return nil }
                hosts.append(.ipv6(ipv6))
            default:
                continue
            }
        }
        return hosts.isEmpty ? nil : hosts
    }

    // MARK: Fetching

    private static func fetch(host: String, port: Int, path: String) async -> Result<Data, AgentClientMetadataFailure> {
        guard let addresses = await publicAddresses(of: host), let address = addresses.first,
              let endpointPort = NWEndpoint.Port(rawValue: UInt16(port))
        else { return .failure(.unreachableAddress) }
        let connection = NWConnection(to: .hostPort(host: address, port: endpointPort), using: parameters(for: host))
        let hostField = port == 443 ? host : "\(host):\(port)"
        let request = "GET \(path) HTTP/1.1\r\nHost: \(hostField)\r\nAccept: application/json\r\n"
            + "Accept-Encoding: identity\r\nUser-Agent: Piru\r\nConnection: close\r\n\r\n"
        return await withTaskCancellationHandler {
            await Exchange(connection: connection, request: Data(request.utf8), limit: Limits.maxBytes).run()
        } onCancel: {
            connection.cancel()
        }
    }

    /// TLS 1.2 or later, the certificate evaluated for `host` whatever
    /// address was dialed, and no proxy.
    private static func parameters(for host: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(options, host)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_verify_block(options, { _, trustRef, complete in
            let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
            complete(SecTrustEvaluateWithError(trust, nil))
        }, DispatchQueue(label: "glass.kagerou.piru.agent-metadata-trust"))
        let parameters = NWParameters(tls: tls)
        parameters.preferNoProxies = true
        return parameters
    }

    /// One request and everything that comes back before the server closes.
    private final nonisolated class Exchange: Sendable {
        let connection: NWConnection
        let request: Data
        let limit: Int
        private let state = Mutex<(received: Data, continuation: CheckedContinuation<Result<Data, AgentClientMetadataFailure>, Never>?)>((Data(), nil))
        private let queue = DispatchQueue(label: "glass.kagerou.piru.agent-metadata")

        init(connection: NWConnection, request: Data, limit: Int) {
            self.connection = connection
            self.request = request
            self.limit = limit
        }

        func run() async -> Result<Data, AgentClientMetadataFailure> {
            await withCheckedContinuation { continuation in
                state.withLock { $0.continuation = continuation }
                connection.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready:
                        connection.send(content: request, completion: .contentProcessed { [self] error in
                            if error != nil { finish(.failure(.connection)) } else { receive() }
                        })
                    case .failed, .waiting:
                        finish(.failure(.connection))
                    case .cancelled:
                        finish(.failure(.timedOut))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [self] data, _, isComplete, error in
                let total = state.withLock { state -> Int in
                    if let data { state.received.append(data) }
                    return state.received.count
                }
                if total > limit {
                    finish(.failure(.response(.tooLarge)))
                } else if isComplete {
                    finish(.success(state.withLock { $0.received }))
                } else if error != nil {
                    finish(.failure(.connection))
                } else {
                    receive()
                }
            }
        }

        private func finish(_ result: Result<Data, AgentClientMetadataFailure>) {
            let continuation = state.withLock { state in
                defer { state.continuation = nil }
                return state.continuation
            }
            continuation?.resume(returning: result)
            connection.cancel()
        }
    }

    /// `work`'s value, or `nil` when `deadline` passes first. The work is
    /// cancelled then, and nothing waits for it.
    private static func withDeadline<Value: Sendable>(
        _ deadline: Duration, _ work: @escaping @Sendable () async -> Value,
    ) async -> Value? {
        let finished = Mutex<CheckedContinuation<Value?, Never>?>(nil)
        return await withCheckedContinuation { continuation in
            finished.withLock { $0 = continuation }
            let task = Task {
                let value = await work()
                finished.withLock { $0.take() }?.resume(returning: value)
            }
            Task {
                try? await Task.sleep(for: deadline)
                if let pending = finished.withLock({ $0.take() }) {
                    task.cancel()
                    pending.resume(returning: nil)
                }
            }
        }
    }
}
