import dnssd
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
/// - one GET, no redirect followed, no cookie; a proxy the person set is used;
/// - 5 seconds in all, the name lookup included, 16 KiB read at most, a
///   5 KB document;
/// - two fetches at a time and one per host, each slot freed at its own
///   deadline, so one slow host can't hold the rest up; a valid document
///   kept as its Cache-Control allows, within an hour; a failure never kept.
actor AgentClientMetadataFetcher {
    typealias Fetch = @Sendable (_ host: String, _ port: Int, _ path: String) async -> Result<Data, AgentClientMetadataFailure>

    private var cache: [String: (metadata: AgentClientMetadata, until: Date)] = [:]
    private var inFlight: [String: Int] = [:]
    private let fetch: Fetch
    private let deadline: Duration

    enum Limits {
        static let deadline: Duration = .seconds(5)
        static let maxBytes = 16 * 1_024
        static let concurrent = 2
        static let cached = 64
    }

    init(deadline: Duration = Limits.deadline, fetch: @escaping Fetch = { host, port, path in
        await AgentClientMetadataFetcher.fetch(host: host, port: port, path: path)
    }) {
        self.deadline = deadline
        self.fetch = fetch
    }

    func metadata(for clientID: String, now: Date = .now) async -> Result<AgentClientMetadata, AgentClientMetadataFailure> {
        if let entry = cache[clientID], entry.until > now { return .success(entry.metadata) }
        guard let url = AgentClientID.url(clientID), let host = url.host()?.lowercased() else { return .failure(.invalidClientID) }
        guard inFlight.values.reduce(0, +) < Limits.concurrent, inFlight[host] == nil else { return .failure(.busy) }
        inFlight[host] = 1
        defer { inFlight[host] = nil }

        let port = url.port ?? 443
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        let fetch = fetch
        let fetched = await Self.withDeadline(deadline) {
            await fetch(host, port, path)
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

    /// Every address `host` resolves to, or `nil` when one of them is not
    /// public, or the name resolves to nothing. The lookup runs in
    /// mDNSResponder and answers on a dispatch queue; cancelling the task
    /// ends it, so no thread waits on a slow name server.
    static func publicAddresses(of host: String) async -> [NWEndpoint.Host]? {
        guard let addresses = await AgentAddressLookup.resolve(host) else { return nil }
        var hosts: [NWEndpoint.Host] = []
        for address in addresses {
            switch address {
            case let .ipv4(bytes):
                guard AgentPublicAddress.isPublic(ipv4: bytes), let ipv4 = IPv4Address(Data(bytes)) else { return nil }
                hosts.append(.ipv4(ipv4))
            case let .ipv6(bytes):
                guard AgentPublicAddress.isPublic(ipv6: bytes), let ipv6 = IPv6Address(Data(bytes)) else { return nil }
                hosts.append(.ipv6(ipv6))
            }
        }
        return hosts.isEmpty ? nil : hosts
    }

    // MARK: Fetching

    static func fetch(host: String, port: Int, path: String) async -> Result<Data, AgentClientMetadataFailure> {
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

    /// TLS 1.2 or later, and the certificate evaluated for `host` whatever
    /// address was dialed.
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
        return NWParameters(tls: tls)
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

/// A name's addresses from mDNSResponder (`DNSServiceGetAddrInfo`), asked
/// for both families and answered on a private queue. Cancelling the task
/// deallocates the request, so a lookup never outlives its deadline.
///
/// Sendable by hand: the request reference is touched only on `queue`, and
/// everything else under the state lock.
final nonisolated class AgentAddressLookup: @unchecked Sendable {
    enum Address: Equatable, Sendable {
        case ipv4([UInt8])
        case ipv6([UInt8])
    }

    /// A request, used only on `queue`.
    private struct Reference: @unchecked Sendable {
        let raw: DNSServiceRef
    }

    private struct State {
        var continuation: CheckedContinuation<[Address]?, Never>?
        var reference: Reference?
        var finished = false
        var answeredIPv4 = false
        var answeredIPv6 = false
        var addresses: [Address] = []
    }

    private enum Constants {
        /// How long after the first address the other family may still
        /// answer: a name server that never answers for one family must not
        /// hold the lookup to its deadline.
        static let settle: DispatchTimeInterval = .milliseconds(500)
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "glass.kagerou.piru.agent-dns")

    static func resolve(_ host: String) async -> [Address]? {
        let lookup = AgentAddressLookup()
        return await withTaskCancellationHandler {
            await lookup.run(host)
        } onCancel: {
            lookup.finish(nil)
        }
    }

    private func run(_ host: String) async -> [Address]? {
        await withCheckedContinuation { continuation in
            let finished = state.withLock { state in
                state.continuation = continuation
                return state.finished
            }
            if finished {
                finish(nil)
                return
            }
            queue.async { self.start(host) }
        }
    }

    private func start(_ host: String) {
        guard !state.withLock(\.finished) else { return }
        var reference: DNSServiceRef?
        let context = Unmanaged.passRetained(self).toOpaque()
        let error = DNSServiceGetAddrInfo(
            &reference, DNSServiceFlags(kDNSServiceFlagsReturnIntermediates), 0,
            DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), host,
            { _, flags, _, error, _, address, _, context in
                guard let context else { return }
                Unmanaged<AgentAddressLookup>.fromOpaque(context).takeUnretainedValue()
                    .answered(flags: flags, error: error, address: address)
            },
            context,
        )
        guard error == kDNSServiceErr_NoError, let reference else {
            Unmanaged<AgentAddressLookup>.fromOpaque(context).release()
            finish(nil)
            return
        }
        let ended = state.withLock { state in
            if !state.finished { state.reference = Reference(raw: reference) }
            return state.finished
        }
        guard !ended else {
            DNSServiceRefDeallocate(reference)
            Unmanaged<AgentAddressLookup>.fromOpaque(context).release()
            return
        }
        DNSServiceSetDispatchQueue(reference, queue)
    }

    /// One answer, on `queue`.
    private func answered(flags: DNSServiceFlags, error: DNSServiceErrorType, address: UnsafePointer<sockaddr>?) {
        let family = address.map { Int32($0.pointee.sa_family) }
        switch Int(error) {
        case kDNSServiceErr_NoError:
            if let address, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 {
                let found: Address? = switch family {
                case AF_INET:
                    address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                        .ipv4(withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) })
                    }
                case AF_INET6:
                    address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                        .ipv6(withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) })
                    }
                default:
                    nil
                }
                if let found {
                    let first = state.withLock { state in
                        defer { if !state.addresses.contains(found) { state.addresses.append(found) } }
                        return state.addresses.isEmpty
                    }
                    if first {
                        queue.asyncAfter(deadline: .now() + Constants.settle) { [self] in
                            finish(state.withLock(\.addresses))
                        }
                    }
                }
            }
            mark(family)
        case kDNSServiceErr_NoSuchRecord:
            mark(family)
        default:
            finish(state.withLock(\.addresses))
            return
        }
        let done = state.withLock { $0.answeredIPv4 && $0.answeredIPv6 }
        if done, flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0 {
            finish(state.withLock(\.addresses))
        }
    }

    private func mark(_ family: Int32?) {
        state.withLock { state in
            switch family {
            case AF_INET: state.answeredIPv4 = true
            case AF_INET6: state.answeredIPv6 = true
            default: break
            }
        }
    }

    /// Answer once with `addresses` (`nil` or empty for none) and end the
    /// lookup, from any thread.
    private func finish(_ addresses: [Address]?) {
        let (continuation, reference) = state.withLock { state in
            defer {
                state.finished = true
                state.continuation = nil
                state.reference = nil
            }
            return (state.continuation, state.reference)
        }
        continuation?.resume(returning: addresses.flatMap { $0.isEmpty ? nil : $0 })
        if let reference {
            queue.async { [self] in
                DNSServiceRefDeallocate(reference.raw)
                Unmanaged.passUnretained(self).release()
            }
        }
    }
}
