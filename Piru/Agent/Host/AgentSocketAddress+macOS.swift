import Darwin
import Foundation

/// Where Piru for Mac listens for agents, and the rules a path must meet.
/// Compiled into the app and into `piru-mcp`, so both find the same socket.
///
/// The socket lives in a Team-ID-prefixed App Group container
/// (`~/Library/Group Containers/<Team ID>.piru/`): the one place a sandboxed
/// helper can reach a socket another sandboxed process made, and a group of
/// that kind needs no provisioning profile, which a bare executable has
/// nowhere to embed. Each app's bundle identifier names its own socket, so
/// the development build never answers for the installed one.
nonisolated enum AgentSocketAddress {
    /// The Info.plist key both the app and the helper read the group from:
    /// the team identifier, then `.piru`.
    static let groupInfoEntry = "PiruAgentGroup"
    /// The Info.plist key that names the app's bundle identifier in the
    /// helper, whose own identifier is the app's with `.mcp` after it.
    static let bundleInfoEntry = "PiruBundleID"
    static let fileExtension = "sock"
    /// `sockaddr_un.sun_path` holds 104 bytes, its terminating NUL among them.
    static let maxPathBytes = 103

    /// The longest first line a connection may send: the bearer token.
    static let maxTokenLineBytes = 512

    enum Problem: Error, Equatable, Sendable {
        /// The build carries no agent group (a build without the key).
        case noGroup
        /// The system gave no container for the group: the entitlement is missing.
        case noContainer(group: String)
        case tooLong(path: String, bytes: Int)

        /// English, for the helper's error output and logs. The app shows
        /// its own localized sentence for each case.
        var description: String {
            switch self {
            case .noGroup:
                "This build of Piru names no agent group (\(AgentSocketAddress.groupInfoEntry) is missing from its Info.plist)."
            case let .noContainer(group):
                "macOS gave no container for the group \(group); the build may lack its application-groups entitlement."
            case let .tooLong(path, bytes):
                "The socket path is \(bytes) bytes, longer than the \(AgentSocketAddress.maxPathBytes) a Unix socket allows: \(path)"
            }
        }
    }

    /// The socket of the app with bundle identifier `bundleID` in `container`.
    static func url(in container: URL, bundleID: String) -> URL {
        container.appendingPathComponent("\(bundleID).\(fileExtension)", isDirectory: false)
    }

    /// `url` when its path fits a Unix socket address, else why not.
    static func checked(_ url: URL) -> Result<URL, Problem> {
        let path = url.path(percentEncoded: false)
        let bytes = path.utf8.count
        return bytes <= maxPathBytes ? .success(url) : .failure(.tooLong(path: path, bytes: bytes))
    }

    /// The socket of the app with bundle identifier `bundleID`, in the
    /// container of `group`.
    static func resolve(group: String?, bundleID: String) -> Result<URL, Problem> {
        // A group whose team prefix expanded to nothing (".piru") names no container of ours.
        guard let group, !group.isEmpty, !group.hasPrefix("$("), !group.hasPrefix(".") else { return .failure(.noGroup) }
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return .failure(.noContainer(group: group))
        }
        return checked(url(in: container, bundleID: bundleID))
    }

    /// The group named in `bundle`'s Info.plist.
    static func group(in bundle: Bundle = .main) -> String? {
        bundle.object(forInfoDictionaryKey: groupInfoEntry) as? String
    }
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
