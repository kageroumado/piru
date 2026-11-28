import Foundation
import Synchronization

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
    nonisolated struct Key: Codable, Equatable, Sendable {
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
        let appBuild: String
        /// Whose store the rows were derived from; generations count per profile.
        var profileID = ProfileScope.currentID
    }

    nonisolated struct Row: Codable, Sendable {
        let fingerprint: Int
        let derived: JournalModel.EntryDerived
    }

    private nonisolated struct Payload: Codable {
        let key: Key
        let builtAt: Date
        let rows: [String: Row]
    }

    /// The resolution has no clock in it, so a hit only ages out of caution
    /// against inputs the key does not see.
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// The key and build time alone, beside the payload, so a miss is decided
    /// without decoding every row.
    private nonisolated struct Header: Codable {
        let key: Key
        let builtAt: Date
    }

    private static let writeEpoch = Mutex(0)

    static func clear() throws {
        try writeEpoch.withLock { epoch in
            epoch += 1
            for file in [url, headerURL].compactMap(\.self) where FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private static var url: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("journal-derive.cache")
    }

    private static var headerURL: URL? {
        url.map { $0.deletingPathExtension().appendingPathExtension("key") }
    }

    /// The cached rows by entry id when they were built from exactly `key`
    /// within ``maxAge``, decoded off the main actor; `nil` otherwise.
    static func load(matching key: Key, now: Date = .now) async -> [UUID: Row]? {
        guard let url, let headerURL else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> [UUID: Row]? in
            guard let headerData = try? Data(contentsOf: headerURL),
                  let header = try? JSONDecoder().decode(Header.self, from: headerData),
                  header.key == key,
                  now.timeIntervalSince(header.builtAt) < maxAge,
                  let data = try? Data(contentsOf: url),
                  let payload = try? JSONDecoder().decode(Payload.self, from: data),
                  payload.key == key,
                  !payload.rows.isEmpty
            else { return nil }
            var rows: [UUID: Row] = [:]
            rows.reserveCapacity(payload.rows.count)
            for (id, row) in payload.rows {
                if let uuid = UUID(uuidString: id) { rows[uuid] = row }
            }
            return rows
        }.value
    }

    /// Write `rows` as the cache for `key`, encoding off the main actor.
    static func save(_ rows: [UUID: Row], key: Key, now: Date = .now) {
        guard let url, let headerURL, !rows.isEmpty else { return }
        var keyed: [String: Row] = [:]
        keyed.reserveCapacity(rows.count)
        for (id, row) in rows {
            keyed[id.uuidString] = row
        }
        let payload = Payload(key: key, builtAt: now, rows: keyed)
        let epoch = writeEpoch.withLock { $0 }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(payload),
                  let headerData = try? JSONEncoder().encode(Header(key: key, builtAt: now)) else { return }
            writeEpoch.withLock { current in
                guard current == epoch,
                      key.profileID == ProfileScope.currentID,
                      key.storeGeneration == DoseLogService.storeGeneration else { return }
                try? data.write(to: url, options: .atomic)
                try? headerData.write(to: headerURL, options: .atomic)
            }
        }
    }
}
