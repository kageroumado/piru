import Foundation
import os
import SwiftData
import Testing
@testable import Piru

/// A WebDAV server with one user, in memory, at a host of its own.
private final nonisolated class WebDAVStub: Sendable {
    struct State {
        var folders: Set<String>
        var files: [String: Data] = [:]
        /// Answers every request with this status instead.
        var fails: Int?
        var refusesMoves = false
        /// Answers 405 outside the folders it was made with, as a web page's address does.
        var answersOnlyFolders = false
    }

    static let user = "sora"
    static let password = "a password: with a colon"

    let host = "dav-\(UUID().uuidString.lowercased()).test"
    private let state: OSAllocatedUnfairLock<State>

    init(folders: Set<String> = ["/"]) {
        state = OSAllocatedUnfairLock(initialState: State(folders: folders))
        RelayStub.register(host: host) { [state] request in
            state.withLock { Self.answer(request, &$0) }
        }
    }

    var methods: [String] {
        RelayStub.requests(for: URL(string: "https://\(host)")!).map(\.method)
    }

    func file(_ path: String = "/\(BackupManager.backupFilename)") -> String? {
        state.withLock { $0.files[path] }.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    func change(_ change: @Sendable (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    var paths: Set<String> {
        state.withLock { Set($0.files.keys) }
    }

    private static func answer(_ request: RelayStub.Recorded, _ state: inout State) -> RelayStub.Answer {
        let (status, body) = respond(to: request, &state)
        return (status, body, [:])
    }

    private static func respond(to request: RelayStub.Recorded, _ state: inout State) -> (Int, Data) {
        let nothing = Data()
        if let status = state.fails { return (status, nothing) }
        let expected = "Basic \(Data("\(user):\(password)".utf8).base64EncodedString())"
        guard request.headers["Authorization"] == expected else { return (401, nothing) }
        let path = request.target
        let folder = path.dropLast().lastIndex(of: "/").map { String(path[...$0]) } ?? "/"
        switch request.method {
        case "PROPFIND":
            if state.folders.contains(path) { return (207, nothing) }
            return (state.answersOnlyFolders && path == "/" ? 405 : 404, nothing)
        case "MKCOL":
            guard state.folders.contains(folder) else { return (409, nothing) }
            state.folders.insert(path)
            return (201, nothing)
        case "PUT":
            guard state.folders.contains(folder) else { return (409, nothing) }
            state.files[path] = request.body
            return (201, nothing)
        case "MOVE":
            guard !state.refusesMoves else { return (502, nothing) }
            guard let to = request.headers["Destination"].flatMap(URL.init(string:))?.path(),
                  let data = state.files.removeValue(forKey: path) else { return (404, nothing) }
            state.files[to] = data
            return (204, nothing)
        case "DELETE":
            return (state.files.removeValue(forKey: path) == nil ? 404 : 204, nothing)
        case "GET":
            return state.files[path].map { (200, $0) } ?? (404, nothing)
        default:
            return (405, nothing)
        }
    }
}

/// The automatic backup's copy on the user's own server: found by address, uploaded with the
/// other copies, failing alone, and never written from the decoy journal.
@Suite("BackupManager — the backup server", .serialized)
@MainActor
struct ServerBackupTests {
    private struct Setup {
        let fixture: LensFixture
        let manager: BackupManager
        let password = InMemorySecretStorage()

        init(sealedFile: URL? = nil) throws {
            fixture = try LensFixture()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("server-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Seals nothing, so a test reads the journal straight out of the upload.
            manager = BackupManager(
                defaults: fixture.defaults, directory: fixture.directory, localBackup: sealedFile ?? folder,
                sealer: BackupManager.AutomaticSealer(seal: { $0 }, identity: { "test-key" }, kind: { .passphrase }),
                server: ServerBackup(defaults: fixture.defaults, password: password, session: RelayStub.session()),
                minInterval: 0,
            )
        }

        var server: ServerBackup {
            manager.server
        }

        var context: ModelContext {
            get throws { try #require(fixture.directory.openedActiveContainer).mainContext }
        }

        func log(_ substance: String) throws {
            try context.insert(DoseEntry(substance: substance, amount: 10))
            try context.save()
        }

        /// Backs up to `stub` from now on, whatever it holds.
        func connect(to stub: WebDAVStub) async throws {
            let found = try await server.find(address: stub.host, user: WebDAVStub.user, password: WebDAVStub.password)
            try server.use(found)
        }
    }

    // MARK: Addresses

    @Test(arguments: [
        ("backup.example.org", "https://backup.example.org/"),
        (" https://example.org:8443/dav/piru ", "https://example.org:8443/dav/piru/"),
        ("HTTPS://example.org/dav/", "HTTPS://example.org/dav/"),
    ])
    func `A typed address names a folder over https`(typed: String, folder: String) throws {
        #expect(try BackupServer.folder(typed: typed).absoluteString == folder)
    }

    @Test
    func `An address that would send the password in the clear is refused`() {
        #expect(throws: BackupServerError.notHTTPS) { try BackupServer.folder(typed: "http://example.org") }
        #expect(throws: BackupServerError.notHTTPS) { try BackupServer.folder(typed: "ftp://example.org") }
        #expect(throws: BackupServerError.badAddress) { try BackupServer.folder(typed: "https://me:secret@example.org") }
        #expect(throws: BackupServerError.badAddress) { try BackupServer.folder(typed: "") }
    }

    // MARK: Connecting

    @Test
    func `A Nextcloud is found by its name alone`() async throws {
        let stub = WebDAVStub(folders: ["/remote.php/webdav/"])
        let client = BackupServerClient(
            user: WebDAVStub.user, password: WebDAVStub.password, session: RelayStub.session(),
        )
        stub.change { $0.answersOnlyFolders = true }
        let server = try await client.connect(to: stub.host)
        #expect(server.folder.path() == "/remote.php/webdav/Piru/")
        try await client.write(Data("sealed".utf8), to: server)
        #expect(stub.file("/remote.php/webdav/Piru/\(BackupManager.backupFilename)") == "sealed")
    }

    @Test
    func `A wrong password saves nothing`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        await #expect(throws: BackupServerError.wrongPassword) {
            _ = try await setup.server.find(address: stub.host, user: WebDAVStub.user, password: "wrong")
        }
        #expect(setup.server.server == nil)
        #expect(setup.password.stored == nil)
    }

    @Test
    func `A server that already holds a backup hands it over before anything replaces it`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        stub.change { $0.files["/\(BackupManager.backupFilename)"] = Data("an older backup".utf8) }
        let found = try await setup.server.find(
            address: stub.host, user: WebDAVStub.user, password: WebDAVStub.password,
        )
        #expect(found.backup == Data("an older backup".utf8))
        #expect(setup.server.server == nil)
        #expect(stub.file() == "an older backup")
    }

    // MARK: Backing up

    @Test
    func `The server holds the journal, each change after, and no half upload`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try await setup.manager.runAutomaticBackup(context: setup.context)
        #expect(stub.file()?.contains("Ketamine") == true)
        #expect(setup.server.lastBackupDate != nil)
        #expect(setup.manager.journalHasCopyOffDevice)

        let requests = stub.methods.count
        try await setup.manager.runAutomaticBackup(context: setup.context)
        #expect(stub.methods.count == requests, "An unchanged journal is not sent again")

        try setup.log("Caffeine")
        try await setup.manager.runAutomaticBackup(context: setup.context)
        #expect(stub.file()?.contains("Caffeine") == true)
        #expect(stub.paths == ["/\(BackupManager.backupFilename)"])
        #expect(try await setup.server.backupOnServer() == Data(#require(stub.file()).utf8))
    }

    @Test
    func `The upload waits for what has to happen before it`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        var uploadedBefore: Bool?
        try await setup.manager.runAutomaticBackup(context: setup.context) { uploadedBefore = stub.methods.contains("PUT") }
        #expect(uploadedBefore == false)
        #expect(stub.methods.contains("PUT"))
    }

    @Test
    func `A server that refuses to rename gets the file directly`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        stub.change { $0.refusesMoves = true }
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try await setup.manager.backUpNow(context: setup.context)
        #expect(stub.file()?.contains("Ketamine") == true)
        #expect(stub.paths == ["/\(BackupManager.backupFilename)"])
    }

    @Test
    func `A server that is down fails its own copy, rests, and is tried again when asked`() async throws {
        let sealedFile = FileManager.default.temporaryDirectory.appendingPathComponent("sealed-\(UUID().uuidString)")
        let setup = try Setup(sealedFile: sealedFile)
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try await setup.manager.setDeviceBackupChoice(.encryptedBackup, context: setup.context)
        stub.change { $0.fails = 503 }

        try setup.log("Caffeine")
        try await setup.manager.backUpNow(context: setup.context)
        #expect(setup.server.failure != nil)
        if case .failed = setup.manager.status { Issue.record("The server's failure failed the other copies") }
        #expect(try Data(contentsOf: sealedFile).contains(Data("Caffeine".utf8)))

        stub.change { $0.fails = nil }
        try setup.log("Theanine")
        try await setup.manager.runAutomaticBackup(context: setup.context)
        #expect(stub.file()?.contains("Theanine") != true)
        try await setup.manager.backUpNow(context: setup.context)
        #expect(stub.file()?.contains("Theanine") == true)
        #expect(setup.server.failure == nil)
    }

    @Test
    func `Turning it off leaves the last backup on the server and forgets the password`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try await setup.manager.backUpNow(context: setup.context)
        #expect(setup.password.stored != nil)

        setup.server.forget()
        try setup.log("Caffeine")
        try await setup.manager.backUpNow(context: setup.context)
        #expect(setup.password.stored == nil)
        #expect(setup.server.lastBackupDate == nil)
        #expect(stub.file()?.contains("Ketamine") == true)
        #expect(stub.file()?.contains("Caffeine") == false)
    }

    @Test
    func `A device backup that brings the server back without its password asks for it`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try setup.password.delete()
        try await setup.manager.backUpNow(context: setup.context)
        #expect(setup.server.failure == BackupServerError.passwordMissing.errorDescription)
        #expect(stub.file() == nil)
    }

    // MARK: The decoy journal

    @Test
    func `The decoy journal sends nothing, shows no server, and changes none`() async throws {
        let setup = try Setup()
        let stub = WebDAVStub()
        try setup.log("Ketamine")
        try await setup.connect(to: stub)
        try await setup.manager.backUpNow(context: setup.context)

        try setup.fixture.show(.decoy)
        #expect(setup.server.server == nil)
        #expect(setup.server.lastBackupDate == nil)
        let found = try await setup.server.find(
            address: stub.host, user: WebDAVStub.user, password: WebDAVStub.password,
        )
        #expect(found.backup == nil, "The backup there may be the user's own")
        try setup.server.use(found)
        try setup.log("Decoy tea")
        try await setup.manager.backUpNow(context: setup.context)
        #expect(stub.file()?.contains("Decoy tea") == false)
        await #expect(throws: BackupManager.ManagerError.self) { try await setup.server.backupOnServer() }
        setup.server.forget()

        try setup.fixture.show(.real)
        #expect(setup.server.server?.name == stub.host)
        #expect(setup.password.stored != nil)
        try setup.log("Caffeine")
        try await setup.manager.backUpNow(context: setup.context)
        #expect(stub.file()?.contains("Caffeine") == true)
    }
}
