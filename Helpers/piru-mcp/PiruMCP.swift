import Darwin
import Foundation
import Synchronization

// piru-mcp: the stdio end of Piru for Mac's MCP server. An agent client
// starts it; it relays newline-delimited JSON-RPC between the client's
// stdin/stdout and the Unix socket Piru listens on, sending the grant's token
// as the socket's first line. It reads no journal and decides nothing: every
// request is answered by Piru, or, while Piru is not running, with an error
// that says so.

private enum Exit {
    static let ok: Int32 = 0
    static let failure: Int32 = 1
    static let usage: Int32 = 64
}

private enum Limits {
    /// The longest line relayed either way: Piru's own limit.
    static let maxLineBytes = 1 << 20
    static let maxTokenFileBytes = 4_096
    /// How long the replies still owed may take after stdin closes.
    static let drainSeconds = 10
}

private let usage = """
usage: piru-mcp stdio [--token-file <path>]
       piru-mcp status [--token-file <path>]
       piru-mcp config <client> [--port <port>]

  stdio    Relay MCP between this process's stdin/stdout and Piru for Mac.
  status   Say whether Piru for Mac is answering agents, and whether the token works.
  config   Print the configuration for <client>: \(AgentClientConfig.allCases.map(\.rawValue).joined(separator: ", ")).
           It holds a placeholder where your grant's token goes.

The token comes from the \(AgentClientConfig.tokenVariable) environment variable or a file named
with --token-file; never from an argument, which every process on this Mac can read.
Turn the server on in Piru ▸ Settings ▸ AI & Agents.
"""

// MARK: - Entry

@main
enum PiruMCP {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else { fail(usage, code: Exit.usage) }
        let command = arguments.removeFirst()
        switch command {
        case "stdio":
            let options = Options.parse(arguments, positional: 0)
            exit(Stdio(token: options.token()).run())
        case "status":
            let options = Options.parse(arguments, positional: 0)
            exit(Status.run(token: options.token()))
        case "config":
            let options = Options.parse(arguments, positional: 1)
            guard let name = options.positional.first, let client = AgentClientConfig(rawValue: name) else {
                fail("Unknown client. Choose one of: \(AgentClientConfig.allCases.map(\.rawValue).joined(separator: ", ")).", code: Exit.usage)
            }
            let helper = Bundle.main.executableURL?.resolvingSymlinksInPath().path(percentEncoded: false) ?? CommandLine.arguments[0]
            print(client.snippet(helper: helper, port: options.port ?? 38_471, token: nil))
        case "-h", "--help", "help":
            print(usage)
        case "--version", "version":
            print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
        default:
            fail("Unknown command \(command).\n\n\(usage)", code: Exit.usage)
        }
    }
}

private func fail(_ message: String, code: Int32 = Exit.failure) -> Never {
    FileHandle.standardError.write(Data("piru-mcp: \(message)\n".utf8))
    exit(code)
}

private func note(_ message: String) {
    FileHandle.standardError.write(Data("piru-mcp: \(message)\n".utf8))
}

// MARK: - Options

private struct Options {
    var tokenFile: String?
    var port: UInt16?
    var positional: [String] = []

    static func parse(_ arguments: [String], positional count: Int) -> Options {
        var options = Options()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--token-file":
                guard index + 1 < arguments.count else { fail("--token-file needs a path.", code: Exit.usage) }
                options.tokenFile = arguments[index + 1]
                index += 2
            case "--port":
                guard index + 1 < arguments.count, let port = UInt16(arguments[index + 1]), port >= 1_024 else {
                    fail("--port needs a number from 1024 to 65535.", code: Exit.usage)
                }
                options.port = port
                index += 2
            case "--token":
                fail(
                    "Pass the token in \(AgentClientConfig.tokenVariable) or a --token-file, never as an argument: every process on this Mac can read arguments.",
                    code: Exit.usage,
                )
            default:
                guard !argument.hasPrefix("-"), options.positional.count < count else {
                    fail("Unexpected argument \(argument).\n\n\(usage)", code: Exit.usage)
                }
                options.positional.append(argument)
                index += 1
            }
        }
        return options
    }

    /// The token from `--token-file`, else from the environment, else `nil`.
    func token() -> String? {
        let raw: String?
        if let tokenFile {
            guard let handle = FileHandle(forReadingAtPath: tokenFile),
                  let data = try? handle.read(upToCount: Limits.maxTokenFileBytes)
            else {
                fail("Cannot read \(tokenFile). A sandboxed helper reads only files it is allowed to; \(AgentClientConfig.tokenVariable) always works.")
            }
            raw = String(bytes: data, encoding: .utf8)
        } else {
            raw = ProcessInfo.processInfo.environment[AgentClientConfig.tokenVariable]
        }
        guard let token = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else { return nil }
        guard token.utf8.count <= AgentSocketAddress.maxTokenLineBytes, token.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else {
            fail("The token is not one Piru made: it has spaces or characters outside printable ASCII.")
        }
        return token
    }
}

// MARK: - Socket

private enum Socket {
    /// The socket of the Piru this helper came inside.
    static func path() -> Result<String, AgentSocketAddress.Problem> {
        let bundleID = Bundle.main.object(forInfoDictionaryKey: AgentSocketAddress.bundleInfoEntry) as? String ?? ""
        return AgentSocketAddress.resolve(group: AgentSocketAddress.group(), bundleID: bundleID).map { $0.path(percentEncoded: false) }
    }

    /// A blocking connection to `path`, or `nil` when nothing answers.
    static func connect(_ path: String) -> Int32? {
        guard var address = POSIXSocket.address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            return nil
        }
        return fd
    }
}

/// Write all of `data` to `fd`, or say it could not.
private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        var offset = 0
        while offset < raw.count {
            let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }
}

/// Lines from a blocking descriptor, each without its newline. A line past
/// the limit is skipped to its end and reported as `nil` in its place.
private struct LineReader {
    let fd: Int32
    let limit: Int
    private var buffer = Data()
    private var skipping = false
    private var ended = false

    init(fd: Int32, limit: Int) {
        self.fd = fd
        self.limit = limit
    }

    enum Line {
        case line(Data)
        case oversized
        case end
    }

    mutating func next() -> Line {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                var line = Data(buffer[buffer.startIndex ..< newline])
                buffer.removeSubrange(buffer.startIndex ... newline)
                if skipping || line.count > limit {
                    skipping = false
                    return .oversized
                }
                if line.last == UInt8(ascii: "\r") { line.removeLast() }
                return .line(line)
            }
            if buffer.count > limit {
                skipping = true
                buffer.removeAll(keepingCapacity: true)
            }
            if ended {
                guard !buffer.isEmpty, !skipping else { return skipping ? .oversized : .end }
                let line = buffer
                buffer.removeAll()
                return .line(line)
            }
            let count = read(fd, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk[0 ..< count])
            } else if count < 0, errno == EINTR {
                continue
            } else {
                ended = true
            }
        }
    }
}

// MARK: - Messages

/// A request id as JSON-RPC allows it here: a string or an integer.
private enum RequestID: Hashable, Sendable {
    case string(String)
    case integer(Int)

    init?(_ value: Any?) {
        if let string = value as? String {
            self = .string(string)
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = Int(exactly: number.doubleValue) {
            self = .integer(integer)
        } else {
            return nil
        }
    }

    var json: Any {
        switch self {
        case let .string(string): string
        case let .integer(integer): integer
        }
    }
}

private enum Message {
    /// The id of a request (a message with a method and an id).
    static func requestID(_ line: Data) -> RequestID? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["method"] is String else { return nil }
        return RequestID(object["id"])
    }

    /// The id of a reply Piru sent, and whether it is the refusal of the token.
    static func reply(_ line: Data) -> (id: RequestID?, refusesToken: Bool) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return (nil, false) }
        let id = RequestID(object["id"])
        let error = object["error"] as? [String: Any]
        let code = (error?["data"] as? [String: Any])?["code"] as? String
        return (id, id == nil && code == "unauthorized")
    }

    /// A JSON-RPC error line Piru would send: `-31000` with a coded refusal.
    static func refusal(_ id: RequestID?, code: String, message: String, retryable: Bool) -> Data {
        error(id, code: -31_000, message: message, data: ["code": code, "message": message, "retryable": retryable])
    }

    static func error(_ id: RequestID?, code: Int, message: String, data: [String: Any]? = nil) -> Data {
        var error: [String: Any] = ["code": code, "message": message]
        if let data { error["data"] = data }
        var object: [String: Any] = ["jsonrpc": "2.0", "error": error]
        if let id { object["id"] = id.json }
        let encoded = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return encoded + Data("\n".utf8)
    }

    static let notRunning = "Piru for Mac is not running, or its MCP server is off. Open Piru and turn it on in Settings ▸ AI & Agents."
    static let unauthorized = "The token is missing, revoked or expired. Ask the person to make a new one in Piru."
}

// MARK: - stdio

/// The relay. stdin is read on the main thread, the socket on its own; both
/// write to stdout under one lock, a line at a time.
private final class Stdio: Sendable {
    private enum Mode {
        /// Not connected yet, or Piru was not running at the last request.
        case waiting
        case relaying(fd: Int32)
        /// Piru refused the token: every request is answered with that.
        case refused
    }

    private struct State {
        var mode = Mode.waiting
        /// Requests relayed to Piru and not yet answered.
        var pending: Set<RequestID> = []
    }

    private let token: String?
    private let state = Mutex(State())
    private let output = Mutex(())
    private let reader = DispatchSemaphore(value: 0)

    init(token: String?) {
        self.token = token
    }

    func run() -> Int32 {
        if token == nil {
            note("No token: set \(AgentClientConfig.tokenVariable) or pass --token-file. Piru will refuse every request.")
        }
        var stdin = LineReader(fd: STDIN_FILENO, limit: Limits.maxLineBytes)
        while true {
            switch stdin.next() {
            case .end:
                return finish()
            case .oversized:
                emit(Message.error(nil, code: -32_600, message: "A line is longer than Piru takes."))
            case let .line(line):
                guard !line.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) else { continue }
                forward(line)
            }
        }
    }

    private func forward(_ line: Data) {
        let id = Message.requestID(line)
        let mode = state.withLock { $0.mode }
        switch mode {
        case .refused:
            if let id { emit(Message.refusal(id, code: "unauthorized", message: Message.unauthorized, retryable: false)) }
        case .waiting:
            // Only a request is worth reaching Piru for; anything else waits.
            guard let id else { return }
            guard let fd = connect() else {
                emit(Message.refusal(id, code: "piru_not_running", message: Message.notRunning, retryable: true))
                return
            }
            send(line, id: id, on: fd)
        case let .relaying(fd):
            send(line, id: id, on: fd)
        }
    }

    private func connect() -> Int32? {
        guard case let .success(path) = Socket.path(), let fd = Socket.connect(path) else { return nil }
        guard writeAll(fd, Data(((token ?? "-") + "\n").utf8)) else {
            close(fd)
            return nil
        }
        state.withLock { $0.mode = .relaying(fd: fd) }
        let thread = Thread { [self] in readReplies(from: fd) }
        thread.name = "piru-mcp socket"
        thread.start()
        return fd
    }

    private func send(_ line: Data, id: RequestID?, on fd: Int32) {
        if let id { state.withLock { _ = $0.pending.insert(id) } }
        if !writeAll(fd, line + Data("\n".utf8)) {
            // The reader sees the close and answers what is pending.
            shutdown(fd, SHUT_RDWR)
        }
    }

    /// Relay Piru's replies until it closes the socket.
    private func readReplies(from fd: Int32) {
        defer { reader.signal() }
        var socket = LineReader(fd: fd, limit: Int.max)
        while case let .line(line) = socket.next() {
            let reply = Message.reply(line)
            if reply.refusesToken {
                let owed = state.withLock { state in
                    state.mode = .refused
                    defer { state.pending.removeAll() }
                    return state.pending
                }
                for id in owed {
                    emit(Message.refusal(id, code: "unauthorized", message: Message.unauthorized, retryable: false))
                }
                close(fd)
                return
            }
            if let id = reply.id { state.withLock { _ = $0.pending.remove(id) } }
            emit(line + Data("\n".utf8))
        }
        // Piru closed the connection: it quit, or its server was turned off.
        let (owed, refused) = state.withLock { state in
            defer { state.pending.removeAll() }
            if case .refused = state.mode { return (state.pending, true) }
            state.mode = .waiting
            return (state.pending, false)
        }
        close(fd)
        guard !refused else { return }
        for id in owed {
            emit(Message.refusal(id, code: "piru_not_running", message: Message.notRunning, retryable: true))
        }
        exit(Exit.ok)
    }

    /// stdin closed: let Piru answer what it owes, then exit.
    private func finish() -> Int32 {
        guard case let .relaying(fd) = state.withLock({ $0.mode }) else { return Exit.ok }
        shutdown(fd, SHUT_WR)
        _ = reader.wait(timeout: .now() + .seconds(Limits.drainSeconds))
        return Exit.ok
    }

    private func emit(_ data: Data) {
        output.withLock { _ in
            if !writeAll(STDOUT_FILENO, data) { exit(Exit.ok) }
        }
    }
}

// MARK: - status

private enum Status {
    static func run(token: String?) -> Int32 {
        let path: String
        switch Socket.path() {
        case let .success(found):
            path = found
        case let .failure(problem):
            print("Piru for Mac: cannot find its socket. \(problem.description)")
            return Exit.failure
        }
        guard let fd = Socket.connect(path) else {
            print("Piru for Mac: not answering at \(path).")
            print("Open Piru and turn on Settings ▸ AI & Agents ▸ Let Agents on This Mac Connect.")
            return Exit.failure
        }
        defer { close(fd) }
        print("Piru for Mac: answering at \(path).")
        guard let token else {
            print("Token: none. Set \(AgentClientConfig.tokenVariable) or pass --token-file to check one.")
            return Exit.ok
        }
        var time = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        let discover: [String: Any] = [
            "jsonrpc": "2.0", "id": 1, "method": "server/discover",
            "params": ["_meta": [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientCapabilities": [String: Any](),
                "io.modelcontextprotocol/clientInfo": ["name": "piru-mcp status", "version": "1"],
            ]],
        ]
        let list: [String: Any] = [
            "jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": discover["params"] ?? [:],
        ]
        guard let first = try? JSONSerialization.data(withJSONObject: discover),
              let second = try? JSONSerialization.data(withJSONObject: list),
              writeAll(fd, Data("\(token)\n".utf8) + first + Data("\n".utf8) + second + Data("\n".utf8))
        else {
            print("Token: could not be sent.")
            return Exit.failure
        }
        var reader = LineReader(fd: fd, limit: Int.max)
        var version: String?
        var tools: Int?
        while version == nil || tools == nil, case let .line(line) = reader.next() {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if Message.reply(line).refusesToken {
                print("Token: refused. Piru has no grant with this token; it may have been revoked or rotated.")
                return Exit.failure
            }
            let result = object["result"] as? [String: Any]
            switch RequestID(object["id"]) {
            case .integer(1):
                let info = (result?["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any]
                version = info?["version"] as? String ?? "?"
            case .integer(2):
                if let error = object["error"] as? [String: Any] {
                    print("Token: accepted, but listing tools failed: \(error["message"] as? String ?? "unknown error").")
                    return Exit.failure
                }
                tools = (result?["tools"] as? [Any])?.count ?? 0
            default:
                continue
            }
        }
        guard let version, let tools else {
            print("Token: no answer from Piru within 5 seconds.")
            return Exit.failure
        }
        print("Token: accepted. Piru \(version) offers this grant \(tools) tools.")
        return Exit.ok
    }
}
