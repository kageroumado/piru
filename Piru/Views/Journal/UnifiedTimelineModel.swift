import SwiftData
import SwiftUI

/// Owns the precomputed strip. All the expensive work — substance lookups, PK
/// curve sampling, remaining-fraction math, the global time map, geometry —
/// happens here once per (dose-log revision, zoom, compression), after the
/// store is warm, so day slices render from plain values and `body` stays
/// cheap while scrolling.
@MainActor @Observable
final class UnifiedTimelineModel {
    private(set) var days: [TimelineDayLayout] = []
    /// Key the current `days` were fully built from; partial (canceled)
    /// builds never set it, so they are redone on next appearance.
    private var builtKey: String?
    /// The display options the finished `days` were laid out under. A change
    /// moves Now on the strip (body-load curves hold the live edge open up to
    /// half a day ahead, effect curves a few hours), so the screens re-open at
    /// Now on it.
    private(set) var builtPreferences: String?
    /// The last log's per-dose resolution: the next resolve keeps from it the
    /// doses nothing has moved for (``TimelineStripBuilder/Memory``).
    @ObservationIgnored private var lastResolved: TimelineStripBuilder.Resolved?
    /// The last strip built to its end, with the builder that laid it out
    /// and the options it was built under: the next build keeps the slices
    /// ``TimelineStripBuilder/layouts(keptFrom:layouts:)`` finds unmoved.
    @ObservationIgnored private var lastBuild: (builder: TimelineStripBuilder, layouts: [Date: TimelineDayLayout], preferences: String)?
    /// The last curve tables and what they were made from: the log revision,
    /// the doses in order, the style, the curve scale and the hidden curve
    /// substances. A build from all of these again, at a later clock, keeps
    /// them (``TimelineStripBuilder/Curves/reused(for:)``).
    @ObservationIgnored private var lastCurves: (key: CurvesKey, curves: TimelineStripBuilder.Curves)?
    /// Every session of the store, by identifier, as of a log revision of a
    /// context: a session is made, moved or deleted only by a commit.
    @ObservationIgnored private var lastSessions: (context: ObjectIdentifier, logRevision: Int, sessions: [PersistentIdentifier: Session])?
    /// The heart rate last read, the window it covers and when the whole
    /// window was last read (``heartRate(entries:)``).
    @ObservationIgnored private var heartRateRead: (start: Date, end: Date, readWhole: Date, samples: [HeartRateSample])?
    /// The launch cache's last write: its key and the clock it was built at.
    @ObservationIgnored private var cacheWritten: (key: TimelineStripCache.Key, builtAt: Date)?
    @ObservationIgnored private var pendingCacheWrite: Task<Void, Never>?

    /// What a build's curve tables are made from besides its resolve.
    private struct CurvesKey: Equatable {
        let logRevision: Int
        let doses: [PersistentIdentifier]
        let style: TimelineDayLayout.Style
        let curveScale: TimelineCurveScale
        let hiddenCurveSubstances: Set<String>
    }

    private enum Timing {
        /// How long the strip waits after a build before writing the launch
        /// cache, so a run of commits writes it once.
        static let cacheWriteQuiet: Duration = .seconds(3)
        /// How far before the last read's end the next one starts: a watch
        /// syncs its samples to the phone minutes after it records them.
        static let heartRateOverlap: TimeInterval = 2 * 3_600
        /// How often the whole heart-rate window is read again, for samples
        /// that arrived later than the overlap.
        static let heartRateWholeRead: TimeInterval = 3_600
    }

    /// Whether a build has run to the end. With `days` empty, it tells a log
    /// whose every entry is hidden from one still being laid out.
    var hasBuilt: Bool {
        builtKey != nil
    }

    /// The strip's display preferences shared by ``rebuild`` and
    /// ``restoreCached``.
    struct Options: Equatable {
        let zoom: Double
        let compressGaps: Bool
        let pkCurves: Bool
        let curveScale: TimelineCurveScale
        let showsAxis: Bool
        let bubbleStyle: TimelineBubbleStyle
        let showsVitals: Bool

        @MainActor
        var key: String {
            "\(zoom)|\(compressGaps)|\(pkCurves)|\(curveScale.rawValue)|\(showsAxis)|\(bubbleStyle.rawValue)|\(showsVitals)|\(TimelineDoseBubble.heightScale)"
        }
    }

    /// `cacheable` is true only for the unfiltered journal strip: the launch
    /// cache (``TimelineStripCache``) is keyed by the whole log, so a filtered
    /// or searched strip must neither read nor write it. Neither does one with
    /// classes hidden (`hiding`, ``JournalVisibility``) or hidden curve
    /// substances (`hidingCurves`, ``TimelineVisibility``).
    func rebuild(
        entries: [DoseEntry],
        colors: [SubstanceColor],
        colorMap: [String: Color],
        revision: Int,
        options: Options,
        hiding hiddenCategories: Set<SubstanceCategory> = [],
        hidingCurves hiddenCurveSubstances: Set<String> = [],
        cacheable: Bool = true,
    ) async {
        let preferences = options.key
        let hiddenCurvesKey = hiddenCurveSubstances.sorted().joined(separator: ",")
        let key = "\(revision)|\(preferences)|\(entries.count)|\(hiddenCurvesKey)"
        if key == builtKey, !days.isEmpty { return }
        // The build reads `entries` across suspension points. A commit meanwhile
        // (a wipe, a restore) can delete them underneath it, and a deleted
        // dose's fields trap on read once the deletion is saved: past any
        // await, a moved log revision ends the build, and a newer one follows.
        let logRevision = DoseLogService.shared.shownRevision
        func logMoved() -> Bool {
            Task.isCancelled || DoseLogService.shared.shownRevision != logRevision
        }
        let now = DebugClock.now
        let entryCount = entries.count
        let newestTimestamp = entries.map(\.timestamp).max()
        await SubstanceStore.shared.ensureAllLoaded()
        guard !logMoved() else { return }
        // Read with the store loaded, as the resolve below reads it.
        let cacheKey = TimelineStripCache.key(
            storeGeneration: DoseLogService.storeGeneration,
            entryCount: entryCount,
            newestTimestamp: newestTimestamp,
            preferences: preferences,
            inputs: .current,
            now: now,
        )
        let entries = JournalVisibility.visible(entries, hiding: hiddenCategories)
        let sessions = sessionsByID(of: entries, logRevision: logRevision)

        // A linked profile's timeline is the sharer's: the device owner's heart rate stays off it.
        let readsHealth = options.showsAxis && ProfileScope.linkedProfile == nil && HealthKitVitals.shared.isOn(overlay: options.showsVitals)
        let heartRate = readsHealth ? await heartRate(entries: entries) : []
        guard !logMoved() else { return }
        // The per-dose work (catalog, bubbles, days, sessions), in yielding
        // chunks: one pass over a multi-year log is too long to hold the main
        // actor for.
        guard let resolved = await TimelineStripBuilder.resolve(
            entries, colors: colors, colorMap: colorMap, sessions: sessions, reusing: lastResolved,
            logRevision: logRevision, readTouchedDoses: { DoseLogService.shared.dosesTouched(since: $0) },
            shouldStop: logMoved,
        ), !logMoved() else { return }
        lastResolved = resolved

        // The builder's two steps and the first slices are each a stretch of
        // the main actor of their own: on a multi-year log the curve tables,
        // then the slices with their time map, each take tens of
        // milliseconds, and run together they hold a frame for all of it.
        await Task.yield()
        guard !logMoved() else { return }
        let style = TimelineDayLayout.Style(
            showsAxis: options.showsAxis,
            bubbleStyle: options.bubbleStyle,
            pkMode: options.pkCurves,
        )
        let curvesKey = CurvesKey(
            logRevision: logRevision,
            doses: entries.map(\.persistentModelID),
            style: style,
            curveScale: options.curveScale,
            hiddenCurveSubstances: hiddenCurveSubstances,
        )
        let kept = lastCurves.flatMap { $0.key == curvesKey ? $0.curves.reused(for: resolved) : nil }
        guard let curves = kept ?? TimelineStripBuilder.curves(
            entries: entries,
            colors: colors,
            colorMap: colorMap,
            style: style,
            curveScale: options.curveScale,
            sessions: sessions,
            resolved: resolved,
            hiddenCurveSubstances: hiddenCurveSubstances,
        ) else {
            lastCurves = nil
            days = []
            builtKey = key
            return
        }
        lastCurves = (curvesKey, curves)
        await Task.yield()
        guard !logMoved() else { return }
        guard var builder = TimelineStripBuilder(
            curves: curves,
            colorMap: colorMap,
            zoom: options.zoom,
            compressGaps: options.compressGaps,
            heartRate: heartRate,
        ) else {
            days = []
            builtKey = key
            return
        }
        await Task.yield()
        guard !logMoved() else { return }

        // Progressive build: publish the most recent slices as soon as they
        // are ready (the visible top of the strip), then keep appending in
        // chunks, yielding between them so a multi-year log never blocks the
        // UI. On a rebuild, the previous strip's older days stay below the
        // fresh ones until they are replaced, so the list never shrinks to
        // the finished prefix and throws a scrolled-down reader back up.
        let previous = days
        // A commit or a clock tick moves the newest slices and leaves the
        // years below them as they were: those keep the last build's layouts.
        var keptLayouts: [TimelineDayLayout?] = []
        if let lastBuild, lastBuild.preferences == preferences {
            keptLayouts = builder.layouts(keptFrom: lastBuild.builder, layouts: lastBuild.layouts)
            await Task.yield()
            guard !logMoved() else { return }
        }
        var built: [TimelineDayLayout] = []
        built.reserveCapacity(builder.sliceCount)
        var laidOut = 0
        for index in 0 ..< builder.sliceCount {
            if index < keptLayouts.count, let layout = keptLayouts[index] {
                built.append(layout)
                continue
            }
            built.append(builder.layout(sliceAt: index))
            laidOut += 1
            // Small chunks: each slice is a few ms of layout on the main actor,
            // and a 30-slice chunk between yields is a 250 ms stall at launch.
            if laidOut == 10 || (laidOut > 10 && (laidOut - 10).isMultiple(of: 6)) {
                let frontier = built[built.count - 1].date
                days = built + previous.filter { $0.date < frontier }
                await Task.yield()
                guard !logMoved() else { return }
            }
        }
        days = built
        builtKey = key
        builtPreferences = preferences
        lastBuild = (builder, Dictionary(built.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first }), preferences)
        if cacheable, hiddenCategories.isEmpty, hiddenCurveSubstances.isEmpty {
            writeCache(built, key: cacheKey, now: now)
        }
    }

    /// Writes `built` as the launch cache once the strip has gone a few
    /// seconds without another build. A strip for the same key is written
    /// again only once half the cache's age limit has passed: a clock tick
    /// moves only the bubbles' phases and shares, which the limit allows for.
    private func writeCache(_ built: [TimelineDayLayout], key: TimelineStripCache.Key, now: Date) {
        if let cacheWritten, cacheWritten.key == key,
           now.timeIntervalSince(cacheWritten.builtAt) < TimelineStripCache.maxAge / 2 { return }
        pendingCacheWrite?.cancel()
        pendingCacheWrite = Task(name: "Timeline strip cache write") {
            try? await Task.sleep(for: Timing.cacheWriteQuiet)
            guard !Task.isCancelled else { return }
            TimelineStripCache.save(built, key: key, now: now)
            cacheWritten = (key, now)
        }
    }

    /// Paint the strip from the launch cache when one was written by the last
    /// launch from this exact log and these preferences. The log's identity
    /// comes from a `COUNT` and a one-row fetch on ``DatabaseActor``, so a hit
    /// never materializes the dose log on the main actor; the file decodes
    /// off the main actor. `false` on a miss, leaving the build to
    /// ``rebuild(entries:colors:colorMap:revision:options:hiding:hidingCurves:cacheable:)``.
    func restoreCached(
        container: ModelContainer,
        revision: Int,
        options: Options,
    ) async -> Bool {
        guard days.isEmpty else { return false }
        let preferences = options.key
        let now = DebugClock.now
        let identity = await DoseLogIdentity.fetch(container: container)
        guard identity.entryCount > 0, !Task.isCancelled else { return false }
        let cacheKey = TimelineStripCache.key(
            storeGeneration: DoseLogService.storeGeneration,
            entryCount: identity.entryCount,
            newestTimestamp: identity.newestTimestamp,
            preferences: preferences,
            inputs: .current,
            now: now,
        )
        guard let cached = await TimelineStripCache.load(matching: cacheKey, now: now), !Task.isCancelled else { return false }
        days = cached
        builtKey = "\(revision)|\(preferences)|\(identity.entryCount)|"
        builtPreferences = preferences
        return true
    }

    /// Every `Session` in one fetch, keyed by identifier, for the builder's
    /// session reads (see `TimelineStripBuilder.session(of:in:)`). Fetched
    /// once per log revision of the doses' context.
    private func sessionsByID(of entries: [DoseEntry], logRevision: Int) -> [PersistentIdentifier: Session] {
        guard let context = entries.first?.modelContext else { return [:] }
        let contextID = ObjectIdentifier(context)
        if let lastSessions, lastSessions.context == contextID, lastSessions.logRevision == logRevision {
            return lastSessions.sessions
        }
        guard let fetched = try? context.fetch(FetchDescriptor<Session>()) else { return [:] }
        let sessions = Dictionary(fetched.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        lastSessions = (contextID, logRevision, sessions)
        return sessions
    }

    /// How far back the heart-rate trace is read. A wrist sensor records
    /// every few minutes, so a whole log would be hundreds of thousands of
    /// samples for a texture only the recent strip has room to show.
    private static let heartRateLookbackDays = 14

    /// The recent stretch's heart rate, read the way the session detail reads
    /// it: a plain query with no authorization prompt, empty when there is no
    /// access or nothing recorded. The caller has already asked
    /// ``HealthKitVitals/isOn(overlay:)``.
    ///
    /// A build within the window the last one read reads only from shortly
    /// before that read's end, keeps the samples before it, and marks every
    /// sample against the window's workouts again; the whole window is read
    /// again each ``Timing/heartRateWholeRead``.
    private func heartRate(entries: [DoseEntry]) async -> [HeartRateSample] {
        let now = DebugClock.now
        guard let oldest = entries.map(\.timestamp).min() else { return [] }
        let start = max(oldest, Calendar.current.date(byAdding: .day, value: -Self.heartRateLookbackDays, to: now) ?? now)
        guard start < now else { return [] }

        #if DEBUG
            // On-simulator visual verification without Health data.
            if HealthKitVitals.usesFakeVitals {
                let doses = entries.map(\.timestamp).filter { $0 >= start && $0 <= now }
                return DebugVitals.synthetic(doses: doses, start: start, end: now).heartRate
            }
        #endif
        let vitals = HealthKitVitals.shared
        if let last = heartRateRead, start >= last.start, now >= last.end,
           now.timeIntervalSince(last.readWhole) < Timing.heartRateWholeRead {
            let tailStart = max(start, last.end.addingTimeInterval(-Timing.heartRateOverlap))
            let head = last.samples.filter { $0.date >= start && $0.date < tailStart }
            let samples = await vitals.heartRate(from: tailStart, to: now, after: head, workoutsFrom: start)
            heartRateRead = (start, now, last.readWhole, samples)
            return samples
        }
        let samples = await vitals.heartRate(from: start, to: now)
        heartRateRead = (start, now, now, samples)
        return samples
    }
}
