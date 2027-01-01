import Foundation
import GRDB
import os
import Synchronization

/// Cheap, *catchable* integrity gate for an on-disk SQLite store, run before the
/// file is handed to an ORM that would otherwise abort *natively* on corruption.
///
/// Why this exists: SwiftData's `ModelContainer` open probes the schema with
/// `-[NSSQLiteConnection _hasTableWithName:]`, which on a malformed store aborts
/// the process below the Swift error layer — a `do`/`catch` around the container
/// open cannot save it (the build-30 `StoreRecovery.countUserRows` launch crash).
/// GRDB's own SQLite open plus a raw `PRAGMA quick_check` fails *throwably*
/// instead, so a corrupt store becomes a branch we can handle (quarantine,
/// recover, or launch in-memory) rather than a hard crash at launch.
///
/// The invariant this enforces at its call sites: **no SQLite file reaches a
/// SwiftData open without first passing `isReadable`.** Both the recovery probe
/// (`StoreRecovery.userDataCount`) and the live container open
/// (`StoreRecovery.openContainer(at:)`) funnel through here.
enum StoreHealth {
    /// Whether the SQLite store at `url` is safe to hand to SwiftData.
    ///
    /// `false` only on *evidence of corruption*: the file is not a database, its
    /// pages are malformed, or `PRAGMA quick_check` reports a problem. A
    /// **missing** file counts as readable (`true`): a fresh install has no store
    /// yet and SwiftData creating one is the normal path. So does a probe that
    /// could not run to a verdict — a permission error on a locked device
    /// (Data Protection, background launch), an interrupted statement, a busy
    /// file — because the recovery this gate feeds replaces the canonical store
    /// with an older candidate, and a transient error must never trigger that.
    /// `checkedFiles` keeps the signatures of files that passed for the next launch.
    nonisolated static func isReadable(at url: URL, checkedFiles: some ChoiceStore = DeviceOnlyDefaults.shared) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        switch probe(at: url, allowsReadWriteFallback: true, checkedFiles: checkedFiles, inspect: { _ in }) {
        case .healthy:
            return true
        case let .corrupt(detail):
            Logger.storeHealth.error("Store corrupt at \(url.path, privacy: .public): \(detail, privacy: .public)")
            return false
        case let .inconclusive(detail):
            Logger.storeHealth.error("Store integrity probe inconclusive at \(url.path, privacy: .public): \(detail, privacy: .public)")
            return true
        }
    }

    /// The rows in `tables` of the SwiftData store at `url`, counted with plain
    /// SQL on the same read-only connection that runs `quick_check`.
    ///
    /// This is how launch learns the journal has data without opening a
    /// throwaway `ModelContainer` on the App Group store: that container opens
    /// read-write, and releasing it closes the store's last connection, which
    /// checkpoints the WAL into the database file. A prewarmed launch suspended
    /// during that write is killed with `0xdead10cc`. A read-only connection
    /// writes nothing and skips the checkpoint.
    ///
    /// A table the store lacks counts as empty: the migration that would create
    /// it creates it empty. `nil` when the probe cannot answer — the file is
    /// missing, is not a Core Data store (no `Z_METADATA`), fails `quick_check`,
    /// or cannot be opened read-only — and the caller falls back to counting
    /// through SwiftData.
    nonisolated static func rowCount(
        at url: URL, tables: [String], checkedFiles: some ChoiceStore = DeviceOnlyDefaults.shared,
    ) -> Int? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let verdict = probe(at: url, allowsReadWriteFallback: false, checkedFiles: checkedFiles) { db -> Int? in
            guard try db.tableExists("Z_METADATA") else { return nil }
            var total = 0
            for table in tables {
                guard try db.tableExists(table) else { continue }
                total += try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table.quotedDatabaseIdentifier)") ?? 0
            }
            return total
        }
        switch verdict {
        case let .healthy(count):
            return count
        case let .corrupt(detail):
            Logger.storeHealth.error("Store corrupt at \(url.path, privacy: .public): \(detail, privacy: .public)")
            return nil
        case let .inconclusive(detail):
            Logger.storeHealth.error("Store row count inconclusive at \(url.path, privacy: .public): \(detail, privacy: .public)")
            return nil
        }
    }

    private enum Verdict<Value> {
        case healthy(Value)
        case corrupt(String)
        case inconclusive(String)
    }

    /// Open a throwaway connection, run `quick_check`, run `inspect` on the same
    /// connection when the check passes, and drop the connection.
    ///
    /// Read-only first: a read-only connection takes no write lock and skips the
    /// WAL checkpoint SQLite otherwise runs when the last connection closes —
    /// that checkpoint, an fsync on the App Group store during launch, is where
    /// iOS suspends and kills the process (`SerializedDatabase.deinit`
    /// crashes). SQLite opens a WAL-mode store read-only whenever it can create
    /// the `-shm` beside it, which a sandbox directory always allows; the
    /// read-write open remains as the fallback for the case where it cannot,
    /// when `allowsReadWriteFallback` permits it. Both connections observe
    /// suspension so an in-flight `quick_check` is interrupted rather than
    /// holding its lock into suspension.
    ///
    /// The busy timeout waits out a lock another connection is still letting go
    /// of — the widget finishing a read of the App Group store, or a container
    /// released a moment ago — so the header is actually read and judged. Without
    /// it a busy store returns `SQLITE_BUSY` before the header is examined,
    /// which reads as inconclusive and lets a corrupt file through the gate.
    private nonisolated static func probe<Value>(
        at url: URL,
        allowsReadWriteFallback: Bool,
        checkedFiles: some ChoiceStore,
        inspect: (Database) throws -> Value,
    ) -> Verdict<Value> {
        var config = Configuration()
        config.label = "piru-storehealth"
        config.observesSuspensionNotifications = true
        config.busyMode = .timeout(1)
        var readOnly = config
        readOnly.readonly = true
        let queue: DatabaseQueue
        do {
            queue = try DatabaseQueue(path: url.path, configuration: readOnly)
        } catch let error as DatabaseError where error.indicatesCorruption {
            return .corrupt(error.description)
        } catch {
            guard allowsReadWriteFallback else { return .inconclusive(error.localizedDescription) }
            do {
                queue = try DatabaseQueue(path: url.path, configuration: config)
            } catch let error as DatabaseError where error.indicatesCorruption {
                return .corrupt(error.description)
            } catch {
                return .inconclusive(error.localizedDescription)
            }
        }
        do {
            return try queue.read { db -> Verdict<Value> in
                let files = FileSignature(of: url)
                if !passedCheck(files, at: url, store: checkedFiles) {
                    let result = try String.fetchOne(db, sql: "PRAGMA quick_check")
                    guard result == "ok" else { return .corrupt("quick_check: \(result ?? "nil")") }
                    if FileSignature(of: url) == files {
                        recordPassedCheck(files, at: url, store: checkedFiles)
                    }
                }
                return try .healthy(inspect(db))
            }
        } catch let error as DatabaseError where error.indicatesCorruption {
            return .corrupt(error.description)
        } catch {
            return .inconclusive(error.localizedDescription)
        }
    }
}

extension StoreHealth {
    /// Forgets what the integrity check found of the store named `storeName`, once its
    /// files are deleted.
    nonisolated static func forgetCheck(ofStore storeName: String, checkedFiles: some ChoiceStore = DeviceOnlyDefaults.shared) {
        checked.withLock { $0 = $0.filter { URL(fileURLWithPath: $0.key).lastPathComponent != storeName } }
        var stamps = checkedFiles[.storeHealthCheckedFiles]
        guard stamps.removeValue(forKey: storeName) != nil else { return }
        checkedFiles[.storeHealthCheckedFiles] = stamps
    }
}

private extension StoreHealth {
    /// The store's files as they were when `quick_check` last passed on them, by store path.
    /// A probe of files still the same skips the check: launch probes the store up to three
    /// times before opening it, and each check reads every page of the journal. Kept in
    /// memory for this process and in the device-only ``ChoiceKey/storeHealthCheckedFiles``
    /// for the next launch, which finds the files as the last one left them when it wrote
    /// nothing.
    nonisolated static let checked = Mutex<[String: FileSignature]>([:])

    /// The file signature carries each file's number, so two stores of one name in different
    /// folders never pass for each other.
    nonisolated static func passedCheck(_ files: FileSignature, at url: URL, store: some ChoiceStore) -> Bool {
        if checked.withLock({ $0[url.path] }) == files { return true }
        guard store[.storeHealthCheckedFiles][url.lastPathComponent] == files.stamp else { return false }
        checked.withLock { $0[url.path] = files }
        return true
    }

    nonisolated static func recordPassedCheck(_ files: FileSignature, at url: URL, store: some ChoiceStore) {
        checked.withLock { $0[url.path] = files }
        var stamps = store[.storeHealthCheckedFiles]
        stamps[url.lastPathComponent] = files.stamp
        store[.storeHealthCheckedFiles] = stamps
    }

    /// The identity, size and modification time of a store and its write-ahead log. The
    /// file number tells a file copied into the store's place, which keeps the original's
    /// modification time, from the one that was checked.
    nonisolated struct FileSignature: Equatable, Sendable {
        struct File: Equatable, Sendable {
            let number: Int?
            let size: Int?
            let modified: Date?
        }

        let files: [File]

        init(of url: URL) {
            files = ["", "-wal"].map { suffix in
                let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path + suffix)) ?? [:]
                return File(
                    number: (attributes[.systemFileNumber] as? NSNumber)?.intValue,
                    size: (attributes[.size] as? NSNumber)?.intValue,
                    modified: attributes[.modificationDate] as? Date,
                )
            }
        }

        /// The signature as one string, for the copy kept across launches.
        var stamp: String {
            files.map { file in
                let modified = file.modified.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "-"
                return "\(file.number.map(String.init) ?? "-"):\(file.size.map(String.init) ?? "-"):\(modified)"
            }.joined(separator: "|")
        }
    }
}
