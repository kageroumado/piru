import Foundation
import GRDB
import Synchronization

/// One device's sync state for one journal, on disk: the replica's header, its ledger a record per
/// row, the sealed batches waiting for the relay to take them, the envelopes received and not yet
/// merged, and the marker for a merge whose store save may not have happened.
///
/// It is a file of its own beside the journal's store, kept out of the journal's backups and the
/// device's (iCloud device backup, Quick Start), so a restored or copied journal joins as a new
/// device rather than reusing a living device's id, clock and batch numbers. A file holds one
/// journal and one device; opened for another, it starts over.
///
/// The journal's store and this file cannot commit together, so a merge commits in an order a
/// crash can always be recovered from (``SyncEngine`` drives it). ``beginApplying(_:inbox:done:applications:causes:)``
/// saves the merged ledger together with the store changes it calls for; then the store saves;
/// then ``commit(_:outbox:removingInbox:clearingApplying:)`` clears the marker. A launch that finds
/// the marker writes those store changes again, which is idempotent, and never needs the envelope.
final nonisolated class SyncStateStore: Sendable {
    struct InboxItem: Hashable, Sendable {
        let id: Int64
        let received: Int64
        let envelope: Data
    }

    /// A merge whose ledger is saved and whose store save may not have happened.
    struct Applying: Hashable, Codable, Sendable {
        let inbox: Int64
        /// Whether the envelope is done with once the merge lands.
        let done: Bool
        let applications: [SyncApplication]
        let causes: [CauseRow]
    }

    struct CauseRow: Hashable, Codable, Sendable {
        let record: SyncRecordKey
        let cause: SyncCause
    }

    /// Envelopes older than this, or past this many, are dropped: reconciliation brings back
    /// whatever they carried.
    static let inboxMaxAgeMillis: Int64 = 30 * 24 * 60 * 60 * 1000
    static let inboxMaxCount = 500
    /// Envelopes from a sender not yet a member are unverified, and kept on tighter terms of their
    /// own, so a stranger's flood never pushes out an envelope whose signature checked out.
    static let unverifiedMaxAgeMillis: Int64 = 24 * 60 * 60 * 1000
    static let unverifiedMaxCount = 50

    /// The writes a crash can fall between.
    enum Step: Sendable {
        case commit
        case beginApplying
        /// The journal store's save of a merge, which ``SyncEngine`` makes.
        case storeSave
    }

    #if DEBUG
        /// Runs before each of those writes. A test makes one fail by throwing, as a crash or a
        /// full disk would.
        var fault: (@Sendable (Step) throws -> Void)? {
            get { faultHook.withLock { $0 } }
            set { faultHook.withLock { $0 = newValue } }
        }

        private let faultHook = Mutex<(@Sendable (Step) throws -> Void)?>(nil)
    #endif

    private let queue: DatabaseQueue

    /// A store at `url`, or in memory when `url` is `nil`.
    init(url: URL?) throws {
        var configuration = Configuration()
        configuration.label = "piru-sync-state"
        configuration.observesSuspensionNotifications = true
        if let url {
            var folder = url.deletingLastPathComponent()
            var root = folder.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if canImport(Darwin)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? root.setResourceValues(values)
                try folder.setResourceValues(values)
            #endif
            queue = try DatabaseQueue(path: url.path, configuration: configuration)
        } else {
            queue = try DatabaseQueue(configuration: configuration)
        }
        DatabaseSuspension.adoptCurrentState()
        try Self.migrator.migrate(queue)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("sync_state") { db in
            try db.execute(sql: """
            CREATE TABLE sync_header (slot INTEGER PRIMARY KEY CHECK (slot = 1), header BLOB NOT NULL);
            CREATE TABLE sync_ledger (type TEXT NOT NULL, id TEXT NOT NULL, entry BLOB NOT NULL, PRIMARY KEY (type, id)) WITHOUT ROWID;
            CREATE TABLE sync_outbox (sequence INTEGER PRIMARY KEY NOT NULL, envelope BLOB NOT NULL);
            CREATE TABLE sync_inbox (
                id INTEGER PRIMARY KEY AUTOINCREMENT, received INTEGER NOT NULL, verified INTEGER NOT NULL, envelope BLOB NOT NULL
            );
            CREATE TABLE sync_applying (slot INTEGER PRIMARY KEY CHECK (slot = 1), applying BLOB NOT NULL);
            """)
        }
        return migrator
    }

    // MARK: Replica

    /// Whether `error` says a store's file is no SQLite database: nothing can be read from it,
    /// by the store that threw or by any opened on it later.
    static func isNoDatabase(_ error: any Error) -> Bool {
        (error as? DatabaseError)?.resultCode == .SQLITE_NOTADB
    }

    /// Whether nothing has been saved yet: a new device, or a reinstalled app.
    var isEmpty: Bool {
        get throws {
            try queue.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM sync_header") ?? 0 } == 0
        }
    }

    /// The saved replica of `journal` on `device`. A file holding nothing, or another journal or
    /// device (a copy restored onto another phone), starts over empty.
    ///
    /// A saved replica is only read, and its rows are decoded once the read has returned. Never
    /// decode inside the database access, and never read through `queue.write`: a transaction
    /// keeps its lock through the Swift that runs inside it, where a suspension's interrupt
    /// cannot reach, and a long journal's ledger takes seconds to decode. iOS kills a process it
    /// suspends holding that lock (`0xdead10cc`).
    func load(journal: UUID, device: SyncDeviceID) throws -> SyncReplica {
        let saved = try queue.read { db -> (header: Data, ledger: [(type: String, id: String, entry: Data)])? in
            guard let header = try Data.fetchOne(db, sql: "SELECT header FROM sync_header WHERE slot = 1") else { return nil }
            let ledger = try Row.fetchAll(db, sql: "SELECT type, id, entry FROM sync_ledger").map {
                (type: $0["type"] as String, id: $0["id"] as String, entry: $0["entry"] as Data)
            }
            return (header, ledger)
        }
        if let saved {
            let decoder = JSONDecoder()
            let header = try decoder.decode(SyncReplica.Header.self, from: saved.header)
            if header.journal == journal, header.clock.device == device {
                var records: [SyncRecordKey: SyncLedger.Entry] = [:]
                records.reserveCapacity(saved.ledger.count)
                for row in saved.ledger {
                    guard let id = UUID(uuidString: row.id) else { continue }
                    records[SyncRecordKey(type: row.type, id: id)] = try decoder.decode(SyncLedger.Entry.self, from: row.entry)
                }
                return SyncReplica(header: header, ledger: SyncLedger(records: records))
            }
        }
        let wiped = try queue.write { db in
            // Only the file the read saw starts over: a replica saved since then is read again.
            guard try Data.fetchOne(db, sql: "SELECT header FROM sync_header WHERE slot = 1") == saved?.header else { return false }
            for table in ["sync_header", "sync_ledger", "sync_outbox", "sync_inbox", "sync_applying"] {
                try db.execute(sql: "DELETE FROM \(table)")
            }
            return true
        }
        guard wiped else { return try load(journal: journal, device: device) }
        return SyncReplica(journal: journal, device: device)
    }

    /// Saves what changed in `replica` since its last save, in one transaction with the other
    /// steps given. When the transaction fails, `replica` still owes those records to the next
    /// save.
    func commit(
        _ replica: inout SyncReplica, outbox: [(sequence: UInt64, envelope: Data)] = [], removingInbox: [Int64] = [],
        clearingApplying: Bool = false,
    ) throws {
        try save(&replica, step: .commit) { db in
            for item in outbox {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO sync_outbox (sequence, envelope) VALUES (?, ?)",
                    arguments: [Int64(bitPattern: item.sequence), item.envelope],
                )
            }
            for id in removingInbox {
                try db.execute(sql: "DELETE FROM sync_inbox WHERE id = ?", arguments: [id])
            }
            if clearingApplying {
                try db.execute(sql: "DELETE FROM sync_applying")
            }
        }
    }

    // MARK: Applying marker

    /// Saves the merged ledger together with the store changes the merge of inbox envelope
    /// `inbox` calls for, before the store saves them.
    func beginApplying(
        _ replica: inout SyncReplica, inbox: Int64, done: Bool, applications: [SyncApplication],
        causes: [SyncRecordKey: SyncCause],
    ) throws {
        let applying = Applying(
            inbox: inbox, done: done, applications: applications,
            causes: causes.map { CauseRow(record: $0.key, cause: $0.value) },
        )
        let encoded = try JSONEncoder().encode(applying)
        try save(&replica, step: .beginApplying) { db in
            try db.execute(sql: "INSERT OR REPLACE INTO sync_applying (slot, applying) VALUES (1, ?)", arguments: [encoded])
        }
    }

    /// The merge a crash may have left between the ledger's save and the store's.
    func applying() throws -> Applying? {
        let saved = try queue.read { db in try Data.fetchOne(db, sql: "SELECT applying FROM sync_applying WHERE slot = 1") }
        return try saved.map { try JSONDecoder().decode(Applying.self, from: $0) }
    }

    /// Resets the ledger, outbox, inbox, applying marker, and receipt tracker for a backup replace
    /// restore while preserving the device's `clock` and `sentSequence` (so this device stays in
    /// the membership under its existing identity and its future batch numbers never collide with
    /// already-applied ones on peers), and sets `awaitingCatchUp = true`.
    func resetLedgerForReplace(journal: UUID, device: SyncDeviceID) throws {
        var existing = try load(journal: journal, device: device)
        existing.resetForReplace()
        let header = try JSONEncoder().encode(existing.header)
        try queue.write { db in
            try db.execute(sql: "DELETE FROM sync_ledger")
            try db.execute(sql: "DELETE FROM sync_outbox")
            try db.execute(sql: "DELETE FROM sync_inbox")
            try db.execute(sql: "DELETE FROM sync_applying")
            try db.execute(sql: "INSERT OR REPLACE INTO sync_header (slot, header) VALUES (1, ?)", arguments: [header])
        }
    }

    /// Writes the replica's header and changed ledger records, then `rest`, in one transaction.
    private func save(_ replica: inout SyncReplica, step: Step, _ rest: (Database) throws -> Void) throws {
        let changed = replica.takeChangedRecords()
        do {
            #if DEBUG
                try fault?(step)
            #endif
            let header = try JSONEncoder().encode(replica.header)
            try queue.write { db in
                try db.execute(sql: "INSERT OR REPLACE INTO sync_header (slot, header) VALUES (1, ?)", arguments: [header])
                for (key, entry) in changed {
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO sync_ledger (type, id, entry) VALUES (?, ?, ?)",
                        arguments: [key.type, key.id.uuidString, JSONEncoder().encode(entry)],
                    )
                }
                try rest(db)
            }
        } catch {
            replica.restoreChanged(changed.keys)
            throw error
        }
    }

    // MARK: Inbox

    /// Keeps an envelope until it has been merged. Answers its id.
    @discardableResult
    func enqueue(_ envelope: Data, now: Int64, verified: Bool) throws -> Int64 {
        try queue.write { db in
            try db.execute(
                sql: "INSERT INTO sync_inbox (received, verified, envelope) VALUES (?, ?, ?)", arguments: [now, verified, envelope],
            )
            return db.lastInsertedRowID
        }
    }

    /// Envelopes waiting, oldest first.
    func inbox() throws -> [InboxItem] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT id, received, envelope FROM sync_inbox ORDER BY id").map {
                InboxItem(id: $0["id"], received: $0["received"], envelope: $0["envelope"])
            }
        }
    }

    func removeInbox(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try queue.write { db in
            for id in ids {
                try db.execute(sql: "DELETE FROM sync_inbox WHERE id = ?", arguments: [id])
            }
        }
    }

    /// Drops verified envelopes past ``inboxMaxAgeMillis``, then the oldest past
    /// ``inboxMaxCount``, and unverified ones on their own terms. An interrupted merge never needs
    /// its envelope: the marker holds what it calls for.
    func pruneInbox(now: Int64) throws {
        try queue.write { db in
            for (verified, maxAge, maxCount) in [
                (true, Self.inboxMaxAgeMillis, Self.inboxMaxCount),
                (false, Self.unverifiedMaxAgeMillis, Self.unverifiedMaxCount),
            ] {
                try db.execute(
                    sql: "DELETE FROM sync_inbox WHERE verified = ? AND received < ?", arguments: [verified, now - maxAge],
                )
                try db.execute(
                    sql: """
                    DELETE FROM sync_inbox WHERE verified = ? AND id NOT IN (
                        SELECT id FROM sync_inbox WHERE verified = ? ORDER BY id DESC LIMIT ?
                    )
                    """,
                    arguments: [verified, verified, maxCount],
                )
            }
        }
    }

    // MARK: Outbox

    /// Sealed batches the relay has not taken yet, in the order they were made.
    func outbox() throws -> [(sequence: UInt64, envelope: Data)] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT sequence, envelope FROM sync_outbox ORDER BY sequence").map {
                (UInt64(bitPattern: $0["sequence"] as Int64), $0["envelope"] as Data)
            }
        }
    }

    /// Forgets a batch the relay has taken.
    func acknowledge(sequence: UInt64) throws {
        try queue.write { db in
            try db.execute(sql: "DELETE FROM sync_outbox WHERE sequence = ?", arguments: [Int64(bitPattern: sequence)])
        }
    }
}
