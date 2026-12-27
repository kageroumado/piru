import Darwin
import Foundation
import Synchronization

/// How much one socket server lets its clients hold.
nonisolated struct AgentSocketLimits: Sendable {
    /// The longest line, in bytes: one JSON-RPC message.
    var maxLineBytes = MCPProtocol.maxMessageBytes
    var maxConnections = 16
    /// Requests one connection may have under way. Past it the connection is
    /// not read until one finishes, so a client that floods waits instead of
    /// queuing work.
    var maxInFlight = 8
    /// Replies queued for a client that is not reading them. Past it the
    /// connection closes.
    var maxQueuedReplyBytes = 32 << 20
    /// How long a new connection has to send its token.
    var tokenDeadline: DispatchTimeInterval = .seconds(10)

    static let standard = AgentSocketLimits()
}

nonisolated enum AgentSocketError: Error, Equatable, Sendable {
    case address(AgentSocketAddress.Problem)
    /// Another process answers at the path: a second copy of this build.
    case inUse(path: String)
    /// Something that is not a socket sits at the path. It is left alone.
    case occupied(path: String)
    /// The folder is not a directory of this user's.
    case unsafeDirectory(path: String)
    case system(call: String, code: Int32)
}

/// The Unix socket agents reach Piru for Mac through: newline-delimited
/// JSON-RPC, the framing of MCP's stdio transport over a stream socket.
///
/// The first line of a connection is the bearer token; a token that names no
/// grant gets one error line and the connection closes. Every line after it
/// is one message, answered in any order (by `id`). Only a process of the
/// same user connects (`getpeereid`), the directory is 0700 and the socket
/// 0600.
///
/// Reads and writes run on the server's own serial queue, which is also the
/// actor's executor, so the file descriptors' event handlers enter the actor
/// synchronously. Only the token check and each request hop to the main actor.
actor AgentSocketServer {
    nonisolated let path: String
    private let limits: AgentSocketLimits
    private let handler: AgentTransportHandler
    /// Told the number of authenticated connections, with a sequence number
    /// that only grows: deliveries can arrive out of order.
    private let onClientsChanged: @Sendable (_ sequence: Int, _ count: Int) -> Void
    private let queue = DispatchSerialQueue(label: "glass.kagerou.piru.agent-socket")

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private var listener: DispatchSourceRead?
    private var listenFD: Int32 = -1
    /// The device and inode of the socket file this server made, so a stop
    /// removes that file and never one another process put there since.
    private var boundFile: (device: dev_t, inode: ino_t)?
    private var connections: [Int: Connection] = [:]
    private var nextConnectionID = 0
    private var clientsSequence = 0

    private enum Constants {
        static let backlog: Int32 = 16
        static let readChunk = 65_536
        static let newline = UInt8(ascii: "\n")
        static let carriageReturn = UInt8(ascii: "\r")
    }

    init(
        path: String, handler: AgentTransportHandler, limits: AgentSocketLimits = .standard,
        onClientsChanged: @escaping @Sendable (_ sequence: Int, _ count: Int) -> Void = { _, _ in },
    ) {
        self.path = path
        self.handler = handler
        self.limits = limits
        self.onClientsChanged = onClientsChanged
    }

    var isListening: Bool {
        listener != nil
    }

    // MARK: Listening

    /// Bind and listen. A socket file left by a Piru that did not stop is
    /// removed, once nothing answers at it.
    func start() throws {
        guard listener == nil else { return }
        if case let .failure(problem) = AgentSocketAddress.checked(URL(fileURLWithPath: path)) {
            throw AgentSocketError.address(problem)
        }
        try prepareDirectory()
        try clearStaleSocket()
        guard var address = POSIXSocket.address(path) else {
            throw AgentSocketError.address(.tooLong(path: path, bytes: path.utf8.count))
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentSocketError.system(call: "socket", code: errno) }
        var listening = false
        defer { if !listening { Darwin.close(fd) } }
        try POSIXSocket.configure(fd)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { throw AgentSocketError.system(call: "bind", code: errno) }
        // The path is ours from here: any failure removes it.
        var info = stat()
        guard chmod(path, 0o600) == 0, lstat(path, &info) == 0, listen(fd, Constants.backlog) == 0 else {
            let code = errno
            unlink(path)
            throw AgentSocketError.system(call: "listen", code: code)
        }
        boundFile = (info.st_dev, info.st_ino)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.assumeIsolated { $0.acceptPending() }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.activate()
        listener = source
        listenFD = fd
        listening = true
    }

    /// Close every connection, stop listening and remove the socket file.
    func stop() {
        for connection in Array(connections.values) {
            drop(connection)
        }
        listener?.cancel()
        listener = nil
        listenFD = -1
        if let boundFile {
            var info = stat()
            if lstat(path, &info) == 0, info.st_dev == boundFile.device, info.st_ino == boundFile.inode {
                unlink(path)
            }
        }
        boundFile = nil
    }

    /// The socket's folder exists, is this user's directory, and is 0700.
    private func prepareDirectory() throws {
        let directory = (path as NSString).deletingLastPathComponent
        var info = stat()
        if lstat(directory, &info) != 0 {
            guard errno == ENOENT else { throw AgentSocketError.system(call: "lstat", code: errno) }
            guard mkdir(directory, 0o700) == 0 || errno == EEXIST else {
                throw AgentSocketError.system(call: "mkdir", code: errno)
            }
            guard lstat(directory, &info) == 0 else { throw AgentSocketError.system(call: "lstat", code: errno) }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw AgentSocketError.unsafeDirectory(path: directory)
        }
        if info.st_mode & 0o077 != 0, chmod(directory, 0o700) != 0 {
            throw AgentSocketError.system(call: "chmod", code: errno)
        }
    }

    /// Remove a socket file nothing answers at. Anything else at the path
    /// (a live server, a regular file, a link) is refused and left alone.
    private func clearStaleSocket() throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw AgentSocketError.system(call: "lstat", code: errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK else { throw AgentSocketError.occupied(path: path) }
        if POSIXSocket.answers(at: path) { throw AgentSocketError.inUse(path: path) }
        guard unlink(path) == 0 || errno == ENOENT else { throw AgentSocketError.system(call: "unlink", code: errno) }
    }

    private func acceptPending() {
        while listenFD >= 0 {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            guard (try? POSIXSocket.configure(fd)) != nil, POSIXSocket.peerIsThisUser(fd) else {
                Darwin.close(fd)
                continue
            }
            guard connections.count < limits.maxConnections else {
                // Best effort: one line saying why, then the door shuts.
                if let line = MCPReply.error(
                    nil, code: MCPErrorCode.internalError, message: "Piru is answering too many agents at once.",
                ).line {
                    _ = (line + [Constants.newline]).withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                }
                Darwin.close(fd)
                continue
            }
            open(fd)
        }
    }

    // MARK: Connections

    /// One client. Owned by the actor and touched only on its queue.
    private final nonisolated class Connection {
        enum Phase {
            case awaitingToken
            case authenticating
            case open
            /// Writing what is queued, then closing.
            case closing
        }

        let id: Int
        let fd: Int32
        let reader: DispatchSourceRead
        let writer: DispatchSourceWrite
        var phase = Phase.awaitingToken
        var token = ""
        var inbound = Data()
        var outbound = Data()
        var readerSuspended = false
        var writerSuspended = false
        /// The peer closed its side: what is buffered is still answered.
        var ended = false
        var inFlight: [MCPRequestID: Task<Void, Never>] = [:]

        init(id: Int, fd: Int32, reader: DispatchSourceRead, writer: DispatchSourceWrite) {
            self.id = id
            self.fd = fd
            self.reader = reader
            self.writer = writer
        }
    }

    /// Closes a descriptor once both of its event sources are cancelled.
    private final nonisolated class DescriptorCloser: Sendable {
        let fd: Int32
        private let remaining = Mutex(2)

        init(_ fd: Int32) {
            self.fd = fd
        }

        func release() {
            if remaining.withLock({ count in
                count -= 1
                return count == 0
            }) {
                Darwin.close(fd)
            }
        }
    }

    private func open(_ fd: Int32) {
        let id = nextConnectionID
        nextConnectionID += 1
        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let writer = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        let closer = DescriptorCloser(fd)
        reader.setEventHandler { [weak self] in
            self?.assumeIsolated { $0.readable(id) }
        }
        writer.setEventHandler { [weak self] in
            self?.assumeIsolated { $0.writable(id) }
        }
        reader.setCancelHandler { closer.release() }
        writer.setCancelHandler { closer.release() }
        let connection = Connection(id: id, fd: fd, reader: reader, writer: writer)
        connections[id] = connection
        reader.activate()
        writer.activate()
        // A write source fires whenever the socket can take bytes; it runs
        // only while replies are waiting.
        writer.suspend()
        connection.writerSuspended = true
        queue.asyncAfter(deadline: .now() + limits.tokenDeadline) { [weak self] in
            self?.assumeIsolated { $0.tokenDeadlinePassed(id) }
        }
    }

    private func tokenDeadlinePassed(_ id: Int) {
        guard let connection = connections[id], connection.phase == .awaitingToken else { return }
        drop(connection)
    }

    private func readable(_ id: Int) {
        guard let connection = connections[id] else { return }
        var chunk = [UInt8](repeating: 0, count: Constants.readChunk)
        // Read what is there, but never more than one line's worth past the
        // limit: the rest waits in the kernel until this is framed.
        while connection.inbound.count <= limits.maxLineBytes + Constants.readChunk {
            let count = chunk.withUnsafeMutableBytes { read(connection.fd, $0.baseAddress, $0.count) }
            if count > 0 {
                connection.inbound.append(contentsOf: chunk[0 ..< count])
                continue
            }
            if count == 0 {
                connection.ended = true
                pauseReading(connection)
                break
            }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { break }
            drop(connection)
            return
        }
        process(connection)
    }

    /// Frame and act on every complete line the connection may act on now.
    private func process(_ connection: Connection) {
        while connections[connection.id] != nil {
            switch connection.phase {
            case .authenticating, .closing:
                return
            case .open where connection.inFlight.count >= limits.maxInFlight:
                pauseReading(connection)
                return
            case .awaitingToken, .open:
                break
            }
            let limit = connection.phase == .awaitingToken ? AgentSocketAddress.maxTokenLineBytes : limits.maxLineBytes
            guard let newline = connection.inbound.firstIndex(of: Constants.newline) else {
                if connection.inbound.count > limit {
                    refuseOversized(connection)
                } else if connection.ended {
                    if connection.inFlight.isEmpty { closeAfterWriting(connection) }
                } else {
                    resumeReading(connection)
                }
                return
            }
            var line = Data(connection.inbound[connection.inbound.startIndex ..< newline])
            connection.inbound.removeSubrange(connection.inbound.startIndex ... newline)
            if line.last == Constants.carriageReturn { line.removeLast() }
            if line.count > limit {
                refuseOversized(connection)
                return
            }
            if line.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { continue }
            switch connection.phase {
            case .awaitingToken: authenticate(connection, line: line)
            case .open: dispatch(connection, line: line)
            case .authenticating, .closing: return
            }
        }
    }

    private func authenticate(_ connection: Connection, line: Data) {
        guard let token = String(bytes: line, encoding: .utf8)?.trimmingCharacters(in: .whitespaces),
              !token.isEmpty, token.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F })
        else {
            refuseToken(connection, .unauthorized)
            return
        }
        connection.phase = .authenticating
        pauseReading(connection)
        let id = connection.id
        let handler = handler
        Task(name: "Agent socket token") {
            let refusal = await handler.authenticate(token)
            self.tokenChecked(id, token: token, refusal: refusal)
        }
    }

    private func tokenChecked(_ id: Int, token: String, refusal: AgentError?) {
        guard let connection = connections[id], connection.phase == .authenticating else { return }
        if let refusal {
            refuseToken(connection, refusal)
            return
        }
        connection.token = token
        connection.phase = .open
        reportClients()
        process(connection)
    }

    private func refuseToken(_ connection: Connection, _ error: AgentError) {
        send(MCPReply.refusal(nil, error), on: connection)
        closeAfterWriting(connection)
    }

    private func refuseOversized(_ connection: Connection) {
        send(.error(nil, code: MCPErrorCode.invalidRequest, message: "A line is longer than Piru takes."), on: connection)
        closeAfterWriting(connection)
    }

    private func dispatch(_ connection: Connection, line: Data) {
        switch MCPWire.parse(line) {
        case let .request(request):
            guard connection.inFlight[request.id] == nil else {
                send(
                    .error(request.id, code: MCPErrorCode.invalidRequest, message: "A request with this id is still being answered."),
                    on: connection,
                )
                return
            }
            let id = connection.id
            let caller = AgentCaller.token(connection.token)
            let handler = handler
            connection.inFlight[request.id] = Task(name: "Agent socket request") {
                let reply = await handler.handle(request, caller)
                self.requestFinished(id, request: request.id, reply: reply)
            }
        case let .notification(notification):
            // A cancelled request is answered by nothing more, as the
            // specification asks. What it already started still finishes.
            if let cancelled = notification.cancelledRequest, let task = connection.inFlight.removeValue(forKey: cancelled) {
                task.cancel()
            }
        case .response:
            break
        case let .malformed(reply):
            send(reply, on: connection)
        }
    }

    private func requestFinished(_ id: Int, request: MCPRequestID, reply: MCPReply) {
        guard let connection = connections[id], connection.inFlight.removeValue(forKey: request) != nil else { return }
        send(reply, on: connection)
        if reply.endsConnection {
            closeAfterWriting(connection)
            return
        }
        process(connection)
    }

    // MARK: Writing

    private func send(_ reply: MCPReply, on connection: Connection) {
        guard let line = reply.line, connections[connection.id] != nil else { return }
        connection.outbound.append(line)
        connection.outbound.append(Constants.newline)
        guard connection.outbound.count <= limits.maxQueuedReplyBytes else {
            drop(connection)
            return
        }
        flush(connection)
    }

    private func writable(_ id: Int) {
        guard let connection = connections[id] else { return }
        flush(connection)
    }

    private func flush(_ connection: Connection) {
        while !connection.outbound.isEmpty {
            let count = connection.outbound.withUnsafeBytes { write(connection.fd, $0.baseAddress, $0.count) }
            if count > 0 {
                connection.outbound.removeFirst(count)
                continue
            }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                if connection.writerSuspended {
                    connection.writer.resume()
                    connection.writerSuspended = false
                }
                return
            }
            drop(connection)
            return
        }
        if !connection.writerSuspended {
            connection.writer.suspend()
            connection.writerSuspended = true
        }
        if connection.phase == .closing { drop(connection) }
    }

    // MARK: Closing

    private func closeAfterWriting(_ connection: Connection) {
        connection.phase = .closing
        pauseReading(connection)
        for task in connection.inFlight.values {
            task.cancel()
        }
        connection.inFlight.removeAll()
        if connection.outbound.isEmpty { drop(connection) }
    }

    private func drop(_ connection: Connection) {
        guard connections.removeValue(forKey: connection.id) != nil else { return }
        for task in connection.inFlight.values {
            task.cancel()
        }
        connection.inFlight.removeAll()
        // A suspended source cannot be cancelled: resume it first.
        if connection.writerSuspended {
            connection.writer.resume()
            connection.writerSuspended = false
        }
        if connection.readerSuspended {
            connection.reader.resume()
            connection.readerSuspended = false
        }
        connection.writer.cancel()
        connection.reader.cancel()
        reportClients()
    }

    private func pauseReading(_ connection: Connection) {
        guard !connection.readerSuspended else { return }
        connection.reader.suspend()
        connection.readerSuspended = true
    }

    private func resumeReading(_ connection: Connection) {
        guard connection.readerSuspended, !connection.ended else { return }
        connection.reader.resume()
        connection.readerSuspended = false
    }

    private func reportClients() {
        clientsSequence += 1
        onClientsChanged(clientsSequence, connections.values.count { $0.phase == .open })
    }
}

/// The few socket calls both ends make, with Swift's types around them.
nonisolated enum POSIXSocket {
    /// `path` as a Unix socket address, or `nil` when it does not fit.
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard !bytes.isEmpty, bytes.count < capacity, !bytes.contains(0) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    /// Close on exec, never block, and never raise SIGPIPE on a write to a
    /// peer that left: the write fails with EPIPE instead.
    static func configure(_ fd: Int32) throws {
        var one: Int32 = 1
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0
        else { throw AgentSocketError.system(call: "fcntl", code: errno) }
    }

    /// Whether the process at the other end runs as this user.
    static func peerIsThisUser(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 && uid == getuid()
    }

    /// Whether something accepts connections at `path` now.
    static func answers(at path: String) -> Bool {
        guard var address = address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return connected == 0
    }
}
