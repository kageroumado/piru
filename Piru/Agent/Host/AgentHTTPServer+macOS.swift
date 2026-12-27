import Foundation
import Network

/// How much the HTTP listener lets its clients hold.
nonisolated struct AgentHTTPLimits: Sendable {
    var maxBodyBytes = MCPProtocol.maxMessageBytes
    var maxConnections = 16
    /// Requests one connection may make before it is closed.
    var maxRequestsPerConnection = 1_000
    /// How long a whole request may take to arrive, counted from the
    /// connection opening or the last response.
    var requestDeadline: DispatchTimeInterval = .seconds(30)

    static let standard = AgentHTTPLimits()
}

nonisolated enum AgentHTTPError: Error, Equatable, Sendable {
    case invalidPort(UInt16)
    /// Another process holds the port.
    case unavailable(port: UInt16, reason: String)
}

/// MCP's Streamable HTTP transport, on 127.0.0.1 only: one JSON-RPC message
/// per POST to `/mcp`, answered by one JSON body. No session, no stream, no
/// GET. Off unless the person turns it on, for clients that speak no stdio.
///
/// Every request carries `Authorization: Bearer`, a Host naming this
/// loopback port, and no Origin; the head is checked before the body is
/// read, and the token before the body is parsed. Connections are read on
/// the listener's own queue, which is also the actor's executor; only the
/// token check and the request go to the main actor.
actor AgentHTTPServer {
    nonisolated let port: UInt16
    private let handler: AgentTransportHandler
    private let limits: AgentHTTPLimits
    private let queue = DispatchSerialQueue(label: "glass.kagerou.piru.agent-http")

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private var listener: NWListener?
    private var starting: CheckedContinuation<Void, any Error>?
    private var connections: [Int: Connection] = [:]
    private var nextConnectionID = 0

    private enum Constants {
        static let readChunk = 65_536
    }

    init(port: UInt16, handler: AgentTransportHandler, limits: AgentHTTPLimits = .standard) {
        self.port = port
        self.handler = handler
        self.limits = limits
    }

    var isListening: Bool {
        listener != nil
    }

    /// Listen on 127.0.0.1, returning once the port is bound.
    func start() async throws {
        guard listener == nil else { return }
        guard let endpointPort = NWEndpoint.Port(rawValue: port), port != 0 else { throw AgentHTTPError.invalidPort(port) }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: endpointPort)
        parameters.acceptLocalOnly = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw AgentHTTPError.unavailable(port: port, reason: error.localizedDescription)
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            assumeIsolated { $0.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            self?.assumeIsolated { $0.listenerChanged(state) }
        }
        self.listener = listener
        try await withCheckedThrowingContinuation { continuation in
            starting = continuation
            listener.start(queue: queue)
        }
    }

    func stop() {
        for connection in Array(connections.values) {
            close(connection)
        }
        listener?.cancel()
        listener = nil
        starting?.resume(throwing: CancellationError())
        starting = nil
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            starting?.resume()
            starting = nil
        case let .failed(error), let .waiting(error):
            listener?.cancel()
            listener = nil
            starting?.resume(throwing: AgentHTTPError.unavailable(port: port, reason: error.localizedDescription))
            starting = nil
        default:
            break
        }
    }

    // MARK: Connections

    private final nonisolated class Connection {
        enum Phase {
            case head
            case body(HTTPRequestHead, token: String)
            case answering
            case closing
        }

        let id: Int
        let link: NWConnection
        var phase = Phase.head
        var buffer = Data()
        var receiving = false
        var ended = false
        var answered = 0
        var deadline = 0
        var sentContinue = false

        init(id: Int, link: NWConnection) {
            self.id = id
            self.link = link
        }
    }

    private func accept(_ link: NWConnection) {
        guard connections.count < limits.maxConnections else {
            link.cancel()
            return
        }
        let id = nextConnectionID
        nextConnectionID += 1
        let connection = Connection(id: id, link: link)
        connections[id] = connection
        link.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.assumeIsolated { $0.linkEnded(id) }
            default: break
            }
        }
        link.start(queue: queue)
        armDeadline(connection)
        receive(connection)
    }

    private func linkEnded(_ id: Int) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.phase = .closing
    }

    private func armDeadline(_ connection: Connection) {
        connection.deadline += 1
        let generation = connection.deadline
        let id = connection.id
        queue.asyncAfter(deadline: .now() + limits.requestDeadline) { [weak self] in
            self?.assumeIsolated { $0.deadlinePassed(id, generation: generation) }
        }
    }

    private func deadlinePassed(_ id: Int, generation: Int) {
        guard let connection = connections[id], connection.deadline == generation else { return }
        switch connection.phase {
        case .head where connection.buffer.isEmpty:
            close(connection)
        case .head, .body:
            send(.failure(408, "The request took too long to arrive."), on: connection)
        case .answering, .closing:
            break
        }
    }

    private func receive(_ connection: Connection) {
        guard !connection.receiving, !connection.ended else { return }
        connection.receiving = true
        let id = connection.id
        connection.link.receive(minimumIncompleteLength: 1, maximumLength: Constants.readChunk) { [weak self] data, _, isComplete, error in
            self?.assumeIsolated { $0.received(id, data: data, isComplete: isComplete, failed: error != nil) }
        }
    }

    private func received(_ id: Int, data: Data?, isComplete: Bool, failed: Bool) {
        guard let connection = connections[id] else { return }
        connection.receiving = false
        if failed {
            close(connection)
            return
        }
        if let data { connection.buffer.append(data) }
        if isComplete { connection.ended = true }
        process(connection)
    }

    private func process(_ connection: Connection) {
        while connections[connection.id] != nil {
            switch connection.phase {
            case .answering, .closing:
                return
            case .head:
                switch HTTPHeadParser.parse(connection.buffer, maxBodyBytes: limits.maxBodyBytes) {
                case .incomplete:
                    if connection.ended { close(connection) } else { receive(connection) }
                    return
                case let .refused(response):
                    send(response, on: connection)
                    return
                case let .head(head):
                    connection.buffer.removeFirst(head.length)
                    switch MCPHTTP.checkHead(head, port: port) {
                    case let .refused(response):
                        send(response.closing(), on: connection)
                        return
                    case let .accepted(token):
                        connection.phase = .body(head, token: token)
                        connection.sentContinue = false
                    }
                }
            case let .body(head, token):
                guard connection.buffer.count >= head.bodyLength else {
                    if connection.ended {
                        close(connection)
                        return
                    }
                    if head.expectsContinue, !connection.sentContinue {
                        connection.sentContinue = true
                        connection.link.send(content: HTTPResponse.continueLine, completion: .idempotent)
                    }
                    receive(connection)
                    return
                }
                let body = Data(connection.buffer.prefix(head.bodyLength))
                connection.buffer.removeFirst(head.bodyLength)
                connection.phase = .answering
                answer(body, head: head, token: token, on: connection)
                return
            }
        }
    }

    private func answer(_ body: Data, head: HTTPRequestHead, token: String, on connection: Connection) {
        let id = connection.id
        let handler = handler
        Task(name: "Agent HTTP request") {
            let response: HTTPResponse = if let refusal = await handler.authenticate(token) {
                MCPHTTP.unauthorized(refusal)
            } else {
                switch MCPHTTP.route(body, head: head) {
                case let .respond(refused):
                    refused
                case let .dispatch(request):
                    await .json(handler.handle(request, .token(token)))
                }
            }
            self.answered(id, response: response, head: head)
        }
    }

    private func answered(_ id: Int, response: HTTPResponse, head: HTTPRequestHead) {
        guard let connection = connections[id] else { return }
        connection.answered += 1
        var response = response
        if head.closes || connection.answered >= limits.maxRequestsPerConnection || connection.ended {
            response.closes = true
        }
        send(response, on: connection)
    }

    private func send(_ response: HTTPResponse, on connection: Connection) {
        let id = connection.id
        connection.phase = response.closes ? .closing : .answering
        connection.link.send(content: response.serialized, completion: .contentProcessed { [weak self] error in
            self?.assumeIsolated { $0.sent(id, failed: error != nil) }
        })
    }

    private func sent(_ id: Int, failed: Bool) {
        guard let connection = connections[id] else { return }
        if failed {
            close(connection)
            return
        }
        guard case .answering = connection.phase else {
            close(connection)
            return
        }
        connection.phase = .head
        armDeadline(connection)
        process(connection)
    }

    private func close(_ connection: Connection) {
        connections.removeValue(forKey: connection.id)
        connection.phase = .closing
        connection.link.cancel()
    }
}

extension HTTPResponse {
    /// This response, closing its connection after it.
    nonisolated func closing() -> HTTPResponse {
        var response = self
        response.closes = true
        return response
    }
}
