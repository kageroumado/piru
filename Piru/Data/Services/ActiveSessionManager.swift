import Foundation
import SwiftData

/// Tracks which substances are currently active (being metabolized),
/// independent of whether the iOS Live Activity widget is running.
///
/// This is the source of truth for the tab bar session accessory.
/// `LiveActivityManager` reads from this manager for Live Activity updates.
@MainActor
@Observable
final class ActiveSessionManager {
    private enum Limits {
        /// How many sessions ``ActiveSessionManager/currentSession(in:)`` reads at a time.
        static let sessionPage = 8
    }

    static let shared = ActiveSessionManager()

    /// One tracked dose: its snapshot, the duration it is modeled over, and its color.
    typealias Tracked = (snapshot: DoseSnapshot, duration: DurationProfile?, tint: P3Color)

    private(set) var activeEntries: [Tracked] = [] {
        didSet {
            statesMemo = nil
            // Clearing a session that tracks nothing changes nothing the Live
            // Timeline widget draws: a profile switch does it on its way to a
            // journal whose session is recovered a moment later.
            if !(oldValue.isEmpty && activeEntries.isEmpty) {
                TimelineWidgetCacheWriter.shared.sessionChanged()
            }
        }
    }
    /// Substance → color, refreshed alongside `activeEntries`. `private(set)`
    /// like its siblings so an external write can't invalidate accessory
    /// consumers out from under the manager (all writers are internal).
    private(set) var cachedColorMap: [String: P3Color] = [:] {
        didSet {
            statesMemo = nil
            if !activeEntries.isEmpty { TimelineWidgetCacheWriter.shared.sessionChanged() }
        }
    }

    /// ``activeSubstanceStates`` for the current `activeEntries` × `cachedColorMap`
    /// × body weight. Building the states runs a library resolve and a
    /// zero-order-kinetics DB read per active dose, and the journal list reads
    /// the property once per body pass — so it is built once per change, not
    /// per pass. Cleared by the two `didSet`s above; the weight is part of the
    /// key because it feeds the states and has its own store.
    @ObservationIgnored private var statesMemo: (weightKg: Double, states: [ActiveSubstanceState])?

    private var pruneTask: Task<Void, Never>?

    private init() {}

    // MARK: - Writes

    /// Sets ``activeEntries`` when `entries` differ from it, and says whether
    /// they did. A write of the same list would still tell every observer it
    /// changed and drop the states memo.
    @discardableResult
    private func setActiveEntries(_ entries: [Tracked]) -> Bool {
        let same = entries.count == activeEntries.count && zip(entries, activeEntries).allSatisfy { new, old in
            new.snapshot == old.snapshot && new.duration == old.duration && new.tint == old.tint
        }
        if !same { activeEntries = entries }
        return !same
    }

    /// Sets ``cachedColorMap`` when `colorMap` differs from it, for the same
    /// reason, and says whether it did.
    @discardableResult
    private func setColorMap(_ colorMap: [String: P3Color]) -> Bool {
        guard colorMap != cachedColorMap else { return false }
        cachedColorMap = colorMap
        return true
    }

    // MARK: - Computed State

    /// Whether any tracked dose has started and is still within its duration
    /// window. A dose logged for later is tracked but counts only once its time comes.
    var hasActiveSession: Bool {
        let now = DebugClock.now
        return activeEntries.contains { item in
            guard let end = Self.activeEndDate(for: item), item.snapshot.timestamp <= now else { return false }
            return now <= end
        }
    }

    /// The session the newest still-running dose belongs to, read from
    /// `context` (the active profile's store), or `nil` with nothing running.
    /// A dose planned for later today is tracked but not running yet, so it
    /// never makes its session the live one.
    func liveSession(in context: ModelContext) -> Session? {
        let now = DebugClock.now
        let running = activeEntries.filter { item in
            guard let end = Self.activeEndDate(for: item), item.snapshot.timestamp <= now else { return false }
            return now <= end
        }
        let ids = running.sorted { $0.snapshot.timestamp > $1.snapshot.timestamp }.compactMap(\.snapshot.id)
        guard !ids.isEmpty else { return nil }
        let descriptor = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { ids.contains($0.id) },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        )
        return (try? context.fetch(descriptor))?.lazy.compactMap(\.session).first
    }

    /// The session "open the current session" means — the accessory pill, the
    /// `piru://day` link, the Mac sidebar's session row and the Add Note
    /// shortcut all resolve through here: the live session, else the latest one
    /// that has started and holds a dose. A session planned for later never
    /// qualifies, however late its start.
    func currentSession(in context: ModelContext) -> Session? {
        if let live = liveSession(in: context) { return live }
        let now = DebugClock.now
        var descriptor = FetchDescriptor<Session>(
            predicate: #Predicate { $0.startDate <= now },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)],
        )
        // A session whose doses were all deleted stays as a row, so the latest sessions are read
        // a page at a time until one holds a dose.
        descriptor.fetchLimit = Limits.sessionPage
        while let page = try? context.fetch(descriptor), !page.isEmpty {
            if let session = page.first(where: { !$0.orderedDoses.isEmpty }) { return session }
            descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
        }
        return nil
    }

    /// Active substance states for UI display (e.g. session accessory view):
    /// the doses that have started. One logged for later joins at its time.
    var activeSubstanceStates: [ActiveSubstanceState] {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let tracked: [ActiveSubstanceState]
        if let statesMemo, statesMemo.weightKg == weightKg {
            tracked = statesMemo.states
        } else {
            tracked = buildSubstanceStates(colorMap: cachedColorMap)
            statesMemo = (weightKg, tracked)
        }
        let now = DebugClock.now
        return tracked.filter { $0.doseTimestamp <= now }
    }

    // MARK: - Session Recovery

    /// Recover an active session on app launch.
    ///
    /// **SwiftData is authoritative.** The store is checked first; the Live
    /// Activity is only a fallback for when the store yields nothing, and it is
    /// a lossy one: its snapshots carry no `DoseEntry.id` (so
    /// `removeDose`/`updateDose` degrade to substance + timestamp matching) and
    /// no resolved ``DoseTitle``. An `.ended` activity's state is frozen at the
    /// moment it ended, so consulting it unconditionally would resurrect the
    /// same long-dead dose list on every cold launch. See
    /// ``LiveActivityManager/recoverEntriesFromActivity()``.
    func recoverSession(container: ModelContainer) {
        guard activeEntries.isEmpty else { return }
        defer {
            // A Live Activity that outlived the process has had no update
            // source since it was pushed; give it the recovered session now.
            LiveActivityManager.shared.resumeIfRunning()
        }

        if recoverFromStore(container: container) { return }

        // Nothing in the store — fall back to a running Live Activity, which
        // shows the person's own session, never the demo journal's.
        guard !container.isDemoJournal,
              let recoveredEntries = LiveActivityManager.shared.recoverEntriesFromActivity() else { return }
        activeEntries = recoveredEntries
        pruneCompleted()
    }

    /// Rebuild the live session from SwiftData after an external store change
    /// such as a sync merge. Replaces tracked entries even when a session is
    /// already active, clears them when no live doses remain, updates a running
    /// Live Activity, and syncs the Live Timeline widget cache.
    func refreshFromStore(container: ModelContainer) {
        guard let fetched = fetchStoreState(container: container) else { return }

        let hadEntries = !activeEntries.isEmpty
        let colorChanged = setColorMap(fetched.colorMap)
        let entriesChanged = setActiveEntries(fetched.active)

        if activeEntries.isEmpty {
            pruneTask?.cancel()
            pruneTask = nil
            if hadEntries || LiveActivityManager.shared.isLiveActivityRunning {
                LiveActivityManager.shared.sessionCleared()
            }
        } else {
            scheduleNextPrune()
            if entriesChanged || colorChanged, LiveActivityManager.shared.isLiveActivityRunning {
                LiveActivityManager.shared.sessionDidChange()
            }
        }

        TimelineWidgetCacheWriter.shared.sync()
    }

    /// Rebuild the live session from SwiftData. Returns whether any dose was
    /// recovered, so the caller knows if the Live Activity fallback is needed.
    private func recoverFromStore(container: ModelContainer) -> Bool {
        guard let fetched = fetchStoreState(container: container), fetched.fetchedAny else { return false }
        setColorMap(fetched.colorMap)
        setActiveEntries(fetched.active)
        scheduleNextPrune()
        // The fetch found doses even if every one had run out (or carries no
        // curve): still a successful read of the authoritative source, so skip
        // the Live Activity fallback.
        return true
    }

    /// Read all doses inside the active-timeline window from SwiftData and keep
    /// the ones that are still running or scheduled for later today. Returns
    /// `nil` only when the store fetch itself fails.
    private func fetchStoreState(
        container: ModelContainer,
    ) -> (fetchedAny: Bool, active: [Tracked], colorMap: [String: P3Color])? {
        let context = ModelContext(container)
        // Look back exactly as far as a dose can still be drawing a curve.
        // ``Substance/maxAcuteTimelineMinutes`` is the hard ceiling on any
        // timeline duration, so this window provably contains every dose that
        // could still be active — which is what lets the store be authoritative
        // over the Live Activity rather than merely a fallback.
        // The forward bound keeps today's deliberately future-dated doses.
        let now = DebugClock.now
        let lookbackStart = now.addingTimeInterval(-Substance.maxAcuteTimelineMinutes * 60)
        // Calendar day math, not +86_400 s: a DST transition makes the day 23 or
        // 25 hours long, and a fixed-seconds bound would clip or leak an hour.
        let dayStart = Calendar.current.sessionDayStart(for: now)
        let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        let descriptor = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { entry in
                entry.timestamp >= lookbackStart && entry.timestamp < endOfDay
            },
            sortBy: [SortDescriptor(\.timestamp)],
        )

        guard let entries = try? context.fetch(descriptor) else { return nil }

        let colorDescriptor = FetchDescriptor<SubstanceColor>()
        let colors = (try? context.fetch(colorDescriptor)) ?? []
        let colorMap = Self.buildColorMap(from: colors)

        let active: [Tracked] = entries.compactMap { entry in
            let snapshot = DoseSnapshot(entry: entry)
            let matchedSubstance = SubstanceLibrary.lookup(snapshot.substance)
            let duration = Self.resolveDuration(substance: matchedSubstance, entry: entry)
            let tint = colorMap[snapshot.substance.lowercased()] ?? SubstancePalette.fallback(for: snapshot.substance)
            let candidate: Tracked = (snapshot: snapshot, duration: duration, tint: tint)
            guard let endTime = Self.activeEndDate(for: candidate), now <= endTime else { return nil }
            return candidate
        }

        return (fetchedAny: !entries.isEmpty, active: active, colorMap: colorMap)
    }

    // MARK: - Add / Remove

    func addDose(
        entry: DoseEntry,
        substance: Substance?,
        tint: P3Color,
        allColors: [SubstanceColor],
    ) {
        let snapshot = DoseSnapshot(entry: entry)
        let duration = Self.resolveDuration(substance: substance, entry: entry)
        activeEntries.append((snapshot: snapshot, duration: duration, tint: tint))
        setColorMap(Self.buildColorMap(from: allColors))

        pruneCompleted()

        if !activeEntries.isEmpty {
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    func addDoses(
        entries: [(entry: DoseEntry, substance: Substance?)],
        allColors: [SubstanceColor],
    ) {
        let colorMap = Self.buildColorMap(from: allColors)
        setColorMap(colorMap)

        let now = DebugClock.now
        var addedAny = false
        for (entry, substance) in entries {
            let snapshot = DoseSnapshot(entry: entry)
            let tint = colorMap[snapshot.substance.lowercased()] ?? SubstancePalette.fallback(for: snapshot.substance)
            let duration = Self.resolveDuration(substance: substance, entry: entry)
            let candidate = (snapshot: snapshot, duration: duration, tint: tint)
            // Backfilled past-day doses whose window has already closed never
            // join the active list or trigger a Live Activity refresh.
            guard let endTime = Self.activeEndDate(for: candidate), now <= endTime else { continue }
            activeEntries.append(candidate)
            addedAny = true
        }
        guard addedAny else { return }

        pruneCompleted()

        if !activeEntries.isEmpty {
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Remove a tracked dose, matched by its stable `id`. The substance name +
    /// timestamp serve only the fallback for snapshots recovered from a running
    /// Live Activity, which carry no id (see ``DoseSnapshot/id``).
    func removeDose(
        id: UUID,
        substanceName: String,
        timestamp: Date,
        allColors: [SubstanceColor],
    ) {
        let kept = activeEntries.filter { item in
            if let snapshotID = item.snapshot.id {
                return snapshotID != id
            }
            return item.snapshot.substance != substanceName ||
                abs(item.snapshot.timestamp.timeIntervalSince(timestamp)) >= 1
        }
        let colorMap = Self.buildColorMap(from: allColors)
        // A dose the session no longer tracks changes nothing it shows.
        guard kept.count < activeEntries.count || colorMap != cachedColorMap else { return }
        setActiveEntries(kept)
        setColorMap(colorMap)

        if activeEntries.isEmpty {
            pruneTask?.cancel()
            pruneTask = nil
            LiveActivityManager.shared.sessionCleared()
        } else {
            scheduleNextPrune()
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Update a tracked dose after the user edits its `DoseEntry`.
    ///
    /// The dose is matched by the entry's stable `id`, which survives edits to
    /// every field. The pre-edit name and timestamp are the fallback for
    /// snapshots recovered from a Live Activity, which carry no id (see
    /// ``DoseSnapshot/id``). With no match (an expired, pruned dose edited back
    /// into an active window) the refreshed snapshot is appended. Newly expired
    /// results are pruned, so the accessory and Live Activity stay in sync with
    /// SwiftData.
    func updateDose(
        previousSubstanceName: String,
        previousTimestamp: Date,
        entry: DoseEntry,
        substance: Substance?,
        tint: P3Color,
        allColors: [SubstanceColor],
    ) {
        let colorMap = Self.buildColorMap(from: allColors)
        setColorMap(colorMap)

        let snapshot = DoseSnapshot(entry: entry)
        let duration = Self.resolveDuration(substance: substance, entry: entry)
        let tint = colorMap[snapshot.substance.lowercased()] ?? tint
        let updated = (snapshot: snapshot, duration: duration, tint: tint)

        if let index = activeEntries.firstIndex(where: { item in
            if let snapshotID = item.snapshot.id {
                return snapshotID == entry.id
            }
            return item.snapshot.substance == previousSubstanceName &&
                abs(item.snapshot.timestamp.timeIntervalSince(previousTimestamp)) < 1
        }) {
            var entries = activeEntries
            entries[index] = updated
            setActiveEntries(entries)
        } else {
            activeEntries.append(updated)
        }

        pruneCompleted()

        if activeEntries.isEmpty {
            pruneTask?.cancel()
            pruneTask = nil
            LiveActivityManager.shared.sessionCleared()
        } else {
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Rebuild session from a set of existing day entries (e.g. after restart from SessionDetailView).
    func restartFromEntries(
        _ doseEntries: [DoseEntry],
        allColors: [SubstanceColor],
    ) {
        let colorMap = Self.buildColorMap(from: allColors)
        setColorMap(colorMap)

        setActiveEntries(doseEntries.map { entry in
            let snapshot = DoseSnapshot(entry: entry)
            let matchedSubstance = SubstanceLibrary.lookup(snapshot.substance)
            let duration = Self.resolveDuration(substance: matchedSubstance, entry: entry)
            let tint = colorMap[snapshot.substance.lowercased()] ?? SubstancePalette.fallback(for: snapshot.substance)
            return (snapshot: snapshot, duration: duration, tint: tint)
        })

        pruneCompleted()
    }

    /// Prune expired entries and stop timer if empty. Call on scene phase changes.
    func refresh() {
        pruneCompleted()
    }

    /// Re-read `SubstanceColor` records and patch every active entry's stored
    /// `tint` (plus `cachedColorMap`) so newly-picked colors are reflected
    /// in the live activity and bottom session accessory without waiting for
    /// the next `addDose` call. Used by `SubstanceColorStore` after a color
    /// changes for a substance that already has a tracked dose.
    func applyColorUpdates(allColors: [SubstanceColor]) {
        let colorMap = Self.buildColorMap(from: allColors)
        let recolored = setColorMap(colorMap)
        let retinted = setActiveEntries(activeEntries.map { item in
            let newTint = colorMap[item.snapshot.substance.lowercased()] ?? item.tint
            return (snapshot: item.snapshot, duration: item.duration, tint: newTint)
        })
        if recolored || retinted, !activeEntries.isEmpty {
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Update tracked live-session snapshots after a custom substance or med is
    /// renamed, preserving every entry's dose, timing, and color.
    func renameSubstance(from oldName: String, to newName: String, allColors: [SubstanceColor]) {
        let colorMap = Self.buildColorMap(from: allColors)
        setColorMap(colorMap)
        var changed = false
        let renamed = activeEntries.map { item in
            guard item.snapshot.substance.caseInsensitiveCompare(oldName) == .orderedSame else { return item }
            changed = true
            let renamedTitle = item.snapshot.title.caseInsensitiveCompare(oldName) == .orderedSame
                ? newName
                : item.snapshot.title
            let snapshot = DoseSnapshot(
                id: item.snapshot.id,
                substance: newName,
                amount: item.snapshot.amount,
                unit: item.snapshot.unit,
                route: item.snapshot.route,
                timestamp: item.snapshot.timestamp,
                endTime: item.snapshot.endTime,
                title: renamedTitle,
                effectCourse: item.snapshot.effectCourse,
            )
            let newTint = colorMap[newName.lowercased()] ?? item.tint
            return (snapshot: snapshot, duration: item.duration, tint: newTint)
        }
        if changed {
            activeEntries = renamed
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Make each tracked dose's snapshot again from its `DoseEntry` in
    /// `context`, keeping its duration and color, so its title follows a
    /// setting it was resolved under: Library Mode (a name or its local
    /// brand), English Substance Names and the app's language. A snapshot
    /// recovered from a Live Activity names no entry and keeps its title.
    func retitle(in context: ModelContext) {
        let ids = activeEntries.compactMap(\.snapshot.id)
        guard !ids.isEmpty else { return }
        let descriptor = FetchDescriptor<DoseEntry>(predicate: #Predicate { ids.contains($0.id) })
        guard let fetched = try? context.fetch(descriptor) else { return }
        let entries = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        let retitled = activeEntries.map { item in
            guard let id = item.snapshot.id, let entry = entries[id] else { return item }
            let snapshot = DoseSnapshot(entry: entry)
            if snapshot.title != item.snapshot.title { changed = true }
            return (snapshot: snapshot, duration: item.duration, tint: item.tint)
        }
        guard changed else { return }
        activeEntries = retitled
        LiveActivityManager.shared.sessionDidChange()
    }

    /// Clear all tracked entries (e.g. when user explicitly ends session).
    func clearSession() {
        if !activeEntries.isEmpty { activeEntries.removeAll() }
        pruneTask?.cancel()
        pruneTask = nil
    }

    // MARK: - State Building

    func buildSubstanceStates(colorMap: [String: P3Color]) -> [ActiveSubstanceState] {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        return activeEntries.compactMap { item in
            let tint = colorMap[item.snapshot.substance.lowercased()] ?? item.tint
            let substance = SubstanceLibrary.lookup(item.snapshot.substance)
            let intensity = ActiveSubstanceState.computeDoseIntensity(
                dose: substance?.quantity(item.snapshot.amount, unit: item.snapshot.unit),
                ladder: substance?.scalingLadder(for: item.snapshot.route),
            )
            let state = ActiveSubstanceState(
                // The snapshot's resolved title (the brand as logged), never the
                // canonical substance name.
                name: item.snapshot.title,
                canonicalName: substance?.name ?? item.snapshot.substance,
                tint: tint,
                timestamp: item.snapshot.timestamp,
                amount: item.snapshot.amount,
                unit: item.snapshot.unit,
                routeDisplayName: item.snapshot.route.displayName,
                duration: item.duration,
                category: substance?.category,
                doseIntensity: intensity,
                weightKg: weightKg,
                zeroOrderKinetics: substance.flatMap {
                    SubstanceStore.shared.zeroOrderKinetics(forSubstanceName: $0.name, weightKg: weightKg)
                },
                consumptionDurationMinutes: item.snapshot.consumptionDurationMinutes,
            )
            // The measured course of an extended-release product, as the timeline draws it.
            guard let state, let course = item.snapshot.effectCourse else { return state }
            return state.following(course)
        }
    }

    #if os(iOS)
        func buildContentState(colorMap: [String: P3Color]) -> PiruActivityAttributes.ContentState {
            PiruActivityAttributes.ContentState(
                activeSubstances: buildSubstanceStates(colorMap: colorMap),
                lastUpdated: DebugClock.now,
            )
        }
    #endif

    // MARK: - Private

    static func resolveDuration(substance: Substance?, entry: DoseEntry) -> DurationProfile? {
        // A depot administration (an injectable ester; a formulation flagged depot)
        // is not acutely active — it releases over days-to-weeks — so it opens no
        // live-session window and never appears in the dock accessory with an acute
        // countdown. It is "just there," tracked by the Injection Levels tool and the
        // body-load readout, not the quick-log dock. See PKResolver.isDepot.
        if PKResolver.isDepot(entry: entry) { return nil }
        // A named ER product (Concerta, Adderall XR) opens its active-session window
        // from its own authored envelope rather than getting no window at all, or from
        // its measured effect course when a classroom study measured one.
        if let productDuration = entry.productDuration {
            if entry.productEffectCourse != nil,
               let state = ActiveSubstanceState.from(entry: entry, substance: substance, tint: .neutral) {
                return DurationProfile(fromState: state)
            }
            return entry.applyingMeal(to: productDuration)
        }
        return entry.applyingMeal(
            to: resolveDuration(substance: substance, route: entry.route, namesUnmodeledForm: entry.namesUnmodeledForm),
        )
    }

    static func resolveDuration(
        substance: Substance?,
        route: RouteOfAdministration,
        namesUnmodeledForm: Bool,
    ) -> DurationProfile? {
        // A dose naming a form we don't model gets no window at all, matching the
        // timeline. The base profile is the wrong answer here in a way that shows:
        // a Concerta dose would open an active session counting down Ritalin's
        // ~3h24m, and the accessory would say so to the minute.
        guard !namesUnmodeledForm else { return nil }
        // `timelineDuration` (not `resolveDuration`) so a long-acting maintenance
        // med — bupropion, an SSRI, a weekly GLP-1 — never spawns a multi-day
        // "active session" with a flat countdown in the tab-bar accessory.
        return substance?.timelineDuration(for: route)
    }

    static func buildColorMap(from allColors: [SubstanceColor]) -> [String: P3Color] {
        allColors.tintMap
    }

    /// Drop everything this manager can no longer speak for: doses that have run
    /// out, and doses that never had a curve to run out of.
    ///
    /// The `nil` duration case is **membership, not expiry**. A durationless dose
    /// is one ``resolveDuration(substance:entry:)`` declined to model: a
    /// substance with no acute curve on any route (supplements like Omega-3), or
    /// a dose naming an unmodeled release form. Keeping it would open an "active
    /// session" counting down a curve the app has deliberately refused to draw.
    /// The journal still renders those doses — as a timestamp marker, and in the
    /// body-load readout — because the timeline is a wider claim than the live
    /// session accessory this drives.
    ///
    /// "Long-acting" alone does **not** mean durationless: memantine's winning
    /// source resolves a real ~18 h profile, inside
    /// ``Substance/maxAcuteTimelineMinutes``, so it is a legitimate member.
    ///
    /// Expiry is the one way a dose leaves the session without a user action,
    /// so this is also where the Live Activity learns the session shrank or
    /// ended. Without that push the activity keeps the last state it was
    /// given: a curve that has run its course stays on the Lock Screen, still
    /// labeled with the phase it was in when the app was last awake, until the
    /// user swipes it away or ActivityKit expires it hours later.
    /// When a tracked dose's acute window finishes, extending by any
    /// flat-rate consumption span.
    private static func activeEndDate(
        for item: (snapshot: DoseSnapshot, duration: DurationProfile?, tint: P3Color),
    ) -> Date? {
        guard let duration = item.duration else { return nil }
        let extra = item.snapshot.consumptionDurationMinutes ?? 0
        return item.snapshot.timestamp.addingTimeInterval((duration.estimatedTotalMinutes + extra) * 60)
    }

    private func pruneCompleted() {
        let now = DebugClock.now
        let kept = activeEntries.filter { item in
            guard let endTime = Self.activeEndDate(for: item) else { return false }
            return now <= endTime
        }
        let pruned = kept.count < activeEntries.count
        if pruned { activeEntries = kept }
        scheduleNextPrune()

        guard pruned else { return }
        if activeEntries.isEmpty {
            LiveActivityManager.shared.sessionCleared()
        } else {
            LiveActivityManager.shared.sessionDidChange()
        }
    }

    /// Sleep until the next dose starts or expires, then prune and re-schedule.
    /// Reassigning `activeEntries` on waking is what tells its observers that a
    /// dose logged for later has started: nothing else changes at that moment.
    private func scheduleNextPrune() {
        pruneTask?.cancel()
        pruneTask = nil
        guard DebugClock.override == nil else { return }

        let now = DebugClock.now
        guard let nextChange = activeEntries.compactMap({ item -> Date? in
            guard let end = Self.activeEndDate(for: item) else { return nil }
            let start = item.snapshot.timestamp
            if start > now { return start }
            return end > now ? end : nil
        }).min() else { return }

        let delay = nextChange.timeIntervalSince(now)
        pruneTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            activeEntries = activeEntries
            pruneCompleted()
        }
    }
}
