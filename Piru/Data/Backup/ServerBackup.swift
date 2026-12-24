import Foundation
import os
import SwiftData

/// The copy of the automatic backup kept on the user's own server: which server, its password,
/// and the uploads. ``BackupManager`` on Apple platforms and FolderBackupManager on Android seal
/// the journal and hand the sealed copy here.
///
/// The server and what screens say of it are kept per journal, as the backup folder's are: while
/// the decoy journal shows, a server set up there is the decoy's, and nothing is sent to it.
@Observable
@MainActor
final class ServerBackup {
    /// A sealed journal on its way to the server.
    struct Copy: Sendable {
        let envelope: Data
        /// The journal's revision (``BackupSnapshot/revision``).
        let revision: String
        /// When the journal was read: the copy holds every change saved before then.
        let read: Date
    }

    private static let addressKey = "backup.server.address"
    private static let userKey = "backup.server.user"
    private static let dateKey = "backup.server.lastSuccessDate"
    private static let hashKey = "backup.server.lastPlaintextHash"
    private static let retryInterval: TimeInterval = 3600

    private let defaults: UserDefaults
    private let password: any SecretStorage
    private let session: URLSession

    /// Moves whenever a value kept in the defaults changes, so views reading one update.
    private var revision = 0
    private(set) var isSending = false
    /// The last upload that failed. It is tried again an hour later, or at once when the user asks.
    private var failed: (message: String, at: Date)?
    @ObservationIgnored private var waiting: (copy: Copy, server: BackupServer)?

    init(
        defaults: UserDefaults,
        password: any SecretStorage = KeychainSecretStorage(
            service: "\(AppIdentity.bundleID).backup", account: "backupServerPassword.v1",
            // A backup runs as the phone locks.
            availability: .afterFirstUnlockThisDevice,
        ),
        session: URLSession = SyncRelayTransport.sharedSession,
    ) {
        self.defaults = defaults
        self.password = password
        self.session = session
    }

    // MARK: - State

    private var showsOwnJournal: Bool {
        PrivacySettings.lens(defaults: defaults) == .real
    }

    private var choices: any ChoiceStore {
        PrivacySettings.journalChoices(defaults: defaults)
    }

    /// The server backups go to, `nil` while server backup is off.
    var server: BackupServer? {
        _ = revision
        guard let address = choices.string(forKey: Self.addressKey), let folder = URL(string: address),
              let user = choices.string(forKey: Self.userKey) else { return nil }
        return BackupServer(folder: folder, user: user)
    }

    /// When the journal the server's copy holds was read (`nil` if never).
    var lastBackupDate: Date? {
        _ = revision
        let time = choices.double(forKey: Self.dateKey)
        return time > 0 ? Date(timeIntervalSince1970: time) : nil
    }

    var failure: String? {
        showsOwnJournal ? failed?.message : nil
    }

    // MARK: - What a run asks

    /// Whether a backup run writes the server's copy. One that just failed rests, so a phone away
    /// from its server does not gather and seal the journal each time it is put down.
    func isWanted(now: Bool) -> Bool {
        guard showsOwnJournal, server != nil else { return false }
        return now || failed.map { Date().timeIntervalSince($0.at) >= Self.retryInterval } ?? true
    }

    /// The server's copy is the journal at `revision`.
    func holds(_ revision: String) -> Bool {
        lastBackupDate != nil && defaults.string(forKey: Self.hashKey) == revision
    }

    /// When the server's copy was last written, or last tried; `nil` when it needs a write.
    var lastAttempt: Date? {
        defaults.string(forKey: Self.hashKey) == nil ? failed?.at : lastBackupDate
    }

    /// The time the copy on the server is good for, `nil` when there is none.
    var currentThrough: Date? {
        defaults.string(forKey: Self.hashKey) == nil ? nil : lastBackupDate
    }

    /// The journal was read at `date` and is what the server already holds.
    func confirm(readAt date: Date) {
        choices.set(date.timeIntervalSince1970, forKey: Self.dateKey)
        revision += 1
    }

    /// The next run writes the server's copy whatever the record says.
    func forgetCopy() {
        guard showsOwnJournal else { return }
        defaults.removeObject(forKey: Self.hashKey)
    }

    // MARK: - Sending

    /// Takes a sealed journal for the next ``send()``, in place of one still waiting.
    func queue(_ copy: Copy) {
        guard showsOwnJournal, let server else { return }
        waiting = (copy, server)
    }

    /// Uploads the copy that waits, and any that arrives meanwhile.
    func send() async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        while let (copy, server) = waiting {
            waiting = nil
            let result: Result<Void, any Error>
            do {
                try await client(for: server).write(copy.envelope, to: server)
                result = .success(())
            } catch {
                result = .failure(error)
            }
            // Turned off, moved to another server, or the decoy opened while it was sent.
            guard showsOwnJournal, self.server == server else { continue }
            switch result {
            case .success:
                defaults.set(copy.revision, forKey: Self.hashKey)
                failed = nil
                confirm(readAt: copy.read)
                Logger.backupManager.notice("Server backup written (\(copy.envelope.count, privacy: .public) bytes).")
            case let .failure(error):
                defaults.removeObject(forKey: Self.hashKey)
                failed = (error.localizedDescription, Date())
                Logger.backupManager.error("Server backup failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    private func client(for server: BackupServer) throws -> BackupServerClient {
        guard let data = try password.read(), let password = String(data: data, encoding: .utf8) else {
            throw BackupServerError.passwordMissing
        }
        return BackupServerClient(user: server.user, password: password, session: session)
    }

    // MARK: - Setting up

    /// A server that answered, until the user has said what happens to a backup already there.
    struct Found {
        let server: BackupServer
        let password: String
        let backup: Data?
    }

    /// Finds the server at `address` and what it holds. Nothing is saved yet. While the decoy
    /// journal shows, a backup found there is not mentioned: it may be the user's own.
    func find(address: String, user: String, password: String) async throws -> Found {
        let client = BackupServerClient(user: user, password: password, session: session)
        let server = try await client.connect(to: address)
        let backup = showsOwnJournal ? try await client.read(from: server) : nil
        return Found(server: server, password: password, backup: backup)
    }

    /// Backs up to `found` from the next run on.
    func use(_ found: Found) throws {
        if showsOwnJournal {
            try password.write(Data(found.password.utf8))
        }
        choices.set(found.server.folder.absoluteString, forKey: Self.addressKey)
        choices.set(found.server.user, forKey: Self.userKey)
        forgetRecord()
    }

    /// Stops backing up to the server. Its last backup stays there.
    func forget() {
        choices.removeObject(forKey: Self.addressKey)
        choices.removeObject(forKey: Self.userKey)
        forgetRecord()
        guard showsOwnJournal else { return }
        try? password.delete()
    }

    private func forgetRecord() {
        choices.removeObject(forKey: Self.dateKey)
        if showsOwnJournal {
            defaults.removeObject(forKey: Self.hashKey)
            failed = nil
            waiting = nil
        }
        revision += 1
    }

    /// The backup the server holds now.
    func backupOnServer() async throws -> Data {
        guard showsOwnJournal, let server else { throw BackupManager.ManagerError.noServerBackup }
        guard let data = try await client(for: server).read(from: server) else {
            throw BackupManager.ManagerError.noServerBackup
        }
        return data
    }
}
