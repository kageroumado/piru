import Foundation
import GRDB
import Testing
@testable import Piru
#if canImport(UIKit)
    import UIKit
#endif

/// The locking discipline behind the `0xdead10cc` fix: substance connections
/// open lock-free through an `immutable` URI, the prefs store runs in WAL so
/// its reads survive suspension, ``DatabaseSuspension`` really does gate
/// GRDB connections that observe it, background work keeps them resumed only
/// for the time the process is sure to run, and loading the sync state only reads.
///
/// The suspension is one state for the whole process, so no test here waits
/// with the databases suspended: a test of another suite would find its own
/// connections refusing. The suite runs one test at a time, since one that
/// waits with a claim held would keep a sibling's suspension from showing.
@Suite("Database locking & suspension", .serialized)
@MainActor
struct DatabaseLockingTests {
    private func makeTempDir(named name: String) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var bundledDBURL: URL {
        get throws {
            try #require(
                Bundle(for: SubstanceStore.self).url(forResource: "piru-substances", withExtension: "sqlite"),
                "Bundled piru-substances.sqlite missing from the test host bundle",
            )
        }
    }

    #if canImport(UIKit) && !os(watchOS)
        /// UIKit posts the transitions by name; the observers have to run inside that post,
        /// before the app is suspended, and stay registered after `install` returns.
        @Test
        func `app transitions suspend and resume within the post`() {
            let center = NotificationCenter()
            DatabaseSuspension.install(on: center)
            defer {
                DatabaseSuspension.resume()
                DatabaseSuspension.install()
            }
            center.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
            #expect(DatabaseSuspension.isSuspended)
            center.post(name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
            #expect(!DatabaseSuspension.isSuspended)
            center.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
            center.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
            #expect(!DatabaseSuspension.isSuspended)
        }
    #endif

    @Test
    func `The immutable URI percent-encodes the characters the URI grammar reserves`() {
        let url = URL(fileURLWithPath: "/tmp/piru store/100% real?.sqlite")
        #expect(SubstanceStore.immutableSQLiteURI(for: url) == "file:/tmp/piru%20store/100%25%20real%3F.sqlite?immutable=1")
    }

    @Test
    func `A substances DB on a path with spaces and percent signs opens through the immutable URI`() throws {
        let tempDir = try makeTempDir(named: "piru locking 100% tests")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let copy = tempDir.appendingPathComponent("substances copy.sqlite")
        try FileManager.default.copyItem(at: bundledDBURL, to: copy)

        let store = SubstanceStore(
            substancesDBURL: copy,
            userPrefsDBURL: tempDir.appendingPathComponent("piru-user-prefs.sqlite"),
            prewarmsAllCache: false,
        )
        defer { store.closeUserPrefsForTesting() }
        #expect(store.count > 1_000)
        // Immutable connections read no WAL and create no shm beside the file.
        #expect(!FileManager.default.fileExists(atPath: copy.path + "-shm"))
    }

    @Test
    func `The user-prefs store runs in WAL mode`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }
        #expect(store.userPrefsJournalModeForTesting() == "wal")
    }

    @Test
    func `Suspension refuses writes, keeps WAL reads, and resume restores writes`() throws {
        let tempDir = try makeTempDir(named: "piru-suspension")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var config = Configuration()
        config.journalMode = .wal
        config.observesSuspensionNotifications = true
        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("prefs.sqlite").path, configuration: config)
        defer { try? queue.close() }
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE t(x INTEGER); INSERT INTO t VALUES (1)")
        }

        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        #expect(DatabaseSuspension.isSuspended)
        #expect(throws: DatabaseError.self) {
            try queue.write { db in try db.execute(sql: "INSERT INTO t VALUES (2)") }
        }
        #expect(try queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM t") } == 1)

        DatabaseSuspension.resume()
        #expect(!DatabaseSuspension.isSuspended)
        try queue.write { db in try db.execute(sql: "INSERT INTO t VALUES (3)") }
        #expect(try queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM t") } == 2)
    }

    @Test
    func `A wake's work runs unsuspended and leaves the prior state behind`() async {
        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        let insideWasSuspended = await DatabaseSuspension.withResumedInWake { DatabaseSuspension.isSuspended }
        #expect(!insideWasSuspended)
        #expect(DatabaseSuspension.isSuspended)

        DatabaseSuspension.resume()
        let stillResumed = await DatabaseSuspension.withResumedInWake { DatabaseSuspension.isSuspended }
        #expect(!stillResumed)
        #expect(!DatabaseSuspension.isSuspended)
    }

    @Test
    func `A return to the foreground during background work leaves writes working`() async throws {
        let tempDir = try makeTempDir(named: "piru-suspension-return")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var config = Configuration()
        config.journalMode = .wal
        config.observesSuspensionNotifications = true
        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("sync.sqlite").path, configuration: config)
        defer { try? queue.close() }
        try await queue.write { db in try db.execute(sql: "CREATE TABLE t(x INTEGER)") }

        // The pass is still running when the app comes back.
        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        await DatabaseSuspension.withResumedInWake { DatabaseSuspension.resume() }

        #expect(!DatabaseSuspension.isSuspended)
        try await queue.write { db in try db.execute(sql: "INSERT INTO t VALUES (1)") }
    }

    /// A wake's work can outlast the wake: a sync pass waits on the relay for longer than iOS
    /// gives a push. Its claim on the databases ends with the wake's time all the same, and
    /// with the cancellation a background task's expiration sends.
    @Test
    func `A wake's claim on the databases ends at its limit and when its work is cancelled`() async {
        #expect(!DatabaseSuspension.isHeld)
        let atLimit = await DatabaseSuspension.withResumedInWake(limit: .milliseconds(20)) {
            let atFirst = DatabaseSuspension.isHeld
            for _ in 0 ..< 400 where DatabaseSuspension.isHeld {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return (atFirst: atFirst, afterLimit: DatabaseSuspension.isHeld)
        }
        #expect(atLimit.atFirst)
        #expect(!atLimit.afterLimit)

        let work = Task {
            await DatabaseSuspension.withResumedInWake(limit: .seconds(600)) {
                let atFirst = DatabaseSuspension.isHeld
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return (atFirst: atFirst, afterCancel: DatabaseSuspension.isHeld)
            }
        }
        for _ in 0 ..< 400 where !DatabaseSuspension.isHeld {
            try? await Task.sleep(for: .milliseconds(5))
        }
        work.cancel()
        let cancelled = await work.value
        #expect(cancelled.atFirst)
        #expect(!cancelled.afterCancel)
        #expect(!DatabaseSuspension.isHeld)
    }

    /// GRDB starts a connection unsuspended: one opened in the background (the sync state store a
    /// launch's sync start opens) takes the suspension on adopting it, or writes into suspension.
    @Test
    func `A connection opened while suspended is suspended too`() throws {
        let tempDir = try makeTempDir(named: "piru-suspension-open")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var config = Configuration()
        config.journalMode = .wal
        config.observesSuspensionNotifications = true
        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("late.sqlite").path, configuration: config)
        defer { try? queue.close() }

        DatabaseSuspension.adoptCurrentState()
        #expect(throws: DatabaseError.self) {
            try queue.write { db in try db.execute(sql: "CREATE TABLE t(x INTEGER)") }
        }
        DatabaseSuspension.resume()
        try queue.write { db in try db.execute(sql: "CREATE TABLE t(x INTEGER)") }
    }

    /// The pre-background sync pass waits on the network past the time iOS gives it. A process
    /// suspended with the databases still resumed is killed for the lock it holds then, or for
    /// the one the pass takes when a later wake lets it run on.
    @Test
    func `Background time running out suspends the databases under work still running`() throws {
        let tempDir = try makeTempDir(named: "piru-suspension-expiry")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var config = Configuration()
        config.observesSuspensionNotifications = true
        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("sync.sqlite").path, configuration: config)
        defer { try? queue.close() }
        try queue.write { db in try db.execute(sql: "CREATE TABLE t(x INTEGER)") }

        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        let hold = DatabaseSuspension.Hold()
        hold.take()
        try queue.write { db in try db.execute(sql: "INSERT INTO t VALUES (1)") }

        // The time runs out in the middle of a transaction: its next statement is refused and
        // the transaction rolled back, which is what gives the lock up.
        #expect(throws: DatabaseError.self) {
            try queue.write { db in
                try db.execute(sql: "INSERT INTO t VALUES (2)")
                hold.release()
                try db.execute(sql: "INSERT INTO t VALUES (3)")
            }
        }
        #expect(DatabaseSuspension.isSuspended)
        #expect(throws: DatabaseError.self) {
            try queue.write { db in try db.execute(sql: "INSERT INTO t VALUES (4)") }
        }

        // The work ends later and gives up nothing twice: the next work's claim still counts.
        #expect(!hold.release())
        #expect(DatabaseSuspension.isSuspended)
        let next = DatabaseSuspension.Hold()
        next.take()
        #expect(!DatabaseSuspension.isSuspended)
        next.release()
        #expect(DatabaseSuspension.isSuspended)

        DatabaseSuspension.resume()
        #expect(try queue.read { db in try Int.fetchAll(db, sql: "SELECT x FROM t") } == [1])
    }

    @Test
    func `A claim whose background time ran out before it was taken resumes nothing`() {
        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        let hold = DatabaseSuspension.Hold()
        #expect(!hold.release())
        #expect(!hold.take())
        #expect(DatabaseSuspension.isSuspended)
    }

    /// A journal replacement whose reset a suspended database refused stays pending: the
    /// refusal has to read as one, and the reset has to work once the databases are back.
    @Test
    func `A suspended sync state refuses the replacement's reset as a suspension, and takes it once resumed`() throws {
        let tempDir = try makeTempDir(named: "piru-sync-reset")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let journal = UUID(), device = SyncDeviceID(), owner = UUID()
        let state = try SyncStateStore(url: tempDir.appending(path: journal.uuidString).appending(path: "state.sqlite"))
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        _ = replica.capture([SyncRecordKey(type: "dose", id: UUID()): ["amount": .double(1)]], membership: membership, now: 1)
        try state.commit(&replica)

        DatabaseSuspension.suspend()
        defer { DatabaseSuspension.resume() }
        let refusal = #expect(throws: DatabaseError.self) {
            try state.resetLedgerForReplace(journal: journal, device: device)
        }
        #expect(refusal.map { DatabaseSuspension.refused($0) } == true)
        #expect(!DatabaseSuspension.refused(CancellationError()))
        #expect(SyncStateFolder.resetStates(of: [journal], in: tempDir) { device } == .waits)

        DatabaseSuspension.resume()
        #expect(try state.load(journal: journal, device: device) == replica)
        #expect(SyncStateFolder.resetStates(of: [journal], in: tempDir) { device } == .done)
        let reset = try state.load(journal: journal, device: device)
        #expect(reset.ledger.records.isEmpty)
        #expect(reset.awaitingCatchUp)
    }

    /// A load inside a write transaction keeps the file's write lock for as long as the ledger
    /// takes to decode, and iOS kills a process it suspends in that stretch: the load only reads.
    @Test
    func `Loading the sync state takes no write lock and leaves no lock behind`() throws {
        let tempDir = try makeTempDir(named: "piru-sync-load")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("journal", isDirectory: true).appendingPathComponent("state.sqlite")
        let state = try SyncStateStore(url: url)
        let journal = UUID(), device = SyncDeviceID(), owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: journal, device: device)
        _ = replica.capture([SyncRecordKey(type: "dose", id: UUID()): ["amount": .double(1)]], membership: membership, now: 1)
        try state.commit(&replica)

        // SQLite gives the write lock to one connection at a time, and this one has it.
        let other = try DatabaseQueue(path: url.path)
        defer { try? other.close() }
        try other.inTransaction(.immediate) { db in
            #expect(try state.load(journal: journal, device: device) == replica)
            // A commit needs every other connection's read lock gone.
            try db.execute(sql: "INSERT INTO sync_inbox (received, verified, envelope) VALUES (1, 1, x'00')")
            return .commit
        }
        #expect(try state.inbox().count == 1)
    }

    @Test
    func `The databases suspend when the last background work ends, and only in the background`() {
        var state = DatabaseSuspension.State()
        #expect(!state.isSuspended)
        state.inBackground = true
        #expect(state.isSuspended)
        state.held += 1 // a push-woken pass
        state.held += 1 // the pre-background pass, overlapping it
        #expect(!state.isSuspended)
        state.held -= 1
        #expect(!state.isSuspended)
        state.held -= 1
        #expect(state.isSuspended)
        state.held += 1
        state.inBackground = false
        state.held -= 1
        #expect(!state.isSuspended)
    }
}
