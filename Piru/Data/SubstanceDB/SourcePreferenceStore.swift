import Foundation
import GRDB
import os

/// The user's source-priority table: the writable `piru-user-prefs.sqlite` and the bundled
/// `sources` defaults it is seeded and reset from.
///
/// ``SubstanceStore`` owns one and reloads its resolved caches after every write that succeeds;
/// each mutating method answers whether it wrote, so a failed write leaves the caches warm.
final class SourcePreferenceStore {
    /// Source priorities, profile and overrides. WAL mode, observing
    /// ``DatabaseSuspension``: reads keep working while the app is suspended in
    /// the background; writes are user-driven and foreground-only.
    private let userPrefsDB: DatabaseQueue
    /// The bundled substances connection, read for the `sources` table's defaults.
    private let substancesDB: DatabaseQueue

    /// Bump this (and it re-applies bundled default source priority to every
    /// install on next launch) whenever the default `SOURCES` order changes.
    private static let currentSourceOrderMigration = 3

    /// Opens the prefs file at `url` (see ``open(at:configuration:)``) beside the bundled connection
    /// its defaults come from.
    init(userPrefsDBURL url: URL, substancesDB: DatabaseQueue) {
        var configuration = Configuration()
        configuration.label = "piru-user-prefs"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &configuration)
        #endif
        configuration.journalMode = .wal
        configuration.observesSuspensionNotifications = true
        userPrefsDB = Self.open(at: url, configuration: configuration)
        self.substancesDB = substancesDB
    }

    #if DEBUG
        /// Close the user-prefs connection so a test can delete its temp directory
        /// without unlinking a file SQLite still holds open (`BUG IN CLIENT OF
        /// libsqlite3.dylib: vnode unlinked while in use`). Unusable afterwards —
        /// teardown only, last.
        func close() {
            try? userPrefsDB.close()
        }

        /// The prefs store's `PRAGMA journal_mode`, for the test that pins WAL.
        func journalMode() -> String? {
            try? userPrefsDB.read { db in try String.fetchOne(db, sql: "PRAGMA journal_mode") }
        }
    #endif

    /// Open the writable user-prefs DB, recovering from on-disk corruption. The
    /// prefs DB holds only source priorities / profile / overrides — all
    /// re-seedable from bundled defaults — so a corrupt file or a bad leftover
    /// `-wal`/`-shm` (commonly left when the app is killed mid-write) is deleted
    /// and recreated rather than crashing the app at launch.
    ///
    /// Only *corruption* (`SQLITE_NOTADB`, `SQLITE_CORRUPT`) earns the delete.
    /// The other reason an otherwise healthy sandbox refuses the open is Data
    /// Protection: when the app is launched into the background while the
    /// device is still locked (widget timeline refresh, background task), files
    /// with complete protection are unreadable and the open throws `EPERM`.
    /// That is transient — a plain foreground launch would have succeeded — so
    /// deleting the user's priorities over it would be data loss, and crashing
    /// would be a launch-time crash on every locked-device wake. Such an open
    /// falls through to an in-memory queue: prefs are non-persisted for that
    /// session (bundled-default source priorities) but the app runs, and the
    /// next disk open sees the untouched file.
    private static func open(at url: URL, configuration: Configuration) -> DatabaseQueue {
        var memoryConfiguration = configuration
        memoryConfiguration.journalMode = .default
        do {
            return try DatabaseQueue(path: url.path, configuration: configuration)
        } catch let error as DatabaseError where error.indicatesCorruption {
            Logger.substanceStore.error("user-prefs DB corrupt at \(url.path, privacy: .public) (\(error.description, privacy: .public)); recreating from bundled defaults")
            let fm = FileManager.default
            let siblings = [url, URL(fileURLWithPath: url.path + "-wal"), URL(fileURLWithPath: url.path + "-shm")]
            for sibling in siblings where fm.fileExists(atPath: sibling.path) {
                try? fm.removeItem(at: sibling)
            }
            do {
                return try DatabaseQueue(path: url.path, configuration: configuration)
            } catch {
                Logger.substanceStore.error("user-prefs DB unrecreatable at \(url.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); falling back to an in-memory prefs store")
                return openInMemory(configuration: memoryConfiguration, after: error)
            }
        } catch {
            Logger.substanceStore.error("user-prefs DB unopenable at \(url.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); keeping the file and using an in-memory prefs store this session")
            return openInMemory(configuration: memoryConfiguration, after: error)
        }
    }

    private static func openInMemory(configuration: Configuration, after error: any Error) -> DatabaseQueue {
        if let memory = try? DatabaseQueue(named: nil, configuration: configuration) {
            return memory
        }
        fatalError("Failed to open even an in-memory user-prefs DB: \(error)")
    }

    // MARK: - Schema + seed

    /// Creates the schema, seeds `source_preferences` from the bundled defaults when empty,
    /// reconciles it against the bundled source list, and applies the one-time order migration.
    func seedIfNeeded() {
        do {
            try userPrefsDB.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS source_preferences (
                        source_slug TEXT PRIMARY KEY,
                        priority    INTEGER NOT NULL,
                        enabled     INTEGER NOT NULL DEFAULT 1
                    );
                    CREATE TABLE IF NOT EXISTS field_overrides (
                        id              INTEGER PRIMARY KEY,
                        substance_name  TEXT NOT NULL,
                        field_path      TEXT NOT NULL,
                        override_value  TEXT NOT NULL,
                        note            TEXT,
                        created_at      TEXT NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS idx_overrides_substance ON field_overrides(substance_name);
                """)
            }

            // Seed source_preferences from bundled defaults if empty.
            let needsSeed = try userPrefsDB.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM source_preferences") ?? 0
            } == 0

            if needsSeed {
                let defaults = try substancesDB.read { db in
                    try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources ORDER BY default_priority")
                }
                try userPrefsDB.write { db in
                    for row in defaults {
                        try db.execute(
                            sql: "INSERT INTO source_preferences(source_slug, priority, enabled) VALUES (?, ?, ?)",
                            arguments: [row["slug"] as String, row["default_priority"] as Int, row["default_enabled"] as Int],
                        )
                    }
                }
                Logger.substanceStore.info("Seeded source_preferences with \(defaults.count) defaults")
            }

            // Reconcile: a bundled-DB upgrade can introduce new sources (e.g.
            // pyrls/medtap/nps-datahub) or retire old ones. Insert any missing
            // slugs at their bundled default priority/enabled and remove slugs
            // no longer present in the bundled DB so retired rows do not linger.
            let bundledSources = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources ORDER BY default_priority")
            }
            let bundledSlugs = Set(bundledSources.map { $0["slug"] as String })
            try userPrefsDB.write { db in
                let known = try String.fetchAll(db, sql: "SELECT source_slug FROM source_preferences")
                let knownSet = Set(known)
                for row in bundledSources where !knownSet.contains(row["slug"] as String) {
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO source_preferences(source_slug, priority, enabled) VALUES (?, ?, ?)",
                        arguments: [row["slug"] as String, row["default_priority"] as Int, row["default_enabled"] as Int],
                    )
                }
                for stale in known where !bundledSlugs.contains(stale) {
                    try db.execute(
                        sql: "DELETE FROM source_preferences WHERE source_slug = ?",
                        arguments: [stale],
                    )
                }
            }

            // One-time source-order migration. Source priority was never surfaced
            // prominently, so existing installs carry whatever order they first
            // seeded — often stale after the bundled defaults were reprioritized
            // (e.g. drug.community promoted above PsychonautWiki, which left
            // methamphetamine's dose resolving from the wrong source). Re-apply the
            // bundled default order + enabled once per migration version, so
            // everyone lands on the current recommendation without resetting by
            // hand. Bump `currentSourceOrderMigration` whenever the default order
            // changes and you want it re-applied to existing installs.
            if Defaults[.sourceOrderMigrationVersion] < Self.currentSourceOrderMigration {
                try userPrefsDB.write { db in
                    for row in bundledSources {
                        try db.execute(
                            sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                            arguments: [row["default_priority"] as Int, row["default_enabled"] as Int, row["slug"] as String],
                        )
                    }
                }
                Defaults[.sourceOrderMigrationVersion] = Self.currentSourceOrderMigration
                Logger.substanceStore.info("Applied source-order migration v\(Self.currentSourceOrderMigration)")
            }
        } catch {
            Logger.substanceStore.error("Failed to seed user prefs: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Reads

    /// The enabled source slugs, highest priority first; empty when the table can't be read.
    func enabledOrder() -> [String] {
        do {
            return try userPrefsDB.read { db in
                try String.fetchAll(db, sql: "SELECT source_slug FROM source_preferences WHERE enabled = 1 ORDER BY priority ASC")
            }
        } catch {
            Logger.substanceStore.error("Failed to read source priority: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The table as stored, for a backup.
    func preferences() -> [SubstanceStore.SourcePreference] {
        do {
            return try userPrefsDB.read { db in
                try Row.fetchAll(db, sql: "SELECT source_slug, priority, enabled FROM source_preferences ORDER BY priority ASC")
                    .map { SubstanceStore.SourcePreference(slug: $0["source_slug"], priority: $0["priority"], enabled: ($0["enabled"] as Int) == 1) }
            }
        } catch {
            Logger.substanceStore.error("Failed to read source preferences: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Whether every source still sits at its bundled default priority and enabled state.
    func areDefault() -> Bool {
        do {
            let defaults = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources")
            }
            let current = Dictionary(preferences().map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
            return defaults.allSatisfy { row in
                guard let pref = current[row["slug"] as String] else { return true }
                return pref.priority == row["default_priority"] as Int && pref.enabled == ((row["default_enabled"] as Int) == 1)
            }
        } catch {
            Logger.substanceStore.error("Failed to compare source preferences: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Every bundled source annotated with the user's priority and enabled state, by priority.
    func states() -> [SubstanceStore.SourceState] {
        do {
            return try substancesDB.read { db -> [SubstanceStore.SourceState] in
                let rows = try Row.fetchAll(db, sql: "SELECT slug, display_name, description FROM sources")
                let prefs = try userPrefsDB.read { p in
                    try Row.fetchAll(p, sql: "SELECT source_slug, priority, enabled FROM source_preferences")
                }
                let prefBySlug = Dictionary(uniqueKeysWithValues: prefs.map { ($0["source_slug"] as String, ($0["priority"] as Int, ($0["enabled"] as Int) == 1)) })
                return rows.map { row in
                    let slug: String = row["slug"]
                    let (priority, enabled) = prefBySlug[slug] ?? (Int.max, true)
                    let name = AppSources.slugToName[slug] ?? (row["display_name"] as String)
                    return SubstanceStore.SourceState(slug: slug, displayName: name, description: row["description"], priority: priority, enabled: enabled)
                }.sorted { $0.priority < $1.priority }
            }
        } catch {
            Logger.substanceStore.error("Failed to read source states: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: - Writes

    /// Ranks `orderedSlugs` 1…n. Answers whether the write landed.
    func setPriority(orderedSlugs: [String]) -> Bool {
        do {
            try userPrefsDB.write { db in
                for (idx, slug) in orderedSlugs.enumerated() {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ? WHERE source_slug = ?",
                        arguments: [idx + 1, slug],
                    )
                }
            }
            return true
        } catch {
            Logger.substanceStore.error("Failed to update source priority: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Puts every source back at its bundled default priority and enabled state. Answers whether
    /// the write landed.
    func resetToDefaults() -> Bool {
        do {
            let defaults = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources")
            }
            try userPrefsDB.write { db in
                for row in defaults {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                        arguments: [row["default_priority"] as Int, row["default_enabled"] as Int, row["slug"] as String],
                    )
                }
            }
            return true
        } catch {
            Logger.substanceStore.error("Failed to reset source priority: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Writes a backed-up table over this one, skipping slugs this bundle does not know. Answers
    /// whether it wrote: `false` both for a table that changes nothing and for a failed write.
    func restore(_ preferences: [SubstanceStore.SourcePreference]) -> Bool {
        let current = Set(self.preferences())
        let known = Set(current.map(\.slug))
        guard preferences.contains(where: { known.contains($0.slug) && !current.contains($0) }) else { return false }
        do {
            try userPrefsDB.write { db in
                for pref in preferences {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                        arguments: [pref.priority, pref.enabled ? 1 : 0, pref.slug],
                    )
                }
            }
            return true
        } catch {
            Logger.substanceStore.error("Failed to restore source preferences: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Enables or disables one source. Answers whether the write landed.
    func setEnabled(_ slug: String, enabled: Bool) -> Bool {
        do {
            try userPrefsDB.write { db in
                try db.execute(
                    sql: "UPDATE source_preferences SET enabled = ? WHERE source_slug = ?",
                    arguments: [enabled ? 1 : 0, slug],
                )
            }
            return true
        } catch {
            Logger.substanceStore.error("Failed to toggle source enabled state: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

extension SubstanceStore {
    /// One row of the user's source-priority table.
    nonisolated struct SourcePreference: Hashable, Sendable {
        let slug: String
        let priority: Int
        let enabled: Bool
    }

    /// All known sources (from the bundled DB) annotated with the user's
    /// current priority + enabled state. Settings UI uses this to render the
    /// reorderable list.
    struct SourceState: Identifiable, Hashable {
        let slug: String
        let displayName: String
        let description: String?
        let priority: Int
        let enabled: Bool
        var id: String {
            slug
        }
    }

    /// The sources shown in the user-facing priority screen — the ones that
    /// actually compete for the fields on a substance card (dose, duration,
    /// effects, category, mechanism). Identifier-only and niche sources (PubChem,
    /// Wikidata, NPS Data Hub, PDSP, DEA, pyrls, MedTAP, FreeOD Wiki — the last
    /// floats up on its own in Chinese) still resolve at their bundled priority
    /// but aren't user-reorderable: they rarely or never win a displayed field,
    /// so surfacing them only adds noise.
    nonisolated static let reorderableSourceSlugs: Set<String> = [
        "piru-curated", "peer-review-primary", "dosewiki", "drug.community",
        "psychonautwiki", "dailymed",
    ]

    /// ``sourceStates()`` limited to the reorderable primary sources, in the
    /// user's current priority order.
    func primarySourceStates() -> [SourceState] {
        sourceStates().filter { Self.reorderableSourceSlugs.contains($0.slug) }
    }

    /// Reorder just the primary sources; every other (hidden) source keeps its
    /// current relative order, slotted beneath the primaries. Keeps the priority
    /// space consistent without exposing the niche sources.
    func setPrimarySourcePriority(orderedPrimarySlugs: [String]) {
        let primary = Set(orderedPrimarySlugs)
        let others = sourceStates().map(\.slug).filter { !primary.contains($0) }
        setSourcePriority(orderedSlugs: orderedPrimarySlugs + others)
    }
}
