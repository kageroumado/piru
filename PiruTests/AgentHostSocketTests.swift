#if os(macOS)
    import Darwin
    import Foundation
    import Testing
    @testable import Piru

    /// The Unix socket transport, end to end over a real socket in the test's
    /// own temporary folder, answering from the stand-in pipeline.
    @Suite("Agent host — Unix socket")
    @MainActor
    struct AgentHostSocketTests {
        private let backend = AgentHostStubBackend()
        private let folder: URL
        private let path: String

        init() throws {
            // Short, so the path fits a socket address inside a sandbox container.
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("s\(UInt32.random(in: 0 ... .max))")
            path = folder.appendingPathComponent("t.sock").path
            try #require(path.utf8.count <= AgentSocketAddress.maxPathBytes)
        }

        private func server(_ limits: AgentSocketLimits = .standard) -> AgentSocketServer {
            AgentSocketServer(
                path: path, handler: AgentTransportHandler(dispatcher: MCPDispatcher(backend: backend)), limits: limits,
            )
        }

        private func request(_ id: Int, _ method: String, _ params: [String: AgentJSON] = [:]) -> String {
            MCPFixtures.request(id: .integer(id), method, params).text
        }

        private func cleanUp(_ server: AgentSocketServer) async {
            await server.stop()
            try? FileManager.default.removeItem(at: folder)
        }

        // MARK: Path rules

        @Test
        func `The socket is named for the bundle and must fit a socket address`() {
            let container = URL(fileURLWithPath: "/Users/someone/Library/Group Containers/52K336H235.piru")
            let url = AgentSocketAddress.url(in: container, bundleID: "glass.kagerou.piru.dev")
            #expect(url.lastPathComponent == "glass.kagerou.piru.dev.sock")
            #expect((try? AgentSocketAddress.checked(url).get()) == url)
            let long = URL(fileURLWithPath: "/" + String(repeating: "a", count: AgentSocketAddress.maxPathBytes))
            guard case let .failure(.tooLong(_, bytes)) = AgentSocketAddress.checked(long) else {
                Issue.record("A 104-byte path was accepted")
                return
            }
            #expect(bytes == AgentSocketAddress.maxPathBytes + 1)
            #expect(AgentSocketAddress.resolve(group: nil, bundleID: "x") == .failure(.noGroup))
            #expect(AgentSocketAddress.resolve(group: "$(TeamIdentifierPrefix)piru", bundleID: "x") == .failure(.noGroup))
            #expect(AgentSocketAddress.resolve(group: ".piru", bundleID: "x") == .failure(.noGroup))
            #expect(POSIXSocket.address("/tmp/a\u{0}b") == nil)
        }

        @Test
        func `The socket is 0600 in a 0700 folder, and gone after stop`() async throws {
            let server = server()
            try await server.start()
            var info = stat()
            #expect(lstat(path, &info) == 0)
            #expect(info.st_mode & 0o777 == 0o600)
            #expect(lstat(folder.path, &info) == 0)
            #expect(info.st_mode & 0o777 == 0o700)
            await cleanUp(server)
            #expect(!FileManager.default.fileExists(atPath: path))
        }

        @Test
        func `A stale socket is replaced; a live one and a regular file are refused and left`() async throws {
            let first = server()
            try await first.start()
            let second = server()
            await #expect(throws: AgentSocketError.inUse(path: path)) { try await second.start() }
            await first.stop()

            // A socket file nothing answers at: what a crash leaves.
            let raw = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = try #require(POSIXSocket.address(path))
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(raw, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            #expect(bound == 0)
            close(raw)
            let third = server()
            try await third.start()
            await third.stop()

            FileManager.default.createFile(atPath: path, contents: Data("keep".utf8))
            let fourth = server()
            await #expect(throws: AgentSocketError.occupied(path: path)) { try await fourth.start() }
            #expect(FileManager.default.contents(atPath: path) == Data("keep".utf8))
            try? FileManager.default.removeItem(at: folder)
        }

        // MARK: Conversation

        @Test
        func `The token line, then requests answered by id`() async throws {
            let server = server()
            try await server.start()
            let client = try SocketTestClient(path: path)
            try await client.send([AgentHostStubBackend.goodToken, request(1, "tools/list"), request(2, "server/discover")])
            let replies = try await client.readLines(2)
            let ids = Set(replies.compactMap { AgentJSON(text: $0)?["id"] })
            #expect(ids == [.integer(1), .integer(2)])
            #expect(replies.allSatisfy { AgentJSON(text: $0)?["result"]?["resultType"] == .string("complete") })
            client.close()
            await cleanUp(server)
        }

        @Test
        func `A wrong token gets one error line and the connection closes`() async throws {
            let server = server()
            try await server.start()
            let client = try SocketTestClient(path: path)
            try await client.send(["piru_ag_wrong", request(1, "tools/list")])
            let replies = try await client.readLines(1)
            let reply = try #require(replies.first.flatMap { AgentJSON(text: $0) })
            #expect(reply["error"]?["data"]?["code"] == .string("unauthorized"))
            #expect(reply["id"] == nil)
            #expect(try await client.readToEnd().isEmpty)
            #expect(backend.calls.isEmpty)
            client.close()
            await cleanUp(server)
        }

        @Test
        func `A connection that sends no token is closed at the deadline`() async throws {
            var limits = AgentSocketLimits.standard
            limits.tokenDeadline = .milliseconds(200)
            let server = server(limits)
            try await server.start()
            let client = try SocketTestClient(path: path)
            #expect(try await client.readToEnd().isEmpty)
            client.close()
            await cleanUp(server)
        }

        @Test
        func `A line past the limit is refused and the connection closes`() async throws {
            var limits = AgentSocketLimits.standard
            limits.maxLineBytes = 1_024
            let server = server(limits)
            try await server.start()
            let client = try SocketTestClient(path: path)
            try await client.send([AgentHostStubBackend.goodToken, String(repeating: "x", count: 4_096)])
            let replies = try await client.readLines(1)
            #expect(AgentJSON(text: replies.first ?? "")?["error"]?["code"] == .integer(MCPErrorCode.invalidRequest))
            #expect(try await client.readToEnd().isEmpty)
            client.close()
            await cleanUp(server)
        }

        @Test
        func `Malformed lines are answered and the connection stays open`() async throws {
            let server = server()
            try await server.start()
            let client = try SocketTestClient(path: path)
            try await client.send([AgentHostStubBackend.goodToken, "not json", "[1]", "", request(3, "tools/list")])
            let replies = try await client.readLines(3).compactMap { AgentJSON(text: $0) }
            #expect(replies.count { $0["error"] != nil } == 2)
            #expect(replies.contains { $0["id"] == .integer(3) && $0["result"] != nil })
            client.close()
            await cleanUp(server)
        }

        @Test
        func `A cancelled request is never answered`() async throws {
            let gate = TestGate()
            backend.gate = { await gate.wait() }
            let server = server()
            try await server.start()
            let client = try SocketTestClient(path: path)
            let cancel = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\",\"params\":{\"requestId\":5}}"
            try await client.send([
                AgentHostStubBackend.goodToken, request(5, "tools/call", ["name": .string("piru_echo")]), cancel,
                request(6, "tools/list"),
            ])
            let replies = try await client.readLines(1)
            #expect(AgentJSON(text: replies.first ?? "")?["id"] == .integer(6))
            gate.open()
            #expect(try await client.readLines(1, timeout: 1).isEmpty)
            client.close()
            await cleanUp(server)
        }

        @Test
        func `Half-closing after a request still gets its answer`() async throws {
            let server = server()
            try await server.start()
            let client = try SocketTestClient(path: path)
            try await client.send([AgentHostStubBackend.goodToken, request(9, "tools/list")])
            client.shutdownWriting()
            let replies = try await client.readLines(1)
            #expect(AgentJSON(text: replies.first ?? "")?["id"] == .integer(9))
            #expect(try await client.readToEnd().isEmpty)
            client.close()
            await cleanUp(server)
        }
    }

    /// Something a test opens once the work it holds back may finish.
    @MainActor
    final class TestGate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            for continuation in waiting {
                continuation.resume()
            }
            waiting.removeAll()
        }
    }

    /// A blocking client for the socket, run off the main actor so the server
    /// can answer on it meanwhile.
    final nonisolated class SocketTestClient: Sendable {
        let fd: Int32

        init(path: String) throws {
            fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard var address = POSIXSocket.address(path) else { throw AgentSocketError.address(.noGroup) }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard connected == 0 else { throw AgentSocketError.system(call: "connect", code: errno) }
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        }

        @concurrent
        func send(_ lines: [String]) async throws {
            let data = Data((lines.joined(separator: "\n") + "\n").utf8)
            var offset = 0
            while offset < data.count {
                let written = data[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                guard written > 0 else { throw AgentSocketError.system(call: "write", code: errno) }
                offset += written
            }
        }

        /// Up to `count` lines, or fewer when the server closes or `timeout`
        /// seconds pass without a byte.
        @concurrent
        func readLines(_ count: Int, timeout: Int = 5) async throws -> [String] {
            var time = timeval(tv_sec: timeout, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
            var received = Data()
            var byte: UInt8 = 0
            var lines: [String] = []
            while lines.count < count, read(fd, &byte, 1) == 1 {
                if byte == UInt8(ascii: "\n") {
                    lines.append(String(bytes: received, encoding: .utf8) ?? "")
                    received.removeAll()
                } else {
                    received.append(byte)
                }
            }
            return lines
        }

        /// Everything until the server closes; empty when it closes at once.
        @concurrent
        func readToEnd(timeout: Int = 5) async throws -> Data {
            var time = timeval(tv_sec: timeout, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
            var received = Data()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while true {
                let count = read(fd, &buffer, buffer.count)
                if count > 0 {
                    received.append(contentsOf: buffer[0 ..< count])
                    continue
                }
                guard count == 0 else { throw AgentSocketError.system(call: "read", code: errno) }
                return received
            }
        }

        func shutdownWriting() {
            shutdown(fd, SHUT_WR)
        }

        func close() {
            Darwin.close(fd)
        }
    }
#endif
