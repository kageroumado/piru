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
    /// `$(TeamIdentifierPrefix)piru`.
    static let groupInfoKey = "PiruAgentGroup"
    /// The Info.plist key that names the app's bundle identifier in the
    /// helper, whose own identifier is the app's with `.mcp` after it.
    static let bundleInfoKey = "PiruBundleID"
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
                "This build of Piru names no agent group (\(AgentSocketAddress.groupInfoKey) is missing from its Info.plist)."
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
        guard let group, !group.isEmpty, !group.hasPrefix("$(") else { return .failure(.noGroup) }
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return .failure(.noContainer(group: group))
        }
        return checked(url(in: container, bundleID: bundleID))
    }

    /// The group named in `bundle`'s Info.plist.
    static func group(in bundle: Bundle = .main) -> String? {
        bundle.object(forInfoDictionaryKey: groupInfoKey) as? String
    }
}
