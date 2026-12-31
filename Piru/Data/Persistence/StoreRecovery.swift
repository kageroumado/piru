import Foundation
import GRDB
import Observation
import os
import SwiftData

/// Owns the on-disk SwiftData store: where it lives, recovering orphaned data
/// into it, and backing it up before anything destructive.
///
/// The data loss this guards against: a store moved aside (quarantined after a
/// failed open, or backed up before a recovery) leaves the canonical store empty
/// behind it. This type decides by *whether the canonical store has data*, and
/// recovers from any data-bearing backup or quarantined store it can find.
///
/// Delete Everything removes recovery copies so they cannot restore erased records.
nonisolated enum StoreRecovery {
    static let storeName = "default.store"
    /// Sibling files a SwiftData/SQLite store is made of.
    static let storeSuffixes = ["", "-shm", "-wal"]

    /// Sidecar reasons that represent a deliberate user choice (Delete Everything,
    /// or the pre-restore snapshot). These are NEVER auto-recovered — resurrecting
    /// them would undo an intentional delete. They remain visible for *manual*
    /// recovery in the Data & Storage screen. Everything else (``corrupt``,
    /// ``empty-before-recovery``) is an unintended quarantine and IS auto-recovered.
    static let intentionalReasons: Set<String> = [
        "predelete", "prerestore", "prepsid", mergeReason, mergeUndoReason, journalToolsReason,
    ]

    /// The sidecar reason of the copy set aside before a Journal Tools change (Devices & Backup ▸
    /// Journal Tools), listed under Saved Copies as "Before a Journal Tool".
    static let journalToolsReason = "pretools"

    /// The sidecar reason of the copy set aside before another journal merges into this one
    /// through sync.
    static let mergeReason = "premerge"

    /// The sidecar reason the merged journal is moved aside under when a merge is undone: it
    /// holds what was logged since the merge.
    static let mergeUndoReason = "preundo"

    // MARK: - Schema-migration policy

    //
    // The app opens the store with **automatic lightweight migration** and *no*
    // explicit `SchemaMigrationPlan`. SwiftData infers the migration from the
    // on-disk shape to the current ``PiruSchema/models``, which covers every
    // additive change (new entities, new optional or defaulted properties). A
    // per-row UUID added to an existing entity is finished *after* open by
    // ``backfillDuplicateEntryIDs(container:)``: lightweight migration fills one
    // shared UUID into every existing row, and the backfill uniquifies them.
    //
    // Never hold a full `VersionedSchema` ladder: several `VersionedSchema`s that
    // reference the same live `@Model` collide on SwiftData's compiled-shape
    // checksum ("Duplicate version checksums", uncatchable at launch) and force
    // byte-frozen copies of every changed entity.
    //
    // Add a plan only for a non-additive change (a property rename, a type
    // change, a new required field that lightweight migration cannot infer): a
    // scoped one-shot `VersionedSchema` pair plus a `.custom` `MigrationStage`
    // that freezes **only the changed entity**, retired once no pre-change store
    // can still exist in the wild.

    // MARK: - Locations

    /// The store the app has open: the active profile's (``ProfileScope``).
    /// The owner's is ``ownerStoreURL()``; another profile's is its own file
    /// beside it.
    nonisolated static func canonicalStoreURL() -> URL {
        storeURL(forProfile: ProfileScope.currentID)
    }

    /// The owner's store, in the shared App Group container (with the same
    /// fallbacks the app uses so a misconfigured entitlement still launches).
    /// Every recovery path in this type works on it: every `default.store.*`
    /// sidecar belongs to the owner.
    nonisolated static func ownerStoreURL() -> URL {
        ProfileRegistry.containerURL.appendingPathComponent(activeStoreName)
    }

    /// Where a profile's store lives. An id the registry no longer lists
    /// resolves to the owner's store.
    nonisolated static func storeURL(forProfile id: UUID) -> URL {
        guard let profile = ProfileRegistry.profile(id: id) else { return ownerStoreURL() }
        return storeURL(for: profile)
    }

    nonisolated static func storeURL(for profile: PiruProfile) -> URL {
        profile.isOwner ? ownerStoreURL() : ProfileRegistry.containerURL.appendingPathComponent(profile.storeFileName)
    }

    /// The store file this launch opens: ``storeName``, or for a DEBUG
    /// screenshot tour or perf run a store of its own beside it. Both reseed,
    /// which wipes whatever store they open — and on a Mac the debug build shares
    /// its App Group container with the installed app's real journal.
    nonisolated static var activeStoreName: String {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-piruScreenshots") { return "screenshots.store" }
            if ProcessInfo.processInfo.arguments.contains("-piruPerf") { return "perf.store" }
        #endif
        return storeName
    }

    // MARK: - Recovery (run before opening the main container)

    /// Ensure the canonical store holds the user's data. If it's empty/absent but
    /// a data-bearing *unintentionally-quarantined* store exists,
    /// recover the richest one (backing up the empty canonical first). Returns the
    /// canonical URL to open.
    ///
    /// Never gate this on a "completed" flag: a flag set by one run strands data
    /// when a later failure quarantines the real store behind it. Intent is encoded
    /// in the sidecar *name* instead: ``intentionalReasons`` (a deliberate Delete
    /// Everything or pre-restore snapshot) are excluded from auto-recovery, so an
    /// empty store the user chose stays empty, while a `corrupt-*` quarantine is
    /// always reclaimed.
    @discardableResult
    static func prepareCanonicalStore() -> URL {
        let canonical = ownerStoreURL()

        // Sealed, on a locked phone: the store cannot be read, which says
        // nothing about what is in it. Recovery leaves it exactly as it is.
        if StoreSeal.isSealedShut(canonical) { return canonical }

        // Canonical already holds data → nothing to do (the common, fast path).
        // Counted with plain SQL on a read-only connection, so a launch that
        // finds data writes nothing to the App Group store before the real
        // container opens. See ``launchUserDataCount(at:)``.
        if launchUserDataCount(at: canonical) > 0 { return canonical }

        // Empty / absent / unreadable: recover the richest *unintended* candidate.
        guard let (source, count) = richestRecoverableStore(excluding: canonical), count > 0 else {
            Logger.storeRecovery.info("No data-bearing store to recover; canonical stays as-is.")
            return canonical
        }
        // Never overwrite: move the current (empty/unreadable) canonical aside first.
        if anyFileExists(at: canonical) {
            backUpStore(at: canonical, reason: "empty-before-recovery")
        }
        do {
            try copyStore(from: source, to: canonical)
            Logger.storeRecovery.notice(
                "Recovered \(count, privacy: .public) entries into the canonical store from \(source.lastPathComponent, privacy: .public)",
            )
        } catch {
            Logger.storeRecovery.error("Store recovery copy failed: \(error.localizedDescription, privacy: .public)")
        }
        return canonical
    }

    // MARK: - Opening

    /// The container ``openContainer(at:)`` built, and why the persistent store
    /// could not back it when it fell back to memory.
    struct OpenedStore {
        let container: ModelContainer
        /// The open failure, for the diagnostics report; `nil` when `container`
        /// is backed by the store on disk.
        let failureDetail: String?

        var isInMemoryFallback: Bool {
            failureDetail != nil
        }
    }

    /// Build the SwiftData `ModelContainer` on the store at `storeURL`. The open
    /// is layered so an upgrade never loses visible data:
    ///
    /// 1. **Automatic lightweight migration** — open the bare current schema with
    ///    *no* explicit `SchemaMigrationPlan`. SwiftData infers the migration from
    ///    whatever shape is on disk to ``PiruSchema/models``. Every shipped change
    ///    is additive (new entities, new optional/defaulted properties), and this
    ///    absorbs them all, including intermediate dev/TestFlight shapes. The one
    ///    non-additive step (per-row `DoseEntry.id`) is finished *after* open by
    ///    ``backfillDuplicateEntryIDs(container:)``. See the schema-migration
    ///    policy above.
    /// 2. **Preserve + in-memory** — if the store still won't open, it is left on
    ///    disk untouched (a future version can recover it), the failure is
    ///    returned in ``OpenedStore/failureDetail``, and the container is a
    ///    transient in-memory store, so the app runs instead of crashing.
    ///
    /// Never answer an open failure with a fresh empty persistent store: data
    /// written into it fragments the journal across two stores, the worst
    /// outcome this path can produce.
    static func openContainer(at storeURL: URL) -> OpenedStore {
        // .none is critical: the app carries iCloud (CloudDocuments)
        // entitlements for its encrypted backup file, and SwiftData would
        // otherwise auto-enable CloudKit mirroring, which this schema can't
        // satisfy (non-optional attributes, .unique constraints), failing
        // every container open.
        let config = ModelConfiguration(url: storeURL, cloudKitDatabase: .none)

        // The `quick_check` gate keeps a corrupt store from reaching SwiftData's
        // open, which aborts the process *natively* on malformed SQLite instead
        // of throwing, a failure the `catch` below could never intercept. A
        // missing file passes the gate (fresh install).
        let failureDetail: String
        if StoreHealth.isReadable(at: storeURL) {
            do {
                let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
                return OpenedStore(container: container, failureDetail: nil)
            } catch {
                Logger.app.fault("Store open failed under automatic lightweight migration: \(error.localizedDescription, privacy: .public). Preserving the store on disk and launching in-memory; data is not lost.")
                failureDetail = error.localizedDescription
            }
        } else {
            Logger.app.fault("Store failed the integrity pre-check. Preserving the store on disk and launching in-memory; data is not lost.")
            failureDetail = "Store failed the SQLite integrity pre-check (PRAGMA quick_check)."
        }

        // An in-memory container fails only when the schema itself is invalid,
        // which no launch can recover from.
        do {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
            )
            return OpenedStore(container: container, failureDetail: failureDetail)
        } catch {
            fatalError("Failed to create even an in-memory ModelContainer: \(error)")
        }
    }

    /// Ensure every synced record carries its own unique id, reassigning
    /// duplicates in place. Call once right after the container opens.
    ///
    /// It is the sole guarantor of per-row id uniqueness for these models, because
    /// the store opens via automatic lightweight migration with no explicit plan: a
    /// lightweight migration that adds a `UUID` property evaluates the default
    /// expression **once** and fills the *same* UUID into every pre-existing row,
    /// so a store from before that property arrives here with duplicates, which
    /// sync would read as one record.
    ///
    /// Data-driven rather than flagged: a flag would go stale the moment the user
    /// restores an older sidecar store (Data & Storage screen) or the store is
    /// swapped by recovery, silently reintroducing duplicates behind it. Launch
    /// gates it per build and store change (``LaunchPassGate``).
    ///
    /// First occurrence keeps its id (stable references survive); later
    /// duplicates get fresh UUIDs. Never deletes, never touches any other field.
    @MainActor
    static func backfillDuplicateEntryIDs(container: ModelContainer) {
        let context = container.mainContext
        do {
            var reassigned = 0
            reassigned += try uniquify(DailyDoseItem.self, id: \.syncID, in: context)
            reassigned += try uniquify(QuickLogDose.self, id: \.syncID, in: context)
            reassigned += try uniquify(CustomDrinkPreset.self, id: \.syncID, in: context)
            reassigned += try uniquify(CustomUnitPreset.self, id: \.syncID, in: context)
            reassigned += try uniquify(InventoryItem.self, id: \.id, in: context)
            reassigned += try uniquify(CustomSubstanceRecord.self, id: \.id, in: context)
            reassigned += try uniquify(LabMeasurement.self, id: \.id, in: context)
            reassigned += try uniquify(Appointment.self, id: \.id, in: context)
            reassigned += try uniquify(PublishedShare.self, id: \.id, in: context)
            guard reassigned > 0 else { return }
            try context.save()
            Logger.storeRecovery.notice("Backfilled \(reassigned, privacy: .public) duplicate record sync ids")
        } catch {
            Logger.storeRecovery.error("Record id backfill failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private static func uniquify<M: PersistentModel>(
        _: M.Type, id keyPath: ReferenceWritableKeyPath<M, UUID>, in context: ModelContext,
    ) throws -> Int {
        let rows = try context.fetch(FetchDescriptor<M>())
        var seen = Set<UUID>()
        seen.reserveCapacity(rows.count)
        var reassigned = 0
        for row in rows where !seen.insert(row[keyPath: keyPath]).inserted {
            let fresh = UUID()
            row[keyPath: keyPath] = fresh
            seen.insert(fresh)
            reassigned += 1
        }
        return reassigned
    }

    /// The data-bearing recovery candidate with the most rows, or `nil` if none
    /// hold data. Excludes intentional snapshots (see ``intentionalReasons``).
    static func richestRecoverableStore(excluding canonical: URL) -> (url: URL, count: Int)? {
        var best: (url: URL, count: Int)?
        for candidate in recoveryCandidates(excluding: canonical, includeIntentional: false) {
            let n = userDataCount(at: candidate)
            if n > (best?.count ?? 0) { best = (candidate, n) }
        }
        return best
    }

    /// Stores we might recover from: the timestamped sidecars (quarantined /
    /// backed-up / superseded) of the store at `canonical`, the files beside it named
    /// `<its name>.<reason>-<timestamp>`. When `includeIntentional` is false,
    /// deliberate snapshots (`predelete` / `prerestore`) are omitted so they are
    /// never auto-resurrected.
    static func recoveryCandidates(excluding canonical: URL, includeIntentional: Bool) -> [URL] {
        var out: [URL] = []
        let dir = canonical.deletingLastPathComponent()
        let prefix = canonical.lastPathComponent + "."
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for name in entries {
                // Sidecar main files only (skip their -shm/-wal): <store>.<tag>-<ts>
                guard name.hasPrefix(prefix), !name.hasSuffix("-shm"), !name.hasSuffix("-wal")
                else { continue }
                if !includeIntentional, let reason = sidecarReason(name), intentionalReasons.contains(reason) {
                    continue
                }
                out.append(dir.appendingPathComponent(name))
            }
        }
        if !includeIntentional, let resetDate = Defaults[.journalResetDate] {
            out = out.filter { url in
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                      let modified = values.contentModificationDate else { return false }
                return modified > resetDate
            }
        }
        return out
    }

    /// Deletes every sidecar of the store at `store`, intentional snapshots included.
    static func deleteRecoveryCopies(of store: URL = ownerStoreURL()) throws {
        for base in recoveryCandidates(excluding: store, includeIntentional: true) {
            for suffix in storeSuffixes {
                let url = URL(fileURLWithPath: base.path + suffix)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Extract the `<reason>` from a sidecar filename `<store>.<reason>-<ts>`, the store being
    /// `default.store` or a profile's `profile-<uuid>.store` (ignoring a trailing `-shm`/`-wal`).
    /// Returns `nil` for a non-sidecar name.
    static func sidecarReason(_ fileName: String) -> String? {
        guard let store = fileName.range(of: ".store.") else { return nil }
        var tag = String(fileName[store.upperBound...])
        for suffix in ["-shm", "-wal"] where tag.hasSuffix(suffix) {
            tag = String(tag.dropLast(suffix.count))
        }
        // Drop the trailing `-<timestamp>`.
        guard let dash = tag.lastIndex(of: "-") else { return tag }
        return String(tag[tag.startIndex ..< dash])
    }

    // MARK: - Backup

    /// Move a store and its siblings aside to `<name>.<reason>-<timestamp>`.
    /// A move (not copy) so the slot is freed for a fresh store, and a move
    /// (not delete) so the bytes are always preserved.
    static func backUpStore(at storeURL: URL, reason: String) {
        let fm = FileManager.default
        let dir = storeURL.deletingLastPathComponent()
        let base = storeURL.lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in storeSuffixes {
            let src = dir.appendingPathComponent(base + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dir.appendingPathComponent("\(base).\(reason)-\(stamp)\(suffix)")
            do {
                try fm.moveItem(at: src, to: dst)
                Logger.storeRecovery.notice("Backed up store file → \(dst.lastPathComponent, privacy: .public)")
            } catch {
                Logger.storeRecovery.error("Backup of \(src.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Copy (not move) the canonical store and its siblings to a timestamped
    /// sidecar, leaving the live store in place. Used before a destructive but
    /// intentional action (Settings → Delete All) so it's always recoverable.
    static func snapshotStore(reason: String, at store: URL = canonicalStoreURL()) {
        let fm = FileManager.default
        let dir = store.deletingLastPathComponent()
        let base = store.lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in storeSuffixes {
            let src = dir.appendingPathComponent(base + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dir.appendingPathComponent("\(base).\(reason)-\(stamp)\(suffix)")
            do {
                try fm.copyItem(at: src, to: dst)
            } catch {
                Logger.storeRecovery.error("Snapshot of \(src.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        Logger.storeRecovery.notice("Snapshot taken before \(reason, privacy: .public)")
    }

    /// Copies the owner's store to a timestamped sidecar, leaving the store in place, for a
    /// caller that must not go on without the copy: throws when the copy cannot be made or there
    /// is no store, after taking away what it wrote. Answers the copy.
    ///
    /// The copy is SQLite's online backup of one read transaction (``backUpDatabase(at:to:)``),
    /// so sync and the views may write while it is taken: a file copy of a live WAL store can
    /// pair the database file with a `-wal` from another moment.
    @discardableResult
    static func setAside(reason: String, at store: URL = ownerStoreURL()) throws -> URL {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = store.deletingLastPathComponent().appendingPathComponent("\(store.lastPathComponent).\(reason)-\(stamp)")
        do {
            guard fm.fileExists(atPath: store.path) else { throw CocoaError(.fileNoSuchFile) }
            try backUpDatabase(at: store, to: copy)
        } catch {
            for suffix in storeSuffixes {
                try? fm.removeItem(at: URL(fileURLWithPath: copy.path + suffix))
            }
            throw error
        }
        Logger.storeRecovery.notice("Copy set aside before \(reason, privacy: .public)")
        return copy
    }

    /// Writes a consistent copy of the SQLite database at `source` to `destination`, a path
    /// with no database yet, with SQLite's online backup: every page as one read transaction
    /// sees it, the WAL folded in, whatever other connections write meanwhile. The source is
    /// opened read-only where it can be, as ``StoreHealth`` opens it; both connections let go of
    /// their locks when the app is suspended (``DatabaseSuspension``).
    nonisolated static func backUpDatabase(at source: URL, to destination: URL) throws {
        var config = Configuration()
        config.label = "piru-setaside"
        config.observesSuspensionNotifications = true
        config.busyMode = .timeout(5)
        var readOnly = config
        readOnly.readonly = true
        let reader: DatabaseQueue
        do {
            reader = try DatabaseQueue(path: source.path, configuration: readOnly)
        } catch {
            reader = try DatabaseQueue(path: source.path, configuration: config)
        }
        let writer = try DatabaseQueue(path: destination.path, configuration: config)
        DatabaseSuspension.adoptCurrentState()
        try reader.backup(to: writer)
    }

    // MARK: - Helpers

    /// The models whose rows decide whether a store holds the user's data:
    /// every model in ``PiruSchema/models`` except ``derivedModels``. A store
    /// with any one of these rows — a session, a stock item, a routine, a lab
    /// value, a custom substance, a profile — is never moved aside for an older
    /// store, and a model added to the schema counts until it is listed as derived.
    static var userDataModels: [any PersistentModel.Type] {
        let derived = Set(derivedModels.map { ObjectIdentifier($0) })
        return PiruSchema.models.filter { !derived.contains(ObjectIdentifier($0)) }
    }

    /// Models the app writes into a store with no user action, so a row of
    /// them is no evidence the store holds the user's data. Counting one would
    /// make a freshly created store look data-bearing and block recovery from
    /// the store that really holds the journal.
    ///
    /// - ``ToleranceState``: a cache of the dose-log replay, rewritten on launch.
    /// - ``NotificationPreferences``: seeded on every configure when the store
    ///   has none.
    ///
    /// ``SubstanceColor`` counts: a row is minted only for a substance the user
    /// logged, stocked, scheduled or imported, or picked a color for.
    static var derivedModels: [any PersistentModel.Type] {
        [ToleranceState.self, NotificationPreferences.self]
    }

    /// The SQLite tables behind ``userDataModels``. Core Data stores an entity
    /// in the table `Z` + its uppercased entity name, and SwiftData names the
    /// entity after the model type; none of these models has a subentity
    /// sharing its table.
    static var userDataTables: [String] {
        userDataModels.map { "Z" + String(describing: $0).uppercased() }
    }

    /// ``userDataCount(at:)`` for the canonical store at launch.
    ///
    /// Launch runs inside `App.init`, which a prewarmed or background launch
    /// can be suspended in at any moment, and the canonical store lives in the
    /// shared App Group container, where a SQLite lock held into suspension is
    /// a `0xdead10cc` kill. ``userDataCount(at:)`` answers by opening a
    /// throwaway `ModelContainer`, read-only on the store, or read-write on a
    /// scratch copy when it must migrate: a full Core Data stack, in the one
    /// stretch of the launch that the system may cut short. The plain-SQL
    /// count on a read-only connection (``StoreHealth/rowCount(at:tables:)``)
    /// writes nothing and is exact whenever the file is a healthy Core Data
    /// store, so the SwiftData count runs only when it cannot answer.
    static func launchUserDataCount(at url: URL) -> Int {
        guard anyFileExists(at: url) else { return 0 }
        return StoreHealth.rowCount(at: url, tables: userDataTables) ?? userDataCount(at: url)
    }

    /// Count user-data rows in the store at `url`. Returns 0 if the store is
    /// absent/empty, or -1 if it exists but no strategy can read it (genuine
    /// corruption, locked/encrypted, or an irreconcilable schema).
    ///
    /// Two strategies, cheapest first:
    /// 1. Read-only open under the *current* schema (works once the store is at
    ///    the latest version — the common, fast path). Read-only, so the probe
    ///    takes no write lock and never checkpoints the WAL into `url`.
    /// 2. A migrating copy: clone the store to scratch and open it with automatic
    ///    lightweight migration (which a read-only probe cannot do), then count.
    ///    This absorbs *any* older or intermediate on-disk shape, so recovery can
    ///    see its data instead of writing it off as unreadable and quarantining it.
    static func userDataCount(at url: URL) -> Int {
        guard anyFileExists(at: url) else { return 0 }
        // Integrity gate: a corrupt store must never be handed to a SwiftData
        // `ModelContainer` open, which aborts the process *natively* (below the
        // Swift error layer) on malformed SQLite rather than throwing.
        // `quick_check` fails throwably, so corruption
        // resolves to "unreadable" (-1), which recovery already handles by
        // recovering from a data-bearing candidate instead.
        guard StoreHealth.isReadable(at: url) else {
            Logger.storeRecovery.error("Store at \(url.lastPathComponent, privacy: .public) failed the integrity pre-check; treating as unreadable")
            return -1
        }
        if let count = countUserRows(at: url, allowsSave: false) { return count }
        if let count = countViaMigratingCopy(at: url) { return count }
        return -1
    }

    /// Strategy 2 of ``userDataCount(at:)``: copy the store to a scratch location
    /// and open it with automatic lightweight migration (allowing saves, since
    /// migration writes), then count. Operates on a *copy* so the original is
    /// never mutated by the probe. Returns `nil` if even this fails.
    private static func countViaMigratingCopy(at url: URL) -> Int? {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory
            .appending(path: "piru-count-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: scratch) }
        do {
            try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
            let dest = scratch.appendingPathComponent(storeName)
            try copyStore(from: url, to: dest)
            // No migration plan → SwiftData infers a lightweight migration from the
            // store's on-disk shape to the current models. Additive intermediate
            // schemas migrate cleanly; the count is then exact.
            return countUserRows(at: dest, allowsSave: true)
        } catch {
            return nil
        }
    }

    /// The configuration a row-count probe opens `url` with: read-only unless
    /// `allowsSave`, which only the scratch copy in
    /// ``countViaMigratingCopy(at:)`` passes.
    static func probeConfiguration(at url: URL, allowsSave: Bool = false) -> ModelConfiguration {
        // .none — never let the iCloud entitlement pull this probe into CloudKit
        // setup (the schema is CloudKit-incompatible). See openContainer(at:).
        ModelConfiguration(url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
    }

    private static func countUserRows(at url: URL, allowsSave: Bool = false) -> Int? {
        do {
            let config = probeConfiguration(at: url, allowsSave: allowsSave)
            let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
            let context = ModelContext(container)
            var total = 0
            for model in userDataModels {
                guard let count = rowCount(of: model, in: context) else { return nil }
                total += count
            }
            return total
        } catch {
            return nil
        }
    }

    /// A table's row count, or `nil` when the store failed underneath the read. Core Data answers
    /// a count that hit an I/O error with `NSNotFound` rather than throwing, and summing that
    /// overflowed and crashed recovery.
    private static func rowCount<Model: PersistentModel>(of _: Model.Type, in context: ModelContext) -> Int? {
        let count = (try? context.fetchCount(FetchDescriptor<Model>())) ?? 0
        return count == NSNotFound || count < 0 ? nil : count
    }

    private static func anyFileExists(at storeURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: storeURL.path)
    }

    /// Copy a store and its siblings to `dest` (overwriting only after the
    /// caller has backed up any existing dest). Copies -shm/-wal too so an
    /// uncheckpointed WAL is preserved and replayed on open.
    static func copyStore(from source: URL, to dest: URL) throws {
        let fm = FileManager.default
        let srcDir = source.deletingLastPathComponent()
        let srcBase = source.lastPathComponent
        let dstDir = dest.deletingLastPathComponent()
        let dstBase = dest.lastPathComponent
        for suffix in storeSuffixes {
            let src = srcDir.appendingPathComponent(srcBase + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dstDir.appendingPathComponent(dstBase + suffix)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst) // safe: caller backed it up first
            }
            try fm.copyItem(at: src, to: dst)
        }
    }

    // MARK: - Inventory & manual recovery (Data & Storage screen)

    /// Total on-disk size of the canonical store and its `-wal`/`-shm` siblings.
    static func canonicalStoreBytes() -> Int64 {
        byteSize(of: canonicalStoreURL())
    }

    /// Combined byte size of a store main file plus its `-wal`/`-shm` siblings.
    static func byteSize(of storeURL: URL) -> Int64 {
        let fm = FileManager.default
        let dir = storeURL.deletingLastPathComponent()
        let base = storeURL.lastPathComponent
        var total: Int64 = 0
        for suffix in storeSuffixes {
            let path = dir.appendingPathComponent(base + suffix).path
            if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    /// Every sidecar store on disk that could be restored — quarantined
    /// (`corrupt`), pre-recovery, *and* intentional snapshots (`predelete` /
    /// `prerestore`) — each with its row count, size, and timestamp, newest first.
    /// Unlike auto-recovery, this lists intentional snapshots too so the user can
    /// deliberately roll back from the Data & Storage screen. The copies are those of the store
    /// at `store`, the owner's unless another is named.
    static func recoverableStores(of store: URL = ownerStoreURL()) -> [RecoverableStore] {
        recoveryCandidates(excluding: store, includeIntentional: true)
            .map { url in
                let name = url.lastPathComponent
                return RecoverableStore(
                    url: url,
                    reason: sidecarReason(name) ?? "backup",
                    rowCount: userDataCount(at: url),
                    timestamp: sidecarTimestamp(name),
                    bytes: byteSize(of: url),
                )
            }
            // An empty file is not a "copy" to surface. Unreadable-but-present
            // stores (bytes > 0, rowCount -1) stay: the user can still send
            // their logs from them.
            .filter { $0.bytes > 0 }
            .sorted { ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast) }
    }

    /// Why ``restore(from:to:settingAsideAs:installing:)`` failed with the store in place moved
    /// aside: the restored copy could not be put in its slot, and neither could the store that
    /// was there. Every other failure leaves that store where it was.
    struct RestoreLeftStoreAside: Error {
        /// Where the store that was in place now is.
        let setAside: URL
        let underlying: any Error
    }

    /// Restore a specific sidecar into the canonical slot, moving the current canonical aside
    /// first under `reason` (never destructive). The app must be relaunched afterwards so a
    /// fresh `ModelContainer` opens the restored store.
    ///
    /// All or nothing: the sidecar is copied to a folder beside the canonical slot first, and
    /// only a whole copy is moved in. A failure moves the store that was in place back, and
    /// only when that fails too does it throw ``RestoreLeftStoreAside``. `moving` makes every
    /// move of a store file the restore makes.
    static func restore(
        from sidecar: URL, to canonical: URL = ownerStoreURL(), settingAsideAs reason: String = "before-manual-restore",
        moving: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) },
    ) throws {
        let fm = FileManager.default
        // Checked before the store in place moves: a copy that is gone must leave it where it is.
        guard anyFileExists(at: sidecar) else { throw CocoaError(.fileNoSuchFile) }
        // On the canonical store's volume, so the staged files move in rather than copy.
        let stagingFolder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: canonical, create: true)
        defer { try? fm.removeItem(at: stagingFolder) }
        let staged = stagingFolder.appendingPathComponent(canonical.lastPathComponent)
        try copyStore(from: sidecar, to: staged)
        // Only the owner's store syncs.
        if canonical.path == ownerStoreURL().path {
            SyncCoordinator.journalWillBeReplaced(.replace)
        }
        let setAside = try setAsideForRestore(canonical, reason: reason, moving: moving)
        var installed: [URL] = []
        do {
            for suffix in storeSuffixes {
                let file = URL(fileURLWithPath: staged.path + suffix)
                guard fm.fileExists(atPath: file.path) else { continue }
                let slot = URL(fileURLWithPath: canonical.path + suffix)
                try moving(file, slot)
                installed.append(slot)
            }
        } catch {
            for slot in installed {
                try? fm.removeItem(at: slot)
            }
            do {
                try putBack(setAside, at: canonical, moving: moving)
            } catch {
                Logger.storeRecovery.error("A failed restore could not put the store back: \(error.localizedDescription, privacy: .public)")
                throw RestoreLeftStoreAside(setAside: setAside.base, underlying: error)
            }
            throw error
        }
        Logger.storeRecovery.notice("Manually restored canonical store from \(sidecar.lastPathComponent, privacy: .public)")
    }

    /// The files of a store moved aside for a restore.
    private struct SetAside {
        let base: URL
        /// The suffixes of ``storeSuffixes`` that were moved.
        let suffixes: [String]
    }

    /// Moves the store at `store` and its siblings to `<name>.<reason>-<timestamp>`, all of
    /// them or none: a move that fails puts back the files already moved, and throws
    /// ``RestoreLeftStoreAside`` when that fails too.
    private static func setAsideForRestore(_ store: URL, reason: String, moving: (URL, URL) throws -> Void) throws -> SetAside {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let base = store.deletingLastPathComponent().appendingPathComponent("\(store.lastPathComponent).\(reason)-\(stamp)")
        var moved: [String] = []
        do {
            for suffix in storeSuffixes where fm.fileExists(atPath: store.path + suffix) {
                try moving(URL(fileURLWithPath: store.path + suffix), URL(fileURLWithPath: base.path + suffix))
                moved.append(suffix)
            }
        } catch {
            do {
                try putBack(SetAside(base: base, suffixes: moved), at: store, moving: moving)
            } catch {
                throw RestoreLeftStoreAside(setAside: base, underlying: error)
            }
            throw error
        }
        return SetAside(base: base, suffixes: moved)
    }

    private static func putBack(_ setAside: SetAside, at store: URL, moving: (URL, URL) throws -> Void) throws {
        for suffix in setAside.suffixes {
            try moving(URL(fileURLWithPath: setAside.base.path + suffix), URL(fileURLWithPath: store.path + suffix))
        }
    }

    /// Parse the trailing `-<unix-seconds>` timestamp from a sidecar filename.
    static func sidecarTimestamp(_ fileName: String) -> Date? {
        var tag = fileName
        for suffix in ["-shm", "-wal"] where tag.hasSuffix(suffix) {
            tag = String(tag.dropLast(suffix.count))
        }
        guard let dash = tag.lastIndex(of: "-") else { return nil }
        let stamp = tag[tag.index(after: dash)...]
        guard let seconds = TimeInterval(stamp) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

// MARK: - Launch state

/// Observable launch-time health of the on-disk store. Set by
/// the profile directory when it cannot open a persistent store and has
/// fallen back to a transient in-memory store. The UI watches this to show a
/// reassuring "data temporarily unavailable" alert — the bytes are preserved on
/// disk and a later launch / app version restores them; nothing is deleted.
@MainActor
@Observable
final class StoreLaunchState {
    static let shared = StoreLaunchState()

    /// `true` when the app is running on an in-memory fallback store because the
    /// persistent store could not be opened this launch.
    var storeUnavailable = false

    /// The underlying open-failure description, surfaced only in the diagnostics
    /// report sent to the developer (never shown raw to the user).
    var failureDetail: String?

    /// `true` while the app runs on a stand-in store because the journal is
    /// sealed and the phone is locked (Seal When iPhone Locks). Nothing is
    /// wrong: the journal opens at the next unlock.
    var sealedUntilUnlock = false

    private init() {}
}

// MARK: - Recoverable store descriptor

/// A restorable on-disk sidecar store surfaced in the Data & Storage screen.
struct RecoverableStore: Identifiable {
    let id = UUID()
    let url: URL
    /// Why it was set aside: `corrupt`, `empty-before-recovery`, `predelete`, …
    let reason: String
    /// User-data row count (`-1` if it can't be read).
    let rowCount: Int
    /// When it was set aside, parsed from the filename.
    let timestamp: Date?
    /// On-disk size in bytes (main + `-wal`/`-shm`).
    let bytes: Int64

    /// A deliberate user snapshot (Delete Everything / pre-restore) rather than an
    /// automatic quarantine.
    var isIntentional: Bool {
        StoreRecovery.intentionalReasons.contains(reason)
    }
}
