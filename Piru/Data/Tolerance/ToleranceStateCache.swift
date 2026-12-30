import Foundation
import SwiftData
import Synchronization

/// The persisted ``ToleranceState`` rows — the disposable cache of the latest replay, so the UI and
/// the widget read a current number at launch without re-walking a year of history. ``ToleranceStore``
/// is its only reader and writer.
enum ToleranceStateCache {
    /// Reload the cached per-class snapshot. The `ToleranceState.target` column stores the
    /// ``ReceptorClasses/ReceptorClass`` raw value (the entity is a disposable cache; the column
    /// name is kept to avoid a non-additive rename). Sub-targets aren't persisted — they're recomputed
    /// on the next replay, which the background refresh kicks off at launch anyway.
    static func load(from context: ModelContext) -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        guard let rows = try? context.fetch(FetchDescriptor<ToleranceState>()) else { return [:] }
        var loaded: [ReceptorClasses.ReceptorClass: ClassTolerance] = [:]
        for row in rows {
            guard let receptorClass = ReceptorClasses.ReceptorClass(rawValue: row.target) else { continue }
            // The cache only carries the three ln-shift layers; representativeOccupancy, sub-targets,
            // contributors and the real confidence are recomputed on the first replay (the background
            // refresh runs at launch), so warm them with neutral placeholders — overwritten promptly.
            loaded[receptorClass] = ClassTolerance(
                receptorClass: receptorClass,
                sAcute: row.sAcute, sAdaptive: row.sAdaptive, sDeep: row.sDeep,
                sSynthesis: row.sSynthesis,
                chronicExposure: row.chronicExposure,
                representativeOccupancy: 0.5,
                confidence: .unverified,
                subTargets: [], contributors: [],
                // The cache carries no safety state — recomputed on the first replay.
                safetyShiftFactor: nil, safetyEndpointKind: nil,
            )
        }
        return loaded
    }

    /// The newest ``write(_:container:now:)`` call; a persist task writes only while it is still the newest.
    private nonisolated static let persistGeneration = Mutex(0)

    /// Write the durable ``ToleranceState`` cache **off the main actor**, on
    /// ``DatabaseActor``.
    ///
    /// The save is a SwiftData store flush, measured at ~190 ms on the main thread at launch, so it
    /// runs off main. These rows are a *cache*, written only here and re-read only at
    /// launch via ``load(from:)``; the in-memory ``ToleranceStore/states`` are the live source of truth the
    /// UI observes. Running the write on the shared database actor keeps concurrent persists ordered
    /// (last writer wins *deterministically*) alongside every other background database operation;
    /// the 2 s debounce and signature gate make overlap rare.
    ///
    /// The save runs under a ``BackgroundActivity``. A dose-log tick can arrive while the app is in
    /// the background (a notification action, a watch-logged dose, a background launch), and the
    /// replay it starts finishes seconds later; a save still committing when iOS suspends the app
    /// holds a lock on the App Group store, which RunningBoard punishes with a `0xdead10cc` kill.
    /// When the system refuses the hold, the save is skipped: the in-memory ``ToleranceStore/states`` stay current,
    /// and the next launch's replay rewrites the cache. Waiting for the hold is a suspension point, so
    /// a persist that a newer one overtook while waiting steps aside and leaves the write to it.
    static func write(
        _ computed: [ReceptorClasses.ReceptorClass: ClassTolerance], container: ModelContainer, now: Date,
    ) {
        let generation = Self.persistGeneration.withLock { latest in
            latest += 1
            return latest
        }
        Task(name: "Persist tolerance cache") { @DatabaseActor in
            guard let activity = await BackgroundActivity.begin("Persist tolerance cache") else { return }
            defer { activity.end() }
            guard Self.persistGeneration.withLock({ $0 == generation }) else { return }
            let context = ModelContext(container)
            let existing = (try? context.fetch(FetchDescriptor<ToleranceState>())) ?? []
            var byKey = Dictionary(existing.map { ($0.target, $0) }, uniquingKeysWith: { a, _ in a })
            var changed = false

            for (receptorClass, t) in computed {
                let key = receptorClass.rawValue
                if let row = byKey[key] {
                    if row.write(
                        sAcute: t.sAcute, sAdaptive: t.sAdaptive, sDeep: t.sDeep,
                        sSynthesis: t.sSynthesis, chronicExposure: t.chronicExposure, at: now,
                    ) { changed = true }
                } else {
                    context.insert(ToleranceState(
                        target: key, sAcute: t.sAcute, sAdaptive: t.sAdaptive,
                        sDeep: t.sDeep, sSynthesis: t.sSynthesis,
                        chronicExposure: t.chronicExposure, lastUpdated: now,
                    ))
                    changed = true
                }
                byKey[key] = nil
            }
            // Leftover rows: a key that is not a class raw value (a per-receptor key from an older cache
            // shape) is deleted. A class no longer driven by any in-window dose is reset to naïve
            // (all layers 0 ⇒ S = 1) rather than deleted (stable row set; a recovered class reads rested).
            for (key, stale) in byKey {
                if ReceptorClasses.ReceptorClass(rawValue: key) == nil {
                    context.delete(stale)
                    changed = true
                } else if stale.write(
                    sAcute: 0, sAdaptive: 0, sDeep: 0, sSynthesis: 0, chronicExposure: 0, at: now,
                ) { changed = true }
            }

            if changed { context.saveOrLog("tolerance cache") }
        }
    }
}
