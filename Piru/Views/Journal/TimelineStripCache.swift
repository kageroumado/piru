import Foundation
import SwiftUI

/// The strip's launch cache: the last fully built `[TimelineDayLayout]`, on
/// disk, so a launch whose dose log has not changed since the previous run
/// paints the strip from a file read off the main actor instead of rebuilding
/// it (the build was ~640 ms of main-thread work at launch).
///
/// Validity is the whole key: the persistent store generation
/// (``DoseLogService/storeGeneration``), the entry count and newest timestamp
/// (catches writes from the widget, which cannot bump the generation), the
/// display preferences the slices were laid out for, what the titles and
/// curves were resolved under (``Inputs``), the calendar day (the newest
/// slice's "today"/"Now" geometry), and the app build. A hit is also
/// age-limited, because remaining fractions and phase states decay with the
/// clock; past ``maxAge`` the strip is rebuilt as before.
nonisolated enum TimelineStripCache {
    nonisolated struct Key: JournalCacheKey {
        /// Bumped when the encoded layout changes shape, so a file from an
        /// older build misses instead of half-decoding.
        var format = 10
        let storeGeneration: Int
        let entryCount: Int
        let newestTimestamp: Date?
        let preferences: String
        let inputs: Inputs
        let day: Date
        let appBuild: String
        /// The day and hour labels are text in the app's language and clock.
        var locale = AppLanguageRuntime.locale.identifier
        /// Whose store the strip was built from; generations count per profile.
        var profileID = ProfileScope.currentID
    }

    /// What a slice's titles, curves and dose intensities read beside the
    /// log: the body weight, the substance database (its file, source order,
    /// languages and Library Mode), the region a title is spelled for, the
    /// custom units and the custom-substance overlay. The same set
    /// ``JournalDeriveCache`` keys on.
    nonisolated struct Inputs: Codable, Equatable, Sendable {
        let weightKg: Double
        let databaseSignature: String
        let region: String
        let customUnits: Int
        let customSubstances: Int

        @MainActor
        static var current: Inputs {
            let surroundings = JournalModel.Surroundings.current
            return Inputs(
                weightKg: surroundings.weightKg,
                databaseSignature: surroundings.databaseSignature,
                region: surroundings.region,
                customUnits: surroundings.customUnits,
                customSubstances: LaunchCacheInputs.customSubstanceSignature,
            )
        }
    }

    /// How stale a hit may be. Bubble phase and remaining-fraction readouts
    /// are what age; half an hour keeps them within the resolution the strip
    /// shows them at.
    static let maxAge: TimeInterval = 30 * 60

    static func key(storeGeneration: Int, entryCount: Int, newestTimestamp: Date?, preferences: String, inputs: Inputs, now: Date) -> Key {
        Key(
            storeGeneration: storeGeneration,
            entryCount: entryCount,
            newestTimestamp: newestTimestamp,
            preferences: preferences,
            inputs: inputs,
            // A pinned present keys by its exact time: a strip built for one
            // stubbed "now" is wrong for any other. The journal day's start
            // instant also changes with the Day Starts At hour.
            day: DebugClock.override ?? Calendar.current.sessionDayStart(for: now),
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
        )
    }

    /// A miss is decided from the slot's header, a few hundred bytes, without
    /// decoding the strip (12 MB for a multi-year log).
    private static let slot = JournalCacheSlot<Key, [TimelineDayLayout]>(name: "timeline-strip", maxAge: maxAge)

    static func clear() throws {
        try slot.clear()
    }

    /// The cached layouts when they were built from exactly `key` within
    /// ``maxAge``, decoded off the main actor; `nil` otherwise.
    @concurrent
    static func load(matching key: Key, now: Date = .now) async -> [TimelineDayLayout]? {
        guard let days = slot.load(matching: key, now: now), !days.isEmpty else { return nil }
        return days
    }

    /// Write `days` as the cache for `key`, encoding off the main actor.
    static func save(_ days: [TimelineDayLayout], key: Key, now: Date = .now) {
        guard !days.isEmpty else { return }
        slot.save(days, key: key, builtAt: now)
    }
}
