import Foundation
import SwiftData
import Testing
@testable import Piru

/// @MainActor so this suite's many SwiftData `ModelContainer` builds happen on the main actor, serial
/// with the app's other container suites (Inventory, DataExportImport, …, all @MainActor). SwiftData's
/// model/entity registration is process-global; creating containers on the parallel test pool *while*
/// a main-actor suite fetches races it (a fetch transiently can't locate an entity, e.g. InventoryItem,
/// and crashes). Main-actor-isolating every container suite serializes those builds. (The app's stores
/// are main-actor anyway.)
@Suite("StoreRecovery")
@MainActor
struct StoreRecoveryTests {
    /// A fresh temp directory + store URL per test.
    private func tmpStoreURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-storetest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("default.store")
    }

    /// Seeds a store holding `n` dose entries at `url`.
    private func seedStore(at url: URL, entries n: Int) throws {
        try seedStore(at: url) { ctx in
            for i in 0 ..< n {
                ctx.insert(DoseEntry(substance: "Caffeine", amount: Double(50 + i)))
            }
        }
    }

    @Test
    func `A plain-Schema store reopens cleanly with no migration plan, data intact`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 3)

        // Reopen the bare current schema with no plan, exactly as the app's
        // makeContainer does. A previously-stored file must open cleanly.
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let ctx = ModelContext(container)
        #expect(try ctx.fetchCount(FetchDescriptor<DoseEntry>()) == 3)
    }

    @Test
    func `A store holding only sessions and presets is not empty`() throws {
        let url = tmpStoreURL()
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            ctx.insert(Session(startDate: .now, note: "synthetic"))
            ctx.insert(CustomDrinkPreset(name: "Test", strengthABV: 5))
            try ctx.save()
        }
        #expect(StoreRecovery.userDataCount(at: url) == 2)
        #expect(StoreRecovery.launchUserDataCount(at: url) == 2)
    }

    @Test
    func `userDataCount reflects rows; 0 for an absent store`() throws {
        let url = tmpStoreURL()
        #expect(StoreRecovery.userDataCount(at: url) == 0) // nothing there yet
        try seedStore(at: url, entries: 4)
        #expect(StoreRecovery.userDataCount(at: url) == 4)
    }

    /// Seeds a store holding only `rows` at `url`, which no connection holds open afterwards: the
    /// rows are saved in a store of their own elsewhere, whose connection SwiftData may keep open
    /// past the container, and `url` is SQLite's backup of it. A test that moves or renames the
    /// files at `url` never races the seeding connection.
    private func seedStore(at url: URL, rows: (ModelContext) -> Void) throws {
        let seedFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-storeseed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: seedFolder, withIntermediateDirectories: true)
        let seed = seedFolder.appendingPathComponent("seed.store")
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(url: seed, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            rows(ctx)
            try ctx.save()
        }
        try StoreRecovery.backUpDatabase(at: seed, to: url)
    }

    @Test
    func `A store holding only a session counts as data-bearing`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url) { $0.insert(Session(startDate: .now)) }
        #expect(StoreRecovery.userDataCount(at: url) == 1)
        #expect(StoreRecovery.launchUserDataCount(at: url) == 1)
    }

    @Test
    func `A store holding only inventory, a custom substance and a lab value counts every row`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url) { ctx in
            ctx.insert(InventoryItem(substance: "Caffeine", baselineQuantity: 20))
            ctx.insert(CustomSubstanceRecord(name: "Homebrew"))
            ctx.insert(LabMeasurement())
        }
        #expect(StoreRecovery.userDataCount(at: url) == 3)
        #expect(StoreRecovery.launchUserDataCount(at: url) == 3)
    }

    @Test
    func `Rows the app writes on its own leave a store empty`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url) { ctx in
            ctx.insert(NotificationPreferences())
            ctx.insert(ToleranceState(target: "gaba-a"))
        }
        #expect(StoreRecovery.userDataCount(at: url) == 0)
        #expect(StoreRecovery.launchUserDataCount(at: url) == 0)
    }

    @Test
    func `Every schema model counts except the derived ones`() {
        let counted = Set(StoreRecovery.userDataModels.map { String(describing: $0) })
        let derived = Set(StoreRecovery.derivedModels.map { String(describing: $0) })
        let schema = Set(PiruSchema.models.map { String(describing: $0) })
        #expect(counted.union(derived) == schema)
        #expect(counted.isDisjoint(with: derived))
        #expect(derived == ["ToleranceState", "NotificationPreferences"])
    }

    @Test
    func `The row-count probe opens the store read-only`() {
        let url = tmpStoreURL()
        #expect(StoreRecovery.probeConfiguration(at: url).allowsSave == false)
    }

    @Test
    func `Counting a store with an uncheckpointed WAL writes nothing to it`() throws {
        // Copy a store while its container still holds it open, so the copy
        // carries WAL frames a read-write open would checkpoint on close.
        let source = tmpStoreURL()
        let url = tmpStoreURL()
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(url: source, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            for i in 0 ..< 3 {
                ctx.insert(DoseEntry(substance: "Caffeine", amount: Double(50 + i)))
            }
            try ctx.save()
            try FileManager.default.copyItem(at: source, to: url)
            try FileManager.default.copyItem(atPath: source.path + "-wal", toPath: url.path + "-wal")
        }
        let footprint = { () -> [String] in
            [url.path, url.path + "-wal"].map { path in
                let attributes = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
                return "\(attributes[.size] ?? 0)|\(attributes[.modificationDate] ?? "missing")"
            }
        }
        let before = footprint()
        #expect(StoreRecovery.userDataCount(at: url) == 3)
        #expect(footprint() == before)
    }

    @Test
    func `copyStore restores data into an empty location, source intact`() throws {
        let source = tmpStoreURL()
        let dest = tmpStoreURL()
        try seedStore(at: source, entries: 5)

        try StoreRecovery.copyStore(from: source, to: dest)

        #expect(StoreRecovery.userDataCount(at: dest) == 5) // recovered
        #expect(StoreRecovery.userDataCount(at: source) == 5) // source untouched (copy, not move)
    }

    @Test
    func `backUpStore moves the store aside — never deletes`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 2)
        #expect(FileManager.default.fileExists(atPath: url.path))

        StoreRecovery.backUpStore(at: url, reason: "test")

        // Original slot freed (moved), and a data-bearing sidecar exists.
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let dir = url.deletingLastPathComponent()
        let sidecars = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
            .filter { $0.hasPrefix("default.store.test-") && !$0.hasSuffix("-shm") && !$0.hasSuffix("-wal") } ?? []
        #expect(sidecars.count == 1)
        let recovered = dir.appendingPathComponent(sidecars[0])
        #expect(StoreRecovery.userDataCount(at: recovered) == 2)
    }

    @Test
    func `The copy before a merge leaves the store in place and lists as a deliberate copy`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 3)

        try StoreRecovery.setAside(reason: StoreRecovery.mergeReason, at: url)

        #expect(StoreRecovery.userDataCount(at: url) == 3)
        let dir = url.deletingLastPathComponent()
        let copies = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("default.store.premerge-") && !$0.hasSuffix("-shm") && !$0.hasSuffix("-wal") }
        #expect(copies.count == 1)
        #expect(StoreRecovery.userDataCount(at: dir.appendingPathComponent(copies[0])) == 3)
        #expect(StoreRecovery.sidecarReason(copies[0]) == StoreRecovery.mergeReason)
        #expect(StoreRecovery.intentionalReasons.contains(StoreRecovery.mergeReason))
    }

    @Test
    func `The copy before a merge holds what the open store saved, its WAL included`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 1)
        let container = try ModelContainer(
            for: Schema(PiruSchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        context.insert(DoseEntry(substance: "Caffeine", amount: 80))
        try context.save()

        let copy = try withExtendedLifetime(container) {
            try StoreRecovery.setAside(reason: StoreRecovery.mergeReason, at: url)
        }

        #expect(StoreRecovery.userDataCount(at: copy) == 2)
    }

    @Test
    func `Undoing a merge puts the copy back and keeps the merged journal as a saved copy`() throws {
        let url = tmpStoreURL()
        let dir = url.deletingLastPathComponent()
        try seedStore(at: url, entries: 3)
        let copy = try StoreRecovery.setAside(reason: StoreRecovery.mergeReason, at: url)
        #expect(StoreRecovery.sidecarReason(copy.lastPathComponent) == StoreRecovery.mergeReason)
        // The merge and what was logged since: five entries where there were three.
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
            )
            let context = ModelContext(container)
            context.insert(DoseEntry(substance: "Ketamine", amount: 10))
            context.insert(DoseEntry(substance: "Ketamine", amount: 20))
            try context.save()
        }

        try StoreRecovery.restore(from: copy, to: url, settingAsideAs: StoreRecovery.mergeUndoReason)

        #expect(StoreRecovery.userDataCount(at: url) == 3)
        let merged = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { StoreRecovery.sidecarReason($0) == StoreRecovery.mergeUndoReason && !$0.hasSuffix("-shm") && !$0.hasSuffix("-wal") }
        #expect(merged.count == 1)
        #expect(StoreRecovery.userDataCount(at: dir.appendingPathComponent(merged[0])) == 5)
        #expect(StoreRecovery.intentionalReasons.contains(StoreRecovery.mergeUndoReason))
        // The copy from before the merge stays where it was.
        #expect(StoreRecovery.userDataCount(at: copy) == 3)
    }

    @Test
    func `A restore from a copy that is gone leaves the store in place`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 2)
        let gone = url.deletingLastPathComponent().appendingPathComponent("default.store.premerge-1")
        #expect(throws: (any Error).self) {
            try StoreRecovery.restore(from: gone, to: url, settingAsideAs: StoreRecovery.mergeUndoReason)
        }
        #expect(StoreRecovery.userDataCount(at: url) == 2)
    }

    @Test
    func `A copy before a merge that cannot be made throws and leaves nothing behind`() throws {
        let missing = tmpStoreURL()
        #expect(throws: (any Error).self) { try StoreRecovery.setAside(reason: StoreRecovery.mergeReason, at: missing) }
        let left = try FileManager.default.contentsOfDirectory(atPath: missing.deletingLastPathComponent().path)
        #expect(left.isEmpty)
    }

    // MARK: - Intermediate-schema regression (the data-loss root cause)

    /// A subset of the current models (`DoseEntry`, colors, daily, favorites,
    /// `Session`) but *not* every entity — an "intermediate" shape that doesn't
    /// match the full current schema. This is the shape a dev / pre-release build
    /// leaves on disk, and the one that triggered the quarantine.
    private var intermediateModels: [any PersistentModel.Type] {
        [DoseEntry.self, SubstanceColor.self, DailyDoseItem.self, FavoriteSubstance.self, Session.self]
    }

    private func seedIntermediateStore(at url: URL, entries n: Int) throws {
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(intermediateModels),
                configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            for i in 0 ..< n {
                ctx.insert(DoseEntry(substance: "Caffeine", amount: Double(50 + i)))
            }
            try ctx.save()
        }
    }

    @Test
    func `Automatic lightweight migration absorbs an intermediate-schema store, preserving data`() throws {
        let url = tmpStoreURL()
        try seedIntermediateStore(at: url, entries: 5)
        // The makeContainer path: open the bare current schema with no plan.
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let ctx = ModelContext(container)
        #expect(try ctx.fetchCount(FetchDescriptor<DoseEntry>()) == 5)
    }

    @Test
    func `userDataCount reads an intermediate-schema store instead of reporting it unreadable`() throws {
        let url = tmpStoreURL()
        try seedIntermediateStore(at: url, entries: 4)
        // Must be the exact count (via the migrating-copy fallback), never -1 — a
        // -1 would let recovery write the data off as corrupt.
        #expect(StoreRecovery.userDataCount(at: url) == 4)
    }

    // MARK: - Intent-aware recovery

    @Test
    func `richestRecoverableStore prefers a corrupt quarantine over an intentional snapshot`() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-intent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let canonical = dir.appendingPathComponent("default.store")

        // An intentional pre-delete snapshot (more rows) and a corrupt quarantine.
        try seedStore(at: dir.appendingPathComponent("default.store.predelete-1000"), entries: 9)
        try seedStore(at: dir.appendingPathComponent("default.store.corrupt-2000"), entries: 2)

        let best = StoreRecovery.richestRecoverableStore(excluding: canonical)
        // The predelete snapshot is excluded despite having more rows; only the
        // unintended quarantine is auto-recoverable.
        #expect(best?.url.lastPathComponent == "default.store.corrupt-2000")
        #expect(best?.count == 2)
    }

    @Test
    func `recoveryCandidates can include intentional snapshots for manual restore`() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-intent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let canonical = dir.appendingPathComponent("default.store")
        try seedStore(at: dir.appendingPathComponent("default.store.predelete-1000"), entries: 9)

        let auto = StoreRecovery.recoveryCandidates(excluding: canonical, includeIntentional: false)
        let manual = StoreRecovery.recoveryCandidates(excluding: canonical, includeIntentional: true)
        #expect(!auto.contains { $0.lastPathComponent == "default.store.predelete-1000" })
        #expect(manual.contains { $0.lastPathComponent == "default.store.predelete-1000" })
    }

    @Test
    func `sidecarReason and sidecarTimestamp parse the filename`() {
        #expect(StoreRecovery.sidecarReason("default.store.corrupt-1780683124") == "corrupt")
        #expect(StoreRecovery.sidecarReason("default.store.empty-before-recovery-12-wal") == "empty-before-recovery")
        #expect(StoreRecovery.sidecarReason("default.store") == nil)
        #expect(
            StoreRecovery.sidecarTimestamp("default.store.corrupt-1780683124")
                == Date(timeIntervalSince1970: 1_780_683_124),
        )
        #expect(StoreRecovery.sidecarTimestamp("default.store") == nil)
    }

    // MARK: - openContainer

    @Test
    func `openContainer opens a healthy store on disk with its data`() throws {
        let url = tmpStoreURL()
        try seedStore(at: url, entries: 3)
        let opened = StoreRecovery.openContainer(at: url)
        #expect(!opened.isInMemoryFallback)
        #expect(opened.failureDetail == nil)
        #expect(try ModelContext(opened.container).fetchCount(FetchDescriptor<DoseEntry>()) == 3)
    }

    @Test
    func `openContainer creates the store on a fresh install`() throws {
        let url = tmpStoreURL()
        let opened = StoreRecovery.openContainer(at: url)
        #expect(!opened.isInMemoryFallback)
        let context = ModelContext(opened.container)
        context.insert(DoseEntry(substance: "Caffeine", amount: 100))
        try context.save()
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test
    func `openContainer runs a corrupt store in memory and leaves its bytes untouched`() throws {
        let url = tmpStoreURL()
        let garbage = Data(repeating: 0x00, count: 4_096)
        try garbage.write(to: url)

        let opened = StoreRecovery.openContainer(at: url)

        #expect(opened.isInMemoryFallback)
        #expect(opened.failureDetail?.isEmpty == false)
        // The fallback store is usable, and what it holds never reaches the file.
        let context = ModelContext(opened.container)
        context.insert(DoseEntry(substance: "Caffeine", amount: 100))
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
        #expect(try Data(contentsOf: url) == garbage)
    }

    @Test
    func `userDataCount never writes the store it counts`() throws {
        // Copy a live store's files while its writer is open, so the copy's
        // -wal holds frames no close has checkpointed. A read-write probe
        // checkpoints them into the store file when it lets go.
        let url = tmpStoreURL()
        let source = url.deletingLastPathComponent().appendingPathComponent("source.store")
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(url: source, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            for i in 0 ..< 3 {
                ctx.insert(DoseEntry(substance: "Caffeine", amount: Double(50 + i)))
            }
            try ctx.save()
            try FileManager.default.copyItem(at: source, to: url)
            try FileManager.default.copyItem(atPath: source.path + "-wal", toPath: url.path + "-wal")
        }
        let footprint = { () -> [String] in
            [url.path, url.path + "-wal"].map { path in
                let attributes = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
                return "\(attributes[.size] ?? 0)|\(attributes[.modificationDate] ?? "missing")"
            }
        }
        let before = footprint()
        // The pool lets the probe's container close, and checkpoint if it
        // could, before the footprint is read again.
        let count = autoreleasepool { StoreRecovery.userDataCount(at: url) }
        #expect(count == 3)
        #expect(footprint() == before)
    }
}

// MARK: - Legacy (pre-`id`, pre-`saltForm`) on-disk shape

/// A test-only namespace holding a `@Model` copy of `DoseEntry` in the shape
/// shipped *before* the stable-`id` and `saltForm` additions — the exact columns
/// a long-lived store on a user's device still has at launch: no `id`, no
/// `saltForm`.
///
/// The nested class is named `DoseEntry` (not `_LegacyDoseEntry`) on purpose:
/// SwiftData derives the persisted **entity name from the simple class name**,
/// ignoring the enclosing type. So `_LegacyDoseEntry.DoseEntry` registers as the
/// entity `"DoseEntry"` — the *same* entity the live ``Piru/DoseEntry`` maps to —
/// and automatic lightweight migration sees the reopened store as the same
/// entity with `id`/`saltForm` *added*, rather than two unrelated entities (which
/// would drop the legacy rows). A distinct simple name would silently lose the
/// data the test means to preserve. No `@Attribute(originalName:)` is needed:
/// every surviving column name already matches the live model.
///
/// The `session` relationship is omitted: the live `Session` declares its
/// inverse on `\DoseEntry.session`, so seeding this legacy entity *together*
/// with the live `Session` in one schema would pull the live (id-bearing)
/// `DoseEntry` into the graph and collide on the "DoseEntry" entity name. The
/// legacy seed schema therefore excludes `Session`; the live model's optional
/// `session` is simply absent on disk and added by the lightweight migration.
enum _LegacyDoseEntry {
    @Model
    final class DoseEntry {
        var substance: String
        var amount: Double
        var unit: String
        var route: RouteOfAdministration
        var timestamp: Date
        var notes: String?
        var tagsRaw: String?
        var isBackgroundMed: Bool = false
        var locationName: String?
        var latitude: Double?
        var longitude: Double?

        init(
            substance: String,
            amount: Double,
            unit: String = "mg",
            route: RouteOfAdministration = .oral,
            timestamp: Date = .now,
        ) {
            self.substance = substance
            self.amount = amount
            self.unit = unit
            self.route = route
            self.timestamp = timestamp
        }
    }
}

// MARK: - Plan-less migration of a legacy (pre-`id`/`saltForm`) store

/// The store opens via **automatic lightweight migration** with no explicit
/// `SchemaMigrationPlan`. These tests seed an OLD-shape store via the test-local
/// ``_LegacyDoseEntry`` (no `id`, no `saltForm`), reopen that SAME url with the
/// current ``PiruSchema/models`` schema, and assert the upgrade preserves
/// every row + field, the post-open backfill uniquifies the shared `id` a
/// lightweight migration fills in, and `saltForm` lands `nil`.
///
/// `@MainActor` is required, not stylistic: ``StoreRecovery/backfillDuplicateEntryIDs(container:)``
/// is `@MainActor` and mutates the model on the main context.
///
/// Disabled: seeding the legacy shape needs ``_LegacyDoseEntry/DoseEntry``, a second class
/// registering the **same `"DoseEntry"` entity name** as the live model, which corrupts CoreData's
/// *process-global* entity registry and crashes unrelated SwiftData fetches in parallel tests
/// (`InventoryItem could not be located`). Remove this suite together with
/// ``StoreRecovery/backfillDuplicateEntryIDs(container:)`` once no pre-`id` install remains.
@Suite("Legacy-store lightweight migration", .disabled("Legacy pre-id migration path slated for removal (pre-v2.2-b21); its conflicting _LegacyDoseEntry entity corrupts the shared SwiftData model cache under the parallel runner."))
@MainActor
struct LegacyStoreMigrationTests {
    private func tmpStoreURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-legacytest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("default.store")
    }

    /// Seed a store at `url` in the legacy pre-`id`/pre-`saltForm` shape: a schema
    /// whose "DoseEntry" entity is the pre-`id` ``_LegacyDoseEntry/DoseEntry``,
    /// alongside the siblings unchanged since then. `Session` is excluded (its
    /// inverse references the live `DoseEntry`, which would collide on the entity
    /// name with the legacy copy).
    private func seedLegacyStore(at url: URL, entries n: Int) throws {
        let legacySchema = Schema([
            _LegacyDoseEntry.DoseEntry.self,
            SubstanceColor.self,
            DailyDoseItem.self,
            FavoriteSubstance.self,
            QuickLogDose.self,
            DoseRoutine.self,
        ])
        let container = try ModelContainer(
            for: legacySchema,
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let ctx = ModelContext(container)
        for i in 0 ..< n {
            ctx.insert(_LegacyDoseEntry.DoseEntry(
                substance: "Caffeine",
                amount: Double(50 + i),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 60),
            ))
        }
        try ctx.save()
    }

    @Test
    func `Legacy store upgrades via lightweight migration with rows + fields preserved, ids uniquified, saltForm nil`() throws {
        let url = tmpStoreURL()
        try seedLegacyStore(at: url, entries: 5)

        // Reopen the SAME url under the current schema with no plan — automatic
        // lightweight migration adds `id` (one shared UUID) and `saltForm` (nil).
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let ctx = container.mainContext

        var entries = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        // Every row survived, fields intact.
        #expect(entries.count == 5)
        #expect(entries.map(\.amount) == [50, 51, 52, 53, 54])
        #expect(entries.allSatisfy { $0.substance == "Caffeine" })
        // The new optional column defaults to nil for every pre-existing row.
        #expect(entries.allSatisfy { $0.saltForm == nil })

        // The post-open backfill uniquifies the shared id the lightweight `id`
        // migration filled into every row.
        StoreRecovery.backfillDuplicateEntryIDs(container: container)
        entries = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(Set(entries.map(\.id)).count == 5)
        // Still nil after the backfill (it touches only id).
        #expect(entries.allSatisfy { $0.saltForm == nil })
    }
}

// MARK: - Plan-less reopen of a current (saltForm-bearing) store (de-risking)

/// De-risk the plan-less primary path: a store written under the **current**
/// schema (including a logged `saltForm`) must reopen cleanly with a plain
/// `Schema(PiruSchema.models)` and no plan, with all rows + the salt intact.
@Suite("Current-store plan-less reopen")
@MainActor
struct CurrentStorePlanlessReopenTests {
    private func tmpStoreURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-reopentest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("default.store")
    }

    @Test
    func `A current store with a logged saltForm reopens plan-less with all rows + salt intact`() throws {
        let url = tmpStoreURL()
        let fixedID = try #require(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"))

        do {
            let container = try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
            )
            let ctx = ModelContext(container)
            let mag = DoseEntry(substance: "Magnesium", amount: 300, unit: "mg", route: .oral, saltForm: "Glycinate")
            mag.id = fixedID
            ctx.insert(mag)
            ctx.insert(DoseEntry(substance: "Caffeine", amount: 80, unit: "mg", route: .oral))
            ctx.insert(DoseEntry(substance: "Melatonin", amount: 3))
            try ctx.save()
        }

        // Reopen with a plain current schema, no plan — proves a plan-less open
        // of a previously-stored file works and preserves saltForm + ids.
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none),
        )
        let ctx = ModelContext(container)
        let entries = try ctx.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 3)
        #expect(entries.first { $0.substance == "Magnesium" }?.saltForm == "Glycinate")
        #expect(entries.first { $0.substance == "Magnesium" }?.id == fixedID)
        #expect(entries.first { $0.substance == "Caffeine" }?.saltForm == nil)
        #expect(Set(entries.map(\.id)).count == 3)
    }
}

// MARK: - Post-open backfill (the lightweight `id` migration outcome)

/// ``StoreRecovery/backfillDuplicateEntryIDs(container:)`` is the sole guarantor
/// of per-row `id` uniqueness now that there's no migration plan: a lightweight
/// migration that adds `id` fills the SAME UUID into every pre-existing row, and
/// the backfill uniquifies them.
@Suite("DoseEntry id backfill")
@MainActor
struct DoseEntryBackfillTests {
    @Test
    func `Backfill uniquifies all-duplicate ids without touching other fields`() throws {
        // Simulate the automatic-lightweight outcome: every pre-existing row
        // carries the SAME UUID.
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let ctx = container.mainContext
        let sharedID = try #require(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"))
        for i in 0 ..< 4 {
            let entry = DoseEntry(
                substance: "Sub\(i)",
                amount: Double(10 + i),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 60),
            )
            entry.id = sharedID
            ctx.insert(entry)
        }
        try ctx.save()

        StoreRecovery.backfillDuplicateEntryIDs(container: container)

        let entries = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(entries.count == 4)
        #expect(Set(entries.map(\.id)).count == 4)
        // The first occurrence keeps the original id (stable references survive).
        #expect(entries.contains { $0.id == sharedID })
        // No other field was touched.
        #expect(entries.map(\.substance) == ["Sub0", "Sub1", "Sub2", "Sub3"])
        #expect(entries.map(\.amount) == [10, 11, 12, 13])

        // Idempotent: a second run changes nothing.
        let idsAfterFirstRun = entries.map(\.id)
        StoreRecovery.backfillDuplicateEntryIDs(container: container)
        let again = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(again.map(\.id) == idsAfterFirstRun)
    }

    @Test
    func `Backfill is a no-op when ids are already unique`() throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let ctx = container.mainContext
        ctx.insert(DoseEntry(substance: "Caffeine", amount: 100))
        ctx.insert(DoseEntry(substance: "Melatonin", amount: 3))
        try ctx.save()
        let before = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.amount)])).map(\.id)

        StoreRecovery.backfillDuplicateEntryIDs(container: container)

        let after = try ctx.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.amount)])).map(\.id)
        #expect(after == before)
    }
}
