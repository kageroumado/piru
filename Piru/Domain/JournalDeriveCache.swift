import Foundation

/// The Journal's launch cache for ``JournalModel/rebuildDerived``: every
/// entry's resolved category, timeline state and marker, on disk, so a launch
/// whose dose log is unchanged since the previous run seeds the derive map
/// from a file read off the main actor instead of re-resolving the whole
/// history through `SubstanceLibrary` (the derive was ~170–290 ms of
/// main-thread work at launch).
///
/// Same validity scheme as ``TimelineStripCache``: the persistent store
/// generation, the entry count and newest timestamp (widget writes cannot
/// bump the generation), plus everything the resolution reads that lives
/// outside the dose log — the color assignments, the body weight that scales
/// dose intensity, the custom-substance overlay (relabels, durations, dose
/// ladders), the substance database file and language, the region that
/// spells the titles (Paracetamol, Acetaminophen), and the app build. Rows are keyed
/// by the entry's `UUID` and carry the deterministic fingerprint the diff
/// engine compares, so an entry edited since the cache was written simply
/// misses and re-resolves.
nonisolated enum JournalDeriveCache {
    nonisolated struct Key: JournalCacheKey {
        /// Bumped when the encoded rows change shape, so a file from an older
        /// build misses instead of half-decoding.
        var format = 2
        let storeGeneration: Int
        let entryCount: Int
        let newestTimestamp: Date?
        let colorSignature: Int
        let weightKg: Double
        let customSignature: Int
        let databaseSignature: String
        let region: String
        /// ``CustomUnitStore/signature``: a dose logged in a custom unit is
        /// measured through it.
        let customUnits: Int
        let appBuild: String
        /// Whose store the rows were derived from; generations count per profile.
        var profileID = ProfileScope.currentID
    }

    nonisolated struct Row: Codable, Sendable {
        let fingerprint: Int
        let derived: JournalModel.EntryDerived
    }

    /// The resolution has no clock in it, so a hit only ages out of caution
    /// against inputs the key does not see.
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// Rows by the entry id's string: `JSONEncoder` writes a dictionary keyed
    /// by `UUID` as a flat array of alternating keys and values.
    private static let slot = JournalCacheSlot<Key, [String: Row]>(name: "journal-derive", maxAge: maxAge)

    static func clear() throws {
        try slot.clear()
    }

    /// The cached rows by entry id when they were built from exactly `key`
    /// within ``maxAge``, decoded off the main actor; `nil` otherwise.
    @concurrent
    static func load(matching key: Key, now: Date = .now) async -> [UUID: Row]? {
        guard let stored = slot.load(matching: key, now: now), !stored.isEmpty else { return nil }
        var rows: [UUID: Row] = [:]
        rows.reserveCapacity(stored.count)
        for (id, row) in stored {
            if let uuid = UUID(uuidString: id) { rows[uuid] = row }
        }
        return rows
    }

    /// Write `rows` as the cache for `key`, encoding off the main actor.
    static func save(_ rows: [UUID: Row], key: Key, now: Date = .now) {
        guard !rows.isEmpty else { return }
        var keyed: [String: Row] = [:]
        keyed.reserveCapacity(rows.count)
        for (id, row) in rows {
            keyed[id.uuidString] = row
        }
        slot.save(keyed, key: key, builtAt: now)
    }
}
