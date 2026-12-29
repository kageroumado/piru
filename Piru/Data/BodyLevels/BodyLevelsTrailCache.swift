import Foundation

/// The body-load graph's launch cache: the warmed default-range
/// ``BodyLoadTrail`` on disk, so the background warm after launch fills the
/// in-memory cache from a file read off the main actor instead of fetching
/// the whole dose log and resolving every dose on the main actor (~135 ms
/// there, colliding with early frames).
///
/// The key carries the same store identity as the other launch caches (store
/// generation, entry count, newest timestamp) plus the range, the hour
/// bucket the trail was sampled in (decay moves with the clock), and the
/// resolution inputs (colors, custom overlay, database, build).
nonisolated enum BodyLevelsTrailCache {
    nonisolated struct Key: JournalCacheKey, Hashable {
        /// Bumped when the encoded trail changes shape, so a file from an
        /// older build misses instead of half-decoding.
        var format = 2
        let range: String
        let storeGeneration: Int
        let entryCount: Int
        let newestTimestamp: Date?
        let hourBucket: Int
        let colorSignature: Int
        let customSignature: Int
        let databaseSignature: String
        let appBuild: String
        var bodyWeightKg = PKModel.referenceBodyWeightKg
        /// Whose store the trail was built from; generations count per profile.
        var profileID = ProfileScope.currentID
    }

    private static let slot = JournalCacheSlot<Key, BodyLoadTrail>(name: "body-levels")

    static func clear() throws {
        try slot.clear()
    }

    /// The cached trail when it was built from exactly `key`, decoded off the
    /// main actor; `nil` otherwise.
    @concurrent
    static func load(matching key: Key) async -> BodyLoadTrail? {
        slot.load(matching: key, now: .now)
    }

    /// Write `trail` as the cache for `key`, encoding off the main actor.
    static func save(_ trail: BodyLoadTrail, key: Key) {
        slot.save(trail, key: key, builtAt: .now)
    }
}
