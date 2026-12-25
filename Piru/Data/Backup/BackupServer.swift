import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A server the user runs or rents that keeps the encrypted backup: piru-backup, Nextcloud, a NAS,
/// anything that speaks WebDAV over https.
nonisolated struct BackupServer: Equatable, Sendable {
    /// The folder the backup goes in, ending in a slash.
    let folder: URL
    let user: String

    /// The server's name, as screens show it.
    var name: String {
        folder.host() ?? folder.absoluteString
    }

    var file: URL {
        folder.appending(path: BackupManager.backupFilename)
    }

    /// Where an upload goes until all of it has arrived.
    var partialFile: URL {
        folder.appending(path: "\(BackupManager.backupFilename).part")
    }

    /// The folder a typed address names, with `https://` filled in when it is left out. Any other
    /// scheme is refused: the password goes with every request.
    static func folder(typed text: String) throws(BackupServerError) -> URL {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = text.range(of: "://") {
            guard text[..<scheme.lowerBound].lowercased() == "https" else { throw .notHTTPS }
        } else {
            text = "https://\(text)"
        }
        if !text.hasSuffix("/") { text += "/" }
        guard let components = URLComponents(string: text), let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              let url = components.url
        else { throw .badAddress }
        return url
    }
}

nonisolated enum BackupServerError: Error, LocalizedError, Equatable {
    case badAddress
    case notHTTPS
    case noAnswer(String)
    case certificate(String)
    case wrongPassword
    /// Something answered that keeps no files over WebDAV.
    case notWebDAV(String)
    case full
    case refused(status: Int)
    /// The password is not on this device: a device backup brought the address back without it.
    case passwordMissing

    var errorDescription: String? {
        switch self {
        case .badAddress:
            String(localized: "Enter the server's address, like backup.example.org.")
        case .notHTTPS:
            String(localized: "Piru connects to backup servers over HTTPS only.")
        case let .noAnswer(host):
            String(localized: "No response from \(host). Check the address and verify the server is running.")
        case let .certificate(host):
            String(localized: "\(host) has a certificate this device doesn't trust.")
        case .wrongPassword:
            String(localized: "The server didn't accept the username or password.")
        case let .notWebDAV(host):
            String(localized: "\(host) responded, but does not support WebDAV file storage at this address.")
        case .full:
            String(localized: "The server has no room for the backup.")
        case let .refused(status):
            String(localized: "The server refused the backup (error \(status)).")
        case .passwordMissing:
            String(localized: "Enter the server's password again to keep backing up.")
        }
    }
}

/// The WebDAV requests a backup takes. The password goes with each one, to the address the user
/// typed and nowhere else: a redirect is refused.
nonisolated struct BackupServerClient: Sendable {
    let user: String
    let password: String
    var session: URLSession = SyncRelayTransport.sharedSession

    /// Nextcloud's and ownCloud's WebDAV address, for a user who types only the server's name.
    private static let nextcloudPath = "remote.php/webdav/Piru/"
    private static let answerLimit = 1 << 20

    // MARK: Connecting

    /// The server `address` names, once a backup can be kept there: its folder is made when it is
    /// missing.
    func connect(to address: String) async throws -> BackupServer {
        let typed = try BackupServer.folder(typed: address)
        do {
            return try await ready(typed)
        } catch BackupServerError.notWebDAV where typed.path().allSatisfy({ $0 == "/" }) {
            return try await ready(typed.appending(path: Self.nextcloudPath, directoryHint: .isDirectory))
        }
    }

    private func ready(_ folder: URL) async throws -> BackupServer {
        let host = folder.host() ?? ""
        let (_, status) = try await send("PROPFIND", folder, headers: ["Depth": "0"])
        switch status {
        case 207: break
        case 404, 409: try await makeFolder(folder)
        case 401: throw BackupServerError.wrongPassword
        case 500...: throw BackupServerError.refused(status: status)
        default: throw BackupServerError.notWebDAV(host)
        }
        return BackupServer(folder: folder, user: user)
    }

    private func makeFolder(_ folder: URL) async throws {
        switch try await send("MKCOL", folder).status {
        case 201: return
        case 401: throw BackupServerError.wrongPassword
        case 507: throw BackupServerError.full
        default: throw BackupServerError.notWebDAV(folder.host() ?? "")
        }
    }

    // MARK: The backup

    /// The backup the server holds, `nil` when there is none.
    func read(from server: BackupServer) async throws -> Data? {
        let (data, status) = try await send("GET", server.file, limit: BackupCrypto.maxEnvelopeBytes)
        if status == 404 { return nil }
        try Self.check(status)
        return data
    }

    /// Replaces the backup on the server. It is uploaded beside the last one and renamed over it,
    /// so an upload that breaks off leaves the last one whole.
    func write(_ envelope: Data, to server: BackupServer) async throws {
        var status = try await send("PUT", server.partialFile, body: envelope).status
        if status == 404 || status == 409 {
            // The folder was deleted since.
            try await makeFolder(server.folder)
            status = try await send("PUT", server.partialFile, body: envelope).status
        }
        try Self.check(status)
        let move = try await send("MOVE", server.partialFile, headers: [
            "Destination": server.file.absoluteString, "Overwrite": "T",
        ])
        guard !(200 ..< 300).contains(move.status) else { return }
        // A proxy that rewrites addresses makes some servers refuse a rename to the address this
        // device knows.
        try await Self.check(send("PUT", server.file, body: envelope).status)
        _ = try? await send("DELETE", server.partialFile)
    }

    private static func check(_ status: Int) throws(BackupServerError) {
        switch status {
        case 200 ..< 300: return
        case 401: throw .wrongPassword
        case 413, 507: throw .full
        default: throw .refused(status: status)
        }
    }

    // MARK: Requests

    private func send(
        _ method: String, _ url: URL, headers: [String: String] = [:], body: Data? = nil, limit: Int = answerLimit,
    ) async throws -> (data: Data, status: Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Basic \(Data("\(user):\(password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, answer) = try await SyncRelayTransport.answer(to: request, in: session, limit: limit)
            return (data, answer.statusCode)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            let host = url.host() ?? ""
            throw SyncServerCheck.certificateCodes.contains(error.code)
                ? BackupServerError.certificate(host) : BackupServerError.noAnswer(host)
        } catch is SyncRelayError {
            throw BackupServerError.notWebDAV(url.host() ?? "")
        }
    }
}
