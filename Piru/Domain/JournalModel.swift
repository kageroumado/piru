import SwiftData
import SwiftUI

/// Owns the Journal's *derived* state — per-entry resolution, the grouped
/// buckets, the color map, the category facets, and the tag list — plus the
/// selection those buckets are derived under: the funnel's filter facets
/// (``filters``) and which Grouped sections are folded shut. All of it lives outside the
/// view's `body` instead of in a web of `@State` caches.
///
/// The view passes in its `@Query` results and the grouping choice (a persisted
/// preference, so it stays `@AppStorage` on the view); the model recomputes only
/// when its signature actually changes and publishes ready-to-render values,
/// which SwiftUI diffs as a single observable source of truth. Keep derived
/// collections here, never as `@State` caches on the view: a cache the view
/// writes from `.task`/`.onChange` re-runs `body` once per write.
@Observable
@MainActor
final class JournalModel {
    /// Per-entry category + timeline inputs, resolved once. This is the only
    /// place that hits `SubstanceLibrary` / computes PK inputs; filtering and
    /// regrouping then read from here instead of re-resolving on every tap.
    nonisolated struct EntryDerived: Codable, Sendable {
        let category: SubstanceCategory
        /// The dose's ``DoseTitle``: what the journal calls it, and what search
        /// matches besides the stored name (Dexamfetamine, Paracetamol, a relabel).
        let title: String
        let state: ActiveSubstanceState?
        let marker: DoseMarker?
    }

    private(set) var derived: [PersistentIdentifier: EntryDerived] = [:]
    /// Each dose as the Grouped view prints it, with the ``fingerprints``
    /// value it was read under: a row whose dose's fingerprint has moved since
    /// is read again (``row(for:)``). The Grouped buckets hold these, never
    /// the `DoseEntry`: a row drawn between a deletion and the regroup that
    /// follows it reads its own copy.
    @ObservationIgnored private var rows: [PersistentIdentifier: CachedRow] = [:]

    private struct CachedRow {
        let fingerprint: Int
        let row: JournalEntryRow
    }
    /// Distinct substances present in the data, for the substance filter sheet.
    private(set) var substances: [UsageSubstanceRef] = []
    /// Categories present in the data, for the filter menu.
    private(set) var categories: [SubstanceCategory] = []
    /// Distinct tags across all entries, most-used first, for the filter menu.
    private(set) var tags: [String] = []
    /// Routes present in the data (declaration order), for the filter menu.
    private(set) var routes: [RouteOfAdministration] = []
    private(set) var colorMap: [String: Color] = [:]

    // MARK: - Load state

    /// Set when the first derive *starts*: that one paints without animation,
    /// later revision-driven re-runs animate the diff in.
    var hasStartedLoading = false
    /// Set once the first derive has actually completed. Until then, the search
    /// task's regroup would bucket against an empty `derived` and paint every
    /// day card graph-less (the cold-launch no-graphs flash), and the empty
    /// state shows a spinner rather than "No Entries".
    private(set) var hasDerivedOnce = false
    /// The dose-log revision (`DoseLogService.revision`) the derived data was
    /// last built from.
    private(set) var builtLogRevision: Int?

    /// Records a completed derive of the dose log at `revision`.
    func markDerived(logRevision revision: Int) {
        hasDerivedOnce = true
        builtLogRevision = revision
    }

    /// Whether the derived data is already current for the dose log at `revision`.
    func isDerived(atLogRevision revision: Int) -> Bool {
        hasDerivedOnce && builtLogRevision == revision
    }

    // MARK: - Hand-over

    /// What a finished derive resolved: everything here but the selection and
    /// the buckets built under it.
    private struct Resolved {
        let derived: [PersistentIdentifier: EntryDerived]
        let rows: [PersistentIdentifier: CachedRow]
        let fingerprints: [PersistentIdentifier: Int]
        let fingerprintsReadAt: Int?
        let colorSignature: Int?
        let substances: [UsageSubstanceRef]
        let categories: [SubstanceCategory]
        let tags: [String]
        let routes: [RouteOfAdministration]
        let logRevision: Int
        /// ``lastCustomRevision`` and ``resolvedUnder`` when it was resolved.
        let customRevision: Int?
        let surroundings: Surroundings?
    }

    /// What a resolution reads beside the dose, the colors and the custom
    /// substances: the body weight scaling dose intensity, the substance
    /// database (its file, source order, languages and Library Mode), the
    /// region titles are spelled for, and the custom units a dose is
    /// measured in.
    struct Surroundings: Equatable {
        let weightKg: Double
        let databaseSignature: String
        let region: String
        let customUnits: Int

        static var current: Surroundings {
            Surroundings(
                weightKg: UserProfileStore.shared.effectiveWeightKg,
                databaseSignature: LaunchCacheInputs.databaseSignature,
                region: LaunchCacheInputs.region,
                customUnits: CustomUnitStore.shared.signature,
            )
        }
    }

    /// Reads the ``Surroundings`` a derive resolves under. A test hands its
    /// own, to move them for one model and leave alone the stores every suite
    /// in its process reads.
    @ObservationIgnored var readSurroundings: () -> Surroundings = { .current }

    /// The doses the journal's commits after a log revision touched, `nil` when
    /// they are not known (``DoseLogService/dosesTouched(since:)``). A test
    /// hands its own.
    @ObservationIgnored var readTouchedDoses: (Int) -> Set<PersistentIdentifier>? = {
        DoseLogService.shared.dosesTouched(since: $0)
    }

    /// The last finished derive and the store it read. A Journal made after it
    /// (the Search tab's, or every Journal once a chosen skin re-creates the
    /// app's root) starts from this instead of resolving the whole log again.
    private static var handover: Resolved?
    private weak static var handoverContext: ModelContext?

    /// Leaves this model's resolved state for the next Journal over
    /// `context`'s store. Call it after a derive finishes.
    func handOver(in context: ModelContext) {
        guard let builtLogRevision else { return }
        Self.handoverContext = context
        Self.handover = Resolved(
            derived: derived, rows: rows, fingerprints: fingerprints, fingerprintsReadAt: fingerprintsReadAt,
            colorSignature: lastColorSignature,
            substances: substances, categories: categories, tags: tags, routes: routes, logRevision: builtLogRevision,
            customRevision: lastCustomRevision, surroundings: resolvedUnder,
        )
    }

    /// Starts a model that has resolved nothing from the state the last derive
    /// over `context`'s store left, and returns whether that state is current:
    /// built from the dose log at `revision` under `colors`, so no derive is
    /// owed. A state that is behind on the log or the colors is still taken,
    /// and the derive that follows re-resolves only the doses whose
    /// fingerprints moved; one resolved under another custom-substance
    /// overlay or other ``Surroundings`` is left, since no fingerprint records
    /// those.
    func takeOver(in context: ModelContext, revision: Int, colors: [SubstanceColor]) -> Bool {
        guard fingerprints.isEmpty, !hasDerivedOnce,
              Self.handoverContext === context, let resolved = Self.handover,
              let customRevision = resolved.customRevision, customRevision == CustomSubstanceStore.shared.revision,
              let surroundings = resolved.surroundings, surroundings == readSurroundings() else { return false }
        derived = resolved.derived
        rows = resolved.rows
        fingerprints = resolved.fingerprints
        fingerprintsReadAt = resolved.fingerprintsReadAt
        lastColorSignature = resolved.colorSignature
        lastCustomRevision = customRevision
        resolvedUnder = surroundings
        substances = resolved.substances
        categories = resolved.categories
        tags = resolved.tags
        routes = resolved.routes
        derivedRevision += 1
        guard resolved.logRevision == revision,
              resolved.colorSignature == LaunchCacheInputs.colorSignature(colors) else { return false }
        markDerived(logRevision: revision)
        return true
    }

    /// Forgets the state left for the next Journal: the journal it was
    /// resolved from is gone.
    static func dropHandover() {
        handover = nil
        handoverContext = nil
    }

    // MARK: - Selection

    /// The funnel menu's facet selection the buckets are built under: the
    /// Journal's shared one, or a private one for the Search tab's journal.
    let filters: JournalFilters

    init(filters: JournalFilters = JournalFilters()) {
        self.filters = filters
    }

    /// Which Grouped-view sections the user has folded shut.
    var collapsedSubstances: Set<String> = []
    var collapsedCategories: Set<SubstanceCategory> = []

    /// The classes Settings ▸ Journal ▸ Hidden Classes keeps out of the list
    /// (``JournalVisibility``). A standing preference rather than a funnel
    /// facet: it never counts as an active filter, and the facet menus list
    /// only what is left.
    private(set) var hiddenCategories: Set<SubstanceCategory> = []

    func setHiddenCategories(_ hidden: Set<SubstanceCategory>, entries: [DoseEntry]) {
        guard hidden != hiddenCategories else { return }
        hiddenCategories = hidden
        rebuildFacets(entries: entries)
        // A category or substance the menu no longer lists cannot be unselected,
        // and would leave the list filtered to nothing.
        filters.categories.formIntersection(categories)
        let visibleSubstances = Set(substances.map(\.name))
        filters.substances.formIntersection(visibleSubstances)
    }

    func toggleCollapsed(substance: String) {
        if collapsedSubstances.contains(substance) {
            collapsedSubstances.remove(substance)
        } else {
            collapsedSubstances.insert(substance)
        }
    }

    func toggleCollapsed(category: SubstanceCategory) {
        if collapsedCategories.contains(category) {
            collapsedCategories.remove(category)
        } else {
            collapsedCategories.insert(category)
        }
    }

    /// The current filter result, plus the grouping buckets derived from it.
    private(set) var filtered: [DoseEntry] = []
    private(set) var sessionDays: [SessionDay] = []
    private(set) var substanceGroups: [(name: String, rows: [JournalEntryRow])] = []
    private(set) var categoryGroups: [(category: SubstanceCategory, rows: [JournalEntryRow])] = []

    /// The Day list is *windowed*: only the most recent `sessionWindow` sessions
    /// are turned into `SessionCard`s + rendered `Section`s, so a 149-session
    /// history doesn't build (and animate in) every card on first appear. The
    /// view extends the window as the user scrolls to the bottom. `true` while
    /// older sessions remain unbuilt — drives the load-more sentinel.
    private(set) var hasMoreSessions = false
    // First page is small so the Journal's first appear builds a handful of
    // session cards (each carrying a PK graph) instead of 25 — the eager build
    // of the full window was the bulk of the Journal first-render hang. The view
    // grows the window on scroll, so deeper history is one scroll away.
    private static let sessionPageSize = 12
    private var sessionWindow = sessionPageSize

    /// Same guard for the grouping pass (bucketing + day-card formatting).
    private var lastGroupsSignature: Int?

    /// The search text the buckets were last built for, so the view can tell
    /// a new query from its search task re-firing on reappearance.
    @ObservationIgnored private(set) var groupedSearchText: String?

    /// Bumped every time `derived` is *published with a change* (the phase-1
    /// prefix resolve, and the phase-2 tail when it resolved anything new). Folded
    /// into ``rebuildGroups``'s signature so a regroup that ran against an empty or
    /// stale `derived` — e.g. the search `.task` firing its `regroup()` while the
    /// entries `.task` is still suspended at the cold-launch batch-cache `await` —
    /// is *superseded* once the real states land, instead of poisoning
    /// `lastGroupsSignature` and short-circuiting the graphs-bearing rebuild.
    private var derivedRevision = 0

    /// Per-entry content fingerprint from the last derive, keyed by identity.
    /// The diff engine compares each entry's current fingerprint against this to
    /// decide what to re-resolve — so a new dose against five years of history
    /// resolves *one* entry, not the whole table. See ``rebuildDerived``.
    private var fingerprints: [PersistentIdentifier: Int] = [:]
    /// The log revision every one of ``fingerprints`` was read at, `nil` when
    /// the last finished derive was given none. A derive at a later revision
    /// hashes only the doses the commits since then touched.
    private var fingerprintsReadAt: Int?
    /// Signature of the color assignments the `derived` states were resolved
    /// under. Under another signature each dose's tint is checked against the
    /// one it resolved to, and the doses whose tint moved are resolved again.
    private var lastColorSignature: Int?
    /// The ``Surroundings`` every state in `derived` was resolved under, or
    /// `nil` when they moved while a derive was resolving. No fingerprint
    /// records them, so a derive under others resolves every dose.
    private var resolvedUnder: Surroundings?
    /// How many doses the last finished derive resolved from their models.
    @ObservationIgnored private(set) var lastResolvedCount = 0
    /// `CustomSubstanceStore.shared.revision` from the last derive pass, so
    /// relabels and custom-substance edits invalidate cached titles and rows
    /// without mixing process-local revisions into persisted fingerprints.
    private var lastCustomRevision: Int?

    /// Monotonic token so a newer ``rebuildDerived`` supersedes an older one
    /// that's still suspended at an `await` (the cold-launch batch-cache wait, or
    /// a tail yield). The stale derive bails at its next checkpoint rather than
    /// clobbering published state with a half-resolved or out-of-date map.
    private var deriveGeneration = 0

    /// Hard cap on the synchronous derive prefix. The prefix normally covers
    /// *exactly* the visible window's sessions (so their cards paint with full
    /// graphs, no flash), but a pathologically large single session could make
    /// that span the whole history — this bounds the synchronous burst and lets
    /// the overflow resolve in the yielding tail.
    private static let maxSyncPrefix = 400

    func refreshColorMap(_ colors: [SubstanceColor]) {
        colorMap = Array(colors).colorMap
    }

    /// Extend the Day list by one page of older sessions. Clearing the groups
    /// signature forces the next `rebuildGroups` to re-bucket with the larger
    /// window (the window is folded into the signature, so this is also safe to
    /// no-op if nothing else changed).
    func growSessionWindow() {
        guard hasMoreSessions else { return }
        sessionWindow += Self.sessionPageSize
        lastGroupsSignature = nil
    }

    /// Collapse the Day list back to the first page — called when the filter,
    /// search, or grouping changes so a fresh result starts at the top, not at
    /// whatever depth the previous scroll had reached.
    func resetSessionWindow() {
        guard sessionWindow != Self.sessionPageSize else { return }
        sessionWindow = Self.sessionPageSize
        lastGroupsSignature = nil
    }

    /// The session keys of the first `limit` distinct sessions in newest-first
    /// entry order — the sessions `rebuildGroups` materializes into the visible
    /// Day window. A session-less straggler keys on its own id (matching the
    /// grouping's `entry.session?.id ?? entry.id`), so each counts as one.
    private static func windowSessionKeys(_ entries: [DoseEntry], limit: Int) -> Set<PersistentIdentifier> {
        var keys = Set<PersistentIdentifier>()
        keys.reserveCapacity(limit)
        for entry in entries {
            if keys.count >= limit { break }
            keys.insert(entry.session?.persistentModelID ?? entry.persistentModelID)
        }
        return keys
    }

    /// The fields `derived` and the dose's ``JournalEntryRow`` depend on,
    /// hashed cheaply (no SQL / PK). Drives the diff: an entry whose
    /// fingerprint is unchanged keeps its cached `EntryDerived` and row
    /// instead of re-resolving the substance + timeline. Stable across
    /// processes, so a fingerprint read back from ``JournalDeriveCache``
    /// compares against the live row.
    private static func fingerprint(_ entry: DoseEntry) -> Int {
        var hasher = StableHasher()
        hasher.combine(entry.timestamp)
        hasher.combine(entry.amount)
        hasher.combine(entry.substance)
        hasher.combine(entry.route.rawValue)
        hasher.combine(entry.unit)
        hasher.combine(entry.saltForm ?? "")
        hasher.combine(entry.isomer ?? "")
        hasher.combine(entry.releaseForm ?? "")
        hasher.combine(entry.displayNameSnapshot ?? "")
        hasher.combine(entry.mealRaw ?? "")
        hasher.combine(entry.productName ?? "")
        hasher.combine(entry.combinationName ?? "")
        hasher.combine(entry.endTime ?? .distantPast)
        hasher.combine(entry.substanceUID ?? "")
        hasher.combine(entry.isUnknownDose ? 1 as UInt64 : 0)
        hasher.combine(UInt64(bitPattern: Int64(entry.relativeAmountRaw ?? -1)))
        return hasher.finalize()
    }

    /// `entry` as the Grouped view prints it, read again only when its
    /// fingerprint has moved since the cached row was read. A dose the derive
    /// has not reached yet has no fingerprint, and its row is read fresh.
    /// Call it while `entry` is known to be live.
    private func row(for entry: DoseEntry) -> JournalEntryRow {
        let id = entry.persistentModelID
        guard let fingerprint = fingerprints[id] else { return JournalEntryRow(entry) }
        if let cached = rows[id], cached.fingerprint == fingerprint { return cached.row }
        let row = JournalEntryRow(entry)
        rows[id] = CachedRow(fingerprint: fingerprint, row: row)
        return row
    }

    /// Everything the resolution reads that lives outside the dose log and the
    /// color map, folded into the launch cache's key so a change to any of it
    /// misses: the body weight scaling dose intensity, the custom-substance
    /// overlay, and `surroundings`.
    private static func deriveCacheKey(
        entries: [DoseEntry], colorSignature: Int, surroundings: Surroundings,
    ) -> JournalDeriveCache.Key {
        JournalDeriveCache.Key(
            storeGeneration: DoseLogService.storeGeneration,
            entryCount: entries.count,
            newestTimestamp: entries.map(\.timestamp).max(),
            colorSignature: colorSignature,
            weightKg: surroundings.weightKg,
            customSignature: LaunchCacheInputs.customSubstanceSignature,
            databaseSignature: surroundings.databaseSignature,
            region: surroundings.region,
            customUnits: surroundings.customUnits,
            appBuild: LaunchCacheInputs.appBuild,
        )
    }

    /// Seed `derived` and `fingerprints` from the launch cache's rows, matched
    /// to the live entries by id, and publish them so the first regroup paints
    /// full cards. Rows the cache lacks (or whose fingerprint no longer matches)
    /// fall through to the diff and resolve normally. `surroundings` are the
    /// ones the cache's key was made from, which its rows were resolved under.
    private func seed(
        from rows: [UUID: JournalDeriveCache.Row], entries: [DoseEntry], colorSignature: Int, under surroundings: Surroundings,
    ) -> Bool {
        var seededDerived: [PersistentIdentifier: EntryDerived] = [:]
        var seededFingerprints: [PersistentIdentifier: Int] = [:]
        seededDerived.reserveCapacity(entries.count)
        seededFingerprints.reserveCapacity(entries.count)
        for entry in entries {
            guard let row = rows[entry.id] else { continue }
            let id = entry.persistentModelID
            seededDerived[id] = row.derived
            seededFingerprints[id] = row.fingerprint
        }
        guard !seededDerived.isEmpty else { return false }
        derived = seededDerived
        fingerprints = seededFingerprints
        fingerprintsReadAt = nil
        lastColorSignature = colorSignature
        lastCustomRevision = CustomSubstanceStore.shared.revision
        resolvedUnder = surroundings
        derivedRevision += 1
        rebuildFacets(entries: entries)
        return true
    }

    /// Resolve a single entry's category + timeline inputs (the expensive part:
    /// the `SubstanceLibrary` lookup and PK-state synthesis).
    private func resolveEntry(_ entry: DoseEntry, tintMap: [String: P3Color]) -> EntryDerived {
        let category = SubstanceLibrary.lookup(entry.substance)?.category ?? .other
        let tint = SubstancePalette.tint(for: entry.substance, tintMap: tintMap)
        let state = ActiveSubstanceState.from(entry: entry, tint: tint)
        let title = DoseTitle.resolve(for: entry)
        let marker = state == nil
            ? DoseMarker(
                // The resolved title, matching the curves' lane labels, so a
                // marker names a substance the way the curve beside it does.
                substanceName: title,
                timestamp: entry.timestamp,
                tint: tint,
                amount: entry.amount,
                unit: entry.unit,
            )
            : nil
        return EntryDerived(category: category, title: title, state: state, marker: marker)
    }

    /// Incrementally resolve each entry's category, timeline inputs, and color.
    /// Run when entries or colors change — never on a filter tap.
    ///
    /// A **diff engine**: it fingerprints every entry (cheap — no SQL/PK), then
    /// re-resolves only the entries that are new or whose fingerprint changed and
    /// drops the ones that disappeared, reusing the cached `EntryDerived` for the
    /// rest. So logging one dose into a five-year history does one expensive
    /// resolve, not thousands. A color change re-resolves the doses whose tint
    /// it moved: a dose depends on the colors through its tint alone, and what
    /// it resolved to carries the tint it was resolved with. A custom-substance
    /// edit resolves the whole set again, and so does a derive under other
    /// ``Surroundings`` than ``resolvedUnder``.
    /// - Parameters:
    ///   - logRevision: `DoseLogService.shownRevision` when `entries` were read.
    ///     Given, a dose the commits since the last derive did not touch keeps its
    ///     fingerprint unread; `nil` fingerprints every dose.
    ///   - onPrefixReady: Invoked once the newest-first prefix (the visible Day
    ///     window) has been resolved and published, so the caller can regroup and
    ///     paint the cards before the tail finishes. Not called when a newer
    ///     derive has already superseded this one.
    func rebuildDerived(
        entries: [DoseEntry],
        colors: [SubstanceColor],
        logRevision: Int? = nil,
        onPrefixReady: () -> Void = {},
    ) async {
        deriveGeneration += 1
        let gen = deriveGeneration

        let colorSignature = LaunchCacheInputs.colorSignature(colors)
        let keyed = readSurroundings()
        let cacheKey = Self.deriveCacheKey(entries: entries, colorSignature: colorSignature, surroundings: keyed)

        // The first derive of the process reads the launch cache (decoded off
        // the main actor) while the batch cache prefill finishes.
        let isFirstDerive = fingerprints.isEmpty && !entries.isEmpty
        async let cachedRows: [UUID: JournalDeriveCache.Row]? = isFirstDerive ? await JournalDeriveCache.load(matching: cacheKey) : nil

        // Resolve against the lightweight batch cache (category, dose-ranges,
        // durations, half-life). Awaiting the off-main prefill started at launch
        // turns the per-entry resolves into dict hits instead of ~50 cold heavy
        // SQL reads on the main actor. A newer derive may land while we wait.
        await SubstanceStore.loaded()
        let rows = await cachedRows
        guard gen == deriveGeneration else { return }

        // What this derive resolves under. The launch cache is read and
        // written only while these are the ones its key was made from.
        let surroundings = readSurroundings()
        let keyHolds = surroundings == keyed
        if let rows, keyHolds, seed(from: rows, entries: entries, colorSignature: colorSignature, under: surroundings) {
            onPrefixReady()
        }

        let colorsChanged = colorSignature != lastColorSignature
        let customRevision = CustomSubstanceStore.shared.revision
        let customsChanged = customRevision != lastCustomRevision
        // A custom-substance edit can move any dose's category, title or
        // state, and so can surroundings other than the ones the states were
        // resolved under. A recolor reaches a dose through its tint alone.
        let invalidateAll = customsChanged || resolvedUnder != surroundings
        let tintMap = Array(colors).tintMap
        /// Each logged name's tint under `colors`.
        var tints: [String: P3Color] = [:]
        /// Whether `known`, resolved under the last colors, carries the tint
        /// `entry` has under these.
        func keepsTint(_ known: EntryDerived, of entry: DoseEntry) -> Bool {
            let name = entry.substance
            let tint = tints[name] ?? SubstancePalette.tint(for: name, tintMap: tintMap)
            tints[name] = tint
            return (known.state?.tint ?? known.marker?.tint) == tint
        }

        if customsChanged {
            self.rows.removeAll()
        }
        var newDerived: [PersistentIdentifier: EntryDerived] = invalidateAll ? [:] : derived
        newDerived.reserveCapacity(entries.count)
        var newFingerprints: [PersistentIdentifier: Int] = [:]
        newFingerprints.reserveCapacity(entries.count)
        var resolvedCount = 0
        // The doses moved since the fingerprints were read; the rest keep theirs.
        let touched: Set<PersistentIdentifier>? = if logRevision != nil, let fingerprintsReadAt {
            readTouchedDoses(fingerprintsReadAt)
        } else {
            nil
        }

        /// Resolve one newest-first slice into the working map, reusing the cached
        /// `EntryDerived` for entries byte-identical to the last derive.
        func resolve(_ slice: ArraySlice<DoseEntry>) {
            for entry in slice {
                let id = entry.persistentModelID
                let fp = if let touched, !touched.contains(id), let known = fingerprints[id] {
                    known
                } else {
                    Self.fingerprint(entry)
                }
                newFingerprints[id] = fp
                if !invalidateAll, fingerprints[id] == fp, let known = newDerived[id],
                   !colorsChanged || keepsTint(known, of: entry) {
                    continue
                }
                newDerived[id] = resolveEntry(entry, tintMap: tintMap)
                resolvedCount += 1
            }
        }

        // Whether every dose resolved here was resolved under `surroundings`.
        var surroundingsHeld = true

        /// Writes what this derive resolved to the launch cache, under its
        /// key, when every state stands under the surroundings in that key.
        func saveLaunchCache() {
            guard keyHolds, surroundingsHeld else { return }
            var cacheRows: [UUID: JournalDeriveCache.Row] = [:]
            cacheRows.reserveCapacity(entries.count)
            for entry in entries {
                let id = entry.persistentModelID
                guard let fingerprint = newFingerprints[id], let derived = newDerived[id] else { continue }
                cacheRows[entry.id] = JournalDeriveCache.Row(fingerprint: fingerprint, derived: derived)
            }
            JournalDeriveCache.save(cacheRows, key: cacheKey)
        }

        // Partition into the entries the visible window's cards need (resolved
        // synchronously, so those cards paint with full graphs) and the rest
        // (resolved in the yielding tail). Membership is by session — matching
        // how `rebuildGroups` buckets and windows — so the prefix covers exactly
        // the painted sessions even when one spans many doses or sessions
        // interleave in time, instead of a flat entry count that could
        // under-cover and flash an empty graph. Capped so a single huge session
        // can't make the synchronous burst span the whole history.
        //
        // Best-effort: `windowKeys` is derived from the *unfiltered* `entries`,
        // while `rebuildGroups` windows the *filtered* result. With no filter
        // (the launch / common path) they coincide and the painted cards get
        // their graphs synchronously. Under an active search/tag/category filter
        // the painted window may be older sessions whose entries fall in the
        // yielding tail — those cards briefly show markers until phase 2 lands.
        // Acceptable: it only bites on a derive that resolves every dose
        // *while a filter is active* (any other seeds `newDerived`
        // from the already-resolved `derived`, so nothing flashes), and the tail
        // always converges. Matching the filter here would couple the model to
        // the view's filter predicate for a one-frame cosmetic win.
        let windowKeys = Self.windowSessionKeys(entries, limit: sessionWindow)
        var prefixEntries: [DoseEntry] = []
        var tailEntries: [DoseEntry] = []
        for entry in entries {
            let key = entry.session?.persistentModelID ?? entry.persistentModelID
            if windowKeys.contains(key), prefixEntries.count < Self.maxSyncPrefix {
                prefixEntries.append(entry)
            } else {
                tailEntries.append(entry)
            }
        }

        // Phase 1 — the visible window, resolved synchronously. Publish it so the
        // Day cards paint immediately. Unless this derive resolves every dose,
        // `newDerived` still carries the previous tail entries (outside the
        // window), so the list never shows holes while phase 2 catches up.
        resolve(prefixEntries[...])
        let prefixChanged = invalidateAll || resolvedCount > 0
        let prefixResolved = resolvedCount
        if prefixChanged {
            if resolvedUnder != surroundings {
                resolvedUnder = nil
            }
            derived = newDerived
            // The prefix's fingerprints go out with its states: the regroup
            // below reads Grouped rows through them, and an edited dose whose
            // old fingerprint still stood would keep its old row. The tail's
            // stay as they were until it is resolved against them.
            for entry in prefixEntries {
                let id = entry.persistentModelID
                fingerprints[id] = newFingerprints[id]
            }
            derivedRevision += 1
            onPrefixReady()
        }

        // Phase 2 — the tail, in yielding chunks so a long history never hogs a
        // frame. Bail at each checkpoint if a newer derive superseded us.
        if !tailEntries.isEmpty {
            var index = 0
            let chunkSize = 200
            while index < tailEntries.count {
                let end = min(index + chunkSize, tailEntries.count)
                let resolvedBefore = resolvedCount
                resolve(tailEntries[index ..< end])
                if resolvedCount > resolvedBefore, readSurroundings() != surroundings {
                    surroundingsHeld = false
                }
                index = end
                await Task.yield()
                guard gen == deriveGeneration else { return }
            }
        }

        // Drop entries that no longer exist (deletions / merges away) — any key
        // carried over from the old map that isn't in the current entry set.
        let removed = newDerived.keys.filter { newFingerprints[$0] == nil }
        for id in removed {
            newDerived[id] = nil
        }
        // A deleted dose's row goes with it.
        self.rows = self.rows.filter { newFingerprints[$0.key] != nil }

        lastResolvedCount = resolvedCount

        // Nothing actually changed — bail before touching published state so a
        // no-op trigger doesn't invalidate the views downstream. A recolor that
        // moved no dose's tint still re-keys the launch cache, which is read
        // back under the colors' signature.
        if !invalidateAll, resolvedCount == 0, removed.isEmpty {
            fingerprintsReadAt = logRevision
            if colorsChanged {
                lastColorSignature = colorSignature
                saveLaunchCache()
            }
            return
        }

        resolvedUnder = surroundingsHeld ? surroundings : nil
        derived = newDerived
        fingerprints = newFingerprints
        fingerprintsReadAt = logRevision
        lastColorSignature = colorSignature
        lastCustomRevision = customRevision
        // Bump the revision when the *tail* (resolved after the phase-1 regroup)
        // changed `derived`, so the caller's final `rebuildGroups` — and any later
        // regroup — rebuilds the affected cards instead of no-opping on a stale
        // signature. The revision (not a blunt `lastGroupsSignature = nil`) is what
        // distinguishes "derived changed, rebuild" from "same filters, skip", so a
        // windowed Day grouping whose visible cards are unchanged still settles to
        // a byte-identical `sessionDays` cheaply (SessionCardView is `Equatable`),
        // while a non-windowed grouping showing tail entries re-buckets correctly.
        if resolvedCount > prefixResolved || !removed.isEmpty {
            derivedRevision += 1
        }
        rebuildFacets(entries: entries)
        saveLaunchCache()
    }

    /// Recompute the substance, category, tag, and route facets from the
    /// (already resolved) `derived` map and the entries. Cheap aggregation — no
    /// SQL/PK — so running it on every derive is fine even though only a diff
    /// was resolved.
    private func rebuildFacets(entries: [DoseEntry]) {
        let categoryIndices = Dictionary(
            SubstanceCategory.allCases.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        let otherCategoryIndex = categoryIndices[.other] ?? 0
        var seen = Set<SubstanceCategory>()
        var cats: [SubstanceCategory] = []
        var seenSubstances = Set<String>()
        var substanceRefs: [UsageSubstanceRef] = []
        var tagCounts: [String: Int] = [:]
        var seenRoutes = Set<RouteOfAdministration>()
        for entry in entries {
            let entryDerived = derived[entry.persistentModelID]
            let category = entryDerived?.category
            if let category, JournalVisibility.hides(entry, category: category, hiding: hiddenCategories) { continue }
            if let category, seen.insert(category).inserted {
                cats.append(category)
            }
            let title = entryDerived?.title ?? entry.substance
            if seenSubstances.insert(title.lowercased()).inserted {
                let categoryIndex = category.flatMap { categoryIndices[$0] } ?? otherCategoryIndex
                substanceRefs.append(UsageSubstanceRef(
                    name: title,
                    displayName: title,
                    categoryIndex: categoryIndex,
                    colorKey: entry.substance,
                ))
            }
            for tag in entry.tags {
                tagCounts[tag, default: 0] += 1
            }
            seenRoutes.insert(entry.route)
        }
        substances = substanceRefs.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        categories = cats.sorted { $0.rawValue < $1.rawValue }
        tags = tagCounts.sorted { $0.value > $1.value }.map(\.key)
        routes = RouteOfAdministration.allCases.filter(seenRoutes.contains)
    }

    /// Re-bucket against the model's own facet selection — what the view calls
    /// on every filter, search, or grouping change. ``rebuildGroups`` keeps the
    /// facets as explicit parameters so it can be exercised with an arbitrary
    /// selection; this is the app's one caller.
    func regroup(
        entries: [DoseEntry],
        grouping: JournalGrouping,
        groupKey: JournalGroupKey,
        searchText: String,
        stackRedoses: Bool,
        revision: Int,
        dayBoundaryHour: Int,
        hiddenTimelineSubstances: Set<String> = [],
        searchesSessions: Bool = false,
    ) {
        groupedSearchText = searchText
        rebuildGroups(
            entries: entries,
            grouping: grouping,
            groupKey: groupKey,
            searchText: searchText,
            filterSubstances: filters.substances,
            filterTags: filters.tags,
            filterCategories: filters.categories,
            filterRoutes: filters.routes,
            hiddenCategories: hiddenCategories,
            hiddenTimelineSubstances: hiddenTimelineSubstances,
            stackRedoses: stackRedoses,
            revision: revision,
            dayBoundaryHour: dayBoundaryHour,
            searchesSessions: searchesSessions,
        )
    }

    /// Re-filter and re-bucket. Pure grouping work — timelines come from
    /// `derived`, so no PK recompute. Guarded so an identical filter/grouping
    /// selection doesn't re-bucket.
    /// - Parameter searchesSessions: The Search tab's reading of `searchText`:
    ///   a session matches whole, by one of its doses, its title, summary or
    ///   notes, or its day. Otherwise the query matches dose by dose.
    func rebuildGroups(
        entries: [DoseEntry],
        grouping: JournalGrouping,
        groupKey: JournalGroupKey = .substance,
        searchText: String,
        filterSubstances: Set<String> = [],
        filterTags: Set<String>,
        filterCategories: Set<SubstanceCategory>,
        filterRoutes: Set<RouteOfAdministration>,
        hiddenCategories: Set<SubstanceCategory> = [],
        hiddenTimelineSubstances: Set<String> = [],
        stackRedoses: Bool,
        revision: Int,
        dayBoundaryHour: Int = Calendar.sessionDayBoundaryHour,
        searchesSessions: Bool = false,
    ) {
        var sigHasher = Hasher()
        sigHasher.combine(grouping)
        sigHasher.combine(searchesSessions)
        // The Day Starts At hour moves entries between day headers.
        sigHasher.combine(dayBoundaryHour)
        sigHasher.combine(groupKey)
        sigHasher.combine(searchText)
        sigHasher.combine(filterSubstances)
        sigHasher.combine(filterTags)
        sigHasher.combine(filterCategories)
        sigHasher.combine(filterRoutes)
        sigHasher.combine(hiddenCategories)
        sigHasher.combine(hiddenTimelineSubstances)
        // Fold the dose-log revision in so a change that affects *grouping*
        // but not per-entry resolution — a session split/merge, a moved
        // timestamp — still re-buckets. (The derive step may legitimately no-op
        // on such a change, since `EntryDerived` doesn't depend on session.)
        sigHasher.combine(revision)
        // The Day window is part of the signature so `growSessionWindow()` /
        // `resetSessionWindow()` re-bucket, while an unrelated re-entry no-ops.
        sigHasher.combine(sessionWindow)
        // The derive revision so a regroup that ran against an empty/stale
        // `derived` (the cold-launch race: search `.task` regroups before the
        // entries `.task` resolves the prefix) is superseded once the real states
        // land — otherwise the matching signature short-circuits the rebuild and
        // the cards keep their empty graphs until an unrelated change forces a
        // re-bucket.
        sigHasher.combine(derivedRevision)
        let signature = sigHasher.finalize()
        guard signature != lastGroupsSignature else { return }
        lastGroupsSignature = signature

        // Only the Day grouping is windowed; reset the flag so the load-more
        // sentinel never lingers under Timeline / Grouped.
        hasMoreSessions = false

        let calendar = Calendar.current
        var result = filteredEntries(
            entries: entries,
            filterSubstances: filterSubstances,
            filterTags: filterTags,
            filterCategories: filterCategories,
            filterRoutes: filterRoutes,
            hiddenCategories: hiddenCategories,
        )
        if !searchText.isEmpty, let matches = doseMatcher(for: searchText) {
            if searchesSessions {
                result = wholeSessions(
                    in: result, matching: searchText, doses: matches,
                    revision: revision, dayBoundaryHour: dayBoundaryHour, calendar: calendar,
                )
            } else {
                result = result.filter(matches)
            }
        }
        filtered = result

        switch grouping {
        case .timeline:
            break // Consumes `filtered` directly, no bucketing needed.

        case .byDay:
            // Group the filtered doses by their persisted session (decided at log
            // time), build one card per session, then bucket the cards under day
            // headers by each session's start day. A filtered view shows the
            // doses of a session that passed (on the Search tab, every dose of a
            // session the search matched) — membership stays correct because
            // it was decided from *all* doses at assignment time, not here.
            var bySession: [PersistentIdentifier: (session: Session?, entries: [DoseEntry])] = [:]
            var order: [PersistentIdentifier] = []
            for entry in result {
                let key = entry.session?.persistentModelID ?? entry.persistentModelID
                if bySession[key] == nil {
                    bySession[key] = (entry.session, [])
                    order.append(key)
                }
                bySession[key]?.entries.append(entry)
            }

            // Window the build: `order` is newest-first, so the first
            // `sessionWindow` keys are the most recent sessions. Only those
            // become cards (and, downstream, rendered `Section`s + prewarmed
            // graphs). Bucketing the *whole* history above keeps a session's
            // doses complete even when sessions overlap in time; we just stop
            // materializing once the window is full. The view grows the window
            // on scroll.
            let windowed = order.prefix(sessionWindow)
            hasMoreSessions = order.count > windowed.count

            var cards: [SessionCard] = []
            cards.reserveCapacity(windowed.count)
            for key in windowed {
                guard let bucket = bySession[key] else { continue }
                let sessionEntries = bucket.entries.sorted { $0.timestamp < $1.timestamp }
                var states: [ActiveSubstanceState] = []
                var markers: [DoseMarker] = []
                var titles: [String] = []
                titles.reserveCapacity(sessionEntries.count)
                for entry in sessionEntries {
                    let d = derived[entry.persistentModelID]
                    titles.append(d?.title ?? DoseTitle.resolve(for: entry))
                    guard let d else { continue }
                    if TimelineVisibility.hides(entry: entry, hidden: hiddenTimelineSubstances) { continue }
                    if let state = d.state { states.append(state) }
                    if let marker = d.marker { markers.append(marker) }
                }
                cards.append(SessionCard(session: bucket.session, entries: sessionEntries, titles: titles, states: states, markers: markers))
            }

            // Each session goes under its start's journal day, so with a 4 AM
            // day start a session begun at 02:00 sits under the evening before,
            // as Settings ▸ Journal ▸ Day Starts At promises. The start is read
            // on the clock of the zone its first dose was logged in, so a
            // Paris evening stays that evening when the journal is opened in Tokyo.
            let byDay = Dictionary(grouping: cards) {
                calendar.journalDay(for: $0.startDate, loggedIn: $0.entries.first?.timeZoneIdentifier, boundaryHour: dayBoundaryHour)
            }
            sessionDays = byDay.sorted { $0.key > $1.key }.map { day, dayCards in
                SessionDay(date: day, sessions: dayCards.sorted { $0.startDate > $1.startDate })
            }

            // Prewarm each session card's PK geometry off-main so the compact
            // graphs render as synchronous cache hits when scrolled into view —
            // no placeholder→graph flip, no per-card compute.
            TimelineModelCache.shared.prewarm(
                cards.map { (substances: $0.states, markers: $0.markers) },
                stackRedoses: stackRedoses,
                dayBounded: true,
            )

        case .grouped:
            // Rows are read here, while their doses are known to be live:
            // `result` comes from this pass's `entries`.
            switch groupKey {
            case .substance:
                var grouped: [String: [JournalEntryRow]] = [:]
                for entry in result {
                    let row = row(for: entry)
                    grouped[row.substance, default: []].append(row)
                }
                substanceGroups = grouped.sorted { $0.value.count > $1.value.count }
                    .map { (name: $0.key, rows: $0.value) }

            case .category:
                var grouped: [SubstanceCategory: [JournalEntryRow]] = [:]
                for entry in result {
                    let id = entry.persistentModelID
                    grouped[derived[id]?.category ?? .other, default: []].append(row(for: entry))
                }
                categoryGroups = SubstanceCategory.allCases.compactMap { cat in
                    guard let rows = grouped[cat], !rows.isEmpty else { return nil }
                    return (category: cat, rows: rows)
                }
            }
        }
    }

    /// `entries` under the facets and Hidden Classes; the search is applied
    /// after, on what is left.
    private func filteredEntries(
        entries: [DoseEntry],
        filterSubstances: Set<String>,
        filterTags: Set<String>,
        filterCategories: Set<SubstanceCategory>,
        filterRoutes: Set<RouteOfAdministration>,
        hiddenCategories: Set<SubstanceCategory>,
    ) -> [DoseEntry] {
        var result = entries

        // A hidden class never shows, whatever the facets select. An entry
        // not resolved yet waits for its category rather than flashing in.
        if !hiddenCategories.isEmpty {
            result = result.filter { entry in
                guard let category = derived[entry.persistentModelID]?.category else { return false }
                return !JournalVisibility.hides(entry, category: category, hiding: hiddenCategories)
            }
        }

        // Within a facet the selected values OR together (any matching substance
        // or tag); across facets they AND (must match substance *and* category
        // *and* tag *and* route).
        if !filterSubstances.isEmpty {
            let selected = Set(filterSubstances.map { $0.lowercased() })
            result = result.filter { entry in
                let title = derived[entry.persistentModelID]?.title ?? entry.substance
                return selected.contains(title.lowercased())
            }
        }

        if !filterTags.isEmpty {
            result = result.filter { entry in
                entry.tags.contains(where: filterTags.contains)
            }
        }

        if !filterRoutes.isEmpty {
            result = result.filter { filterRoutes.contains($0.route) }
        }

        if !filterCategories.isEmpty {
            result = result.filter { entry in
                guard let category = derived[entry.persistentModelID]?.category else { return false }
                return filterCategories.contains(category)
            }
        }

        return result
    }

    // MARK: - Search

    /// Whether a dose matches `query`: `#tag` reads its tags alone; any other
    /// query its stored, canonical or resolved name, its product, its notes
    /// and its tags. `nil` when the query asks for nothing ("#" alone).
    private func doseMatcher(for query: String) -> ((DoseEntry) -> Bool)? {
        if query.hasPrefix("#") {
            let tagQuery = String(query.dropFirst()).lowercased()
            guard !tagQuery.isEmpty else { return nil }
            return { entry in entry.tags.contains { $0.localizedCaseInsensitiveContains(tagQuery) } }
        }
        // The stored name alone misses what the user sees: a Dexamfetamine
        // dose is stored as Amphetamine with isomer D, and a UK
        // Paracetamol dose as Acetaminophen.
        let name = SubstanceNameQuery(query)
        let canonical = LocalizedSubstanceName.canonicalName(matching: query)
        let productKey = EffectSubstanceCatalog.profileKey(query)
        let derived = self.derived
        return { entry in
            entry.substance == canonical || name.matches(entry.substance) ||
                (derived[entry.persistentModelID].map { name.matches($0.title) } ?? false) ||
                (entry.productName.map { name.matches($0) || EffectSubstanceCatalog.profileKey($0) == productKey } ?? false) ||
                (entry.notes?.localizedCaseInsensitiveContains(query) ?? false) ||
                entry.tags.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// The Search tab's journal search, over `pool`: a session matches when one
    /// of its doses does, when its title, its summary or one of its notes holds
    /// the query, or when the journal day it opens on falls on the dates the
    /// query names (``JournalDateQuery``), and it comes back with every dose
    /// `pool` holds of it, so its card lists all it held. A dose in no session
    /// matches by itself and by its own day. A `#tag` query reads doses' tags
    /// alone.
    private func wholeSessions(
        in pool: [DoseEntry],
        matching query: String,
        doses matches: (DoseEntry) -> Bool,
        revision: Int,
        dayBoundaryHour: Int,
        calendar: Calendar,
    ) -> [DoseEntry] {
        let words = query.hasPrefix("#") ? "" : query.trimmingCharacters(in: .whitespacesAndNewlines)
        let dates = words.isEmpty ? nil : dateQuery(for: words, calendar: calendar)
        let notes = words.isEmpty ? [:] : noteText(in: pool.first?.modelContext, revision: revision)

        func wordsMatch(_ session: Session, key: PersistentIdentifier) -> Bool {
            guard !words.isEmpty else { return false }
            if session.title?.localizedCaseInsensitiveContains(words) == true { return true }
            if session.note?.localizedCaseInsensitiveContains(words) == true { return true }
            return notes[key]?.contains { $0.localizedCaseInsensitiveContains(words) } ?? false
        }
        /// Whether the journal day `entry` falls in, the one its card sits
        /// under when it opens its session, is on the query's dates.
        func dateMatches(_ entry: DoseEntry) -> Bool {
            guard let dates else { return false }
            let day = calendar.journalDay(for: entry.timestamp, loggedIn: entry.timeZoneIdentifier, boundaryHour: dayBoundaryHour)
            return dates.contains(journalDay: day, in: calendar)
        }

        var verdicts: [PersistentIdentifier: Bool] = [:]
        var opening: [PersistentIdentifier: DoseEntry] = [:]
        for entry in pool {
            guard let session = entry.session else { continue }
            let key = session.persistentModelID
            if dates != nil, opening[key].map({ entry.timestamp < $0.timestamp }) ?? true {
                opening[key] = entry
            }
            if verdicts[key] == true { continue }
            if matches(entry) {
                verdicts[key] = true
            } else if verdicts[key] == nil {
                verdicts[key] = wordsMatch(session, key: key)
            }
        }
        for (key, entry) in opening where verdicts[key] != true && dateMatches(entry) {
            verdicts[key] = true
        }
        return pool.filter { entry in
            if let session = entry.session { return verdicts[session.persistentModelID] == true }
            return matches(entry) || dateMatches(entry)
        }
    }

    /// The last query read as dates, under the locale it was read in.
    @ObservationIgnored private var parsedDates: (text: String, locale: String, dates: JournalDateQuery?)?

    /// `text` read as dates, once per query: a regroup for the same query
    /// (the Day window growing, the derive landing) reads it from here.
    private func dateQuery(for text: String, calendar: Calendar) -> JournalDateQuery? {
        let locale = AppLanguageRuntime.locale
        if let parsedDates, parsedDates.text == text, parsedDates.locale == locale.identifier {
            return parsedDates.dates
        }
        let dates = JournalDateQuery(text, locale: locale, calendar: calendar)
        parsedDates = (text, locale.identifier, dates)
        return dates
    }

    /// The text of every session note in one store, by session.
    private struct NoteText {
        weak var context: ModelContext?
        let revision: Int
        let text: [PersistentIdentifier: [String]]
    }

    @ObservationIgnored private var noteTextCache: NoteText?

    /// Every session note's text in `context`'s store, by session, read in
    /// one fetch per dose-log revision (every note edit bumps it). Read from
    /// each session instead, the notes fault in one session at a time.
    private func noteText(in context: ModelContext?, revision: Int) -> [PersistentIdentifier: [String]] {
        guard let context else { return [:] }
        if let noteTextCache, noteTextCache.context === context, noteTextCache.revision == revision {
            return noteTextCache.text
        }
        var text: [PersistentIdentifier: [String]] = [:]
        for note in (try? context.fetch(FetchDescriptor<SessionNote>())) ?? [] where !note.isGone && !note.text.isEmpty {
            guard let session = note.session else { continue }
            text[session.persistentModelID, default: []].append(note.text)
        }
        noteTextCache = NoteText(context: context, revision: revision, text: text)
        return text
    }
}
