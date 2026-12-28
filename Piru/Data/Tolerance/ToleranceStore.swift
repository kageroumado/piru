import AsyncAlgorithms
import Foundation
import SwiftData

/// Owns the user's **per-target tolerance state**, recomputed by replaying the dose log through
/// ``PDModel``.
///
/// ## Why replay, not increment
/// Tolerance is computed by *integrating the whole dose log* on demand (like
/// ``ActiveSubstanceCalculator``), not by mutating a running value per dose. That makes it
/// deterministic and trivially testable (the gate is literally a replay of a synthetic log), immune
/// to out-of-order edits/back-dated doses, and free of drift. The persisted ``ToleranceState`` rows
/// are a *cache* of the latest replay so the UI/widget can read a current number without re-walking
/// history.
///
/// ## SwiftData isolation gotchas (carried over from `UserProfileStore`)
/// The `ModelContainer`/`ModelContext` are held ``ObservationIgnored`` — storing a SwiftData type as
/// an observation-tracked property of an `@Observable` drags in `_SwiftData_SwiftUI` and traps on
/// mutate. Views observe the plain ``states`` dictionary instead. The store also **retains its
/// container** (a `ModelContext` does not), or inserts trap on an orphaned container.
@Observable
@MainActor
final class ToleranceStore {
    static let shared = ToleranceStore()

    /// Current per-class tolerance snapshot, keyed by mechanism class. Observation-tracked; views read
    /// this. One entry per engaged class (aggregating all of that class's targets).
    private(set) var states: [ReceptorClasses.ReceptorClass: ClassTolerance] = [:]

    /// Logged substances inside the window that engaged a tolerance-bearing mechanism but could not be
    /// modeled (missing PK / Kᵢ — ``PharmacologyParameters/canComputeOccupancy`` false). Surfaced by the
    /// UI as an honest "can't predict yet" state so a class never silently reads as rested (the
    /// heavy-kratom → "Opioids: nearly recovered" safety trap). Observation-tracked.
    private(set) var incompleteDataSubstances: [String] = []

    /// Per-substance **"alone" tolerance**: each logged substance replayed through the engine using
    /// *only its own doses*, so the per-substance view can show what that substance alone contributes to
    /// each mechanism (MDMA's own DAT/NET share, not the amphetamine that dominates the joint class
    /// number). Keyed by logged substance name → its alone per-class snapshot. Populated **lazily** by
    /// ``recomputePerSubstance(from:now:)`` only while the per-substance view is shown. Because the
    /// class combination is non-linear (`1 − ∏(1−occ)`), these do **not** sum to the joint ``states``.
    private(set) var perSubstanceStates: [String: [ReceptorClasses.ReceptorClass: ClassTolerance]] = [:]
    @ObservationIgnored private var perSubstanceSignature: String?
    /// The dose log and weight behind ``perSubstanceStates`` (``logKey(entries:weightKg:now:)``), so a
    /// projection seeds from them only when they were replayed from the log it projects.
    @ObservationIgnored private var perSubstanceLogKey: String?

    /// Per-class **forward projection** of the tolerance curve when a scheduled My Meds item feeds the
    /// class: the trajectory with its future doses kept coming across the chart window, instead of the
    /// default "nothing more is logged" decay. Keyed by mechanism class; a class with no scheduled
    /// contributor has no entry (its card stays the decay-only curve). Populated lazily by
    /// ``recomputeProjections(from:scheduledMeds:now:)`` while the tool is shown; off-main.
    private(set) var projections: [ReceptorClasses.ReceptorClass: ToleranceProjection] = [:]
    /// Per-substance forward projections, keyed by logged substance name → its scheduled classes, for the
    /// By-substance view. Only a substance that is itself a scheduled med appears.
    private(set) var perSubstanceProjections: [String: [ReceptorClasses.ReceptorClass: ToleranceProjection]] = [:]
    /// The log, weight, hour and schedule behind ``projections`` and behind ``perSubstanceProjections``.
    @ObservationIgnored private var projectionSignature: String?
    @ObservationIgnored private var perSubstanceProjectionSignature: String?

    /// Signature of the inputs behind the current ``states`` (dose-log content + body weight + an hourly
    /// time bucket). A repeat ``recompute(from:now:)`` with the same signature is a no-op, so re-opening
    /// the tool or returning to it serves the warm snapshot instead of replaying the whole log again.
    @ObservationIgnored private var lastSignature: String?
    /// The dose log and weight behind ``states``, without the hour: what a projection checks before it
    /// seeds from them.
    @ObservationIgnored private var stateLogKey: String?

    /// The pharmacology last read by ``parameters(for:alsoResolving:)``: the names it was read for (the
    /// class representatives among them), the source order, and the read itself, which a caller that
    /// arrives while it is still running awaits rather than starting a second.
    private struct ParametersMemo {
        let names: Set<String>
        let sourceOrder: [String]
        let read: Task<[String: PharmacologyParameters], Never>
    }

    @ObservationIgnored private var parametersMemo: ParametersMemo?

    /// The shared dose log as replay snapshots, with the store, the log revision and the cutoff it
    /// was read for.
    private struct LogSnapshotMemo {
        weak var context: ModelContext?
        let revision: Int
        let cutoff: Date
        let snapshots: [DoseSnapshot]
    }

    @ObservationIgnored private var logSnapshotMemo: LogSnapshotMemo?

    /// How many times this store has read pharmacology from the database. Tests read it to check
    /// that replays of one log share one read.
    @ObservationIgnored private(set) var parameterReadCount = 0

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var context: ModelContext?

    /// The `ModelContainer` configured at launch, for read-only historical queries.
    var activeContainer: ModelContainer? { container }

    /// Long-lived task that keeps ``states`` warm in the background: debounced recomputes driven by
    /// ``DoseLogService`` change ticks. App-lifetime; canceled only if ``configure(container:)`` re-runs.
    @ObservationIgnored private var backgroundRefreshTask: Task<Void, Never>?

    /// Lookback for the background-warmed snapshot fetch — the full tolerance window.
    @ObservationIgnored static let warmFetchLookbackDays = ToleranceReplay.defaultLookbackDays

    /// Public for the test seam; production uses ``shared``.
    init() {}

    // MARK: - Lifecycle

    /// Bind to the app's shared container, load the last cached snapshot, and start keeping the snapshot
    /// warm in the background. Call once at launch.
    func configure(container: ModelContainer) {
        self.container = container
        let context = ModelContext(container)
        self.context = context
        states = ToleranceStateCache.load(from: context)
        // Only the production singleton runs the background loop — a test-seam instance must not
        // race the production recompute over the same persisted snapshot.
        if self === Self.shared { startBackgroundRefresh() }
    }

    /// Subscribe to ``DoseLogService`` change ticks, debounce them (coalescing import bursts and rapid
    /// edits), and recompute off-main so the warm snapshot — read by the tool *and* the dose-entry
    /// cross-tolerance readout — is always fresh without any interactive path triggering a replay. An
    /// initial tick warms the cache at launch. The signature gate makes non-dose saves cheap no-ops.
    private func startBackgroundRefresh() {
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = Task { [weak self] in
            // Let the first paint settle before the initial replay: it resolves
            // pharmacology (pk + bindings) per dosed substance on the main actor,
            // which competed with launch rendering. The warm snapshot is only
            // read by the tool and the dose-entry readout, so a short delay is
            // invisible.
            try? await Task.sleep(for: .seconds(1.5))
            if Task.isCancelled { return }
            await self?.recomputeFromStore()
            let ticks = DoseLogService.shared.changeStream().debounce(for: .seconds(2))
            for await _ in ticks {
                if Task.isCancelled { return }
                await self?.recomputeFromStore()
            }
        }
    }

    /// Fetch the dose log as value snapshots on ``DatabaseActor`` and recompute.
    /// The fetch is explicitly off-main: a bare `Task` in this `@MainActor`
    /// class inherits the main actor, and a year of rows materialized there is
    /// a ~150 ms stall at launch and after every dose change. The signature
    /// gate inside ``recompute(snapshots:now:)`` skips redundant work.
    private func recomputeFromStore(now: Date = .now) async {
        guard let container else { return }
        let cutoff = now.addingTimeInterval(-Self.warmFetchLookbackDays * 86_400)
        let snapshots = await Self.fetchSnapshots(since: cutoff, container: container)
        await recompute(snapshots: snapshots, now: now)
    }

    /// One logged dose reduced to the fields the replay reads, so the fetch
    /// and the mapping can happen off the main actor.
    nonisolated struct DoseSnapshot: Sendable {
        let substance: String
        /// The amount as the replay doses it: the logged amount, or for a dose of one enantiomer the
        /// amount of the substance's default form that carries the same active moiety
        /// (``SubstanceModelDatabase/defaultFormEquivalent(name:isomer:)``).
        let dose: DoseQuantity
        let timestamp: Date
        var productName: String?
        var releaseForm: String?

        var replayDose: ToleranceReplay.SimDose {
            ToleranceReplay.SimDose(substance: substance, amountMg: ToleranceStore.replayMilligrams(dose, for: substance), timestamp: timestamp)
        }
    }

    /// Map snapshots into `SimDose` values on the main actor, attaching any
    /// authored ``ProductRelease`` (Concerta, Ritalin LA, Azstarys, …) from
    /// ``SubstanceStore``.
    static func replayDoses(from snapshots: [DoseSnapshot]) -> [ToleranceReplay.SimDose] {
        snapshots.map { snapshot in
            ToleranceReplay.SimDose(
                substance: snapshot.substance,
                amountMg: replayMilligrams(snapshot.dose, for: snapshot.substance),
                timestamp: snapshot.timestamp,
                release: DoseEntry.productRelease(named: snapshot.productName, releaseForm: snapshot.releaseForm),
            )
        }
    }

    /// Piru's curated Cannabis ladder records active THC mass as "mg THC".
    /// Accept that basis only when the modeled compound is THC; other qualified
    /// units (and counts such as puffs) still have no implicit mass conversion.
    nonisolated static func replayMilligrams(_ dose: DoseQuantity, for substance: String) -> Double? {
        if let milligrams = dose.milligrams { return milligrams }
        guard SubstanceStore.routePreparation(substance).name.caseInsensitiveCompare("THC") == .orderedSame else { return nil }
        return dose.value(in: "mg THC")
    }

    /// The replay's view of a dose log: every dose that carries a number. An
    /// unknown dose has no concentration to replay, so it is not in the log at
    /// all here — every entry point folds entries through this one function.
    /// The replay reads each substance's default-form pharmacology, so 10 mg of
    /// dexmethylphenidate enters as the 20 mg of racemic methylphenidate it equals.
    ///
    /// With a `cutoff`, a dose before it is left out on its timestamp alone, ahead of every other
    /// read: a replay drops what is older than its lookback.
    nonisolated static func snapshots(of entries: [DoseEntry], since cutoff: Date? = nil) -> [DoseSnapshot] {
        entries.compactMap { entry -> DoseSnapshot? in
            let timestamp = entry.timestamp
            if let cutoff, timestamp < cutoff { return nil }
            guard !entry.route.isLocalOnly, let quantity = entry.quantity else { return nil }
            let substance = entry.substance
            let equivalent = SubstanceModelDatabase.defaultFormEquivalent(name: substance, isomer: entry.isomer)
            return DoseSnapshot(
                substance: substance,
                dose: quantity.scaled(by: equivalent),
                timestamp: timestamp,
                productName: entry.productName,
                releaseForm: entry.releaseForm,
            )
        }
    }

    /// The shared dose log (``DoseLogEntries``) as replay snapshots, from the start of `now`'s
    /// lookback window on. One pass over the journal serves every replay of one store at one log
    /// revision: the joint replay, its projection, the per-substance replay, and the tool opened
    /// again on the same log. A snapshot read for an earlier `now` serves a later one, whose
    /// replays drop the doses that have left the window since.
    func logSnapshots(in context: ModelContext, now: Date = .now) -> [DoseSnapshot] {
        let revision = DoseLogService.shared.revision(for: context)
        let cutoff = now.addingTimeInterval(-ToleranceReplay.defaultLookbackDays * 86_400)
        if let memo = logSnapshotMemo, memo.context === context, memo.revision == revision, memo.cutoff <= cutoff {
            return memo.snapshots
        }
        let snapshots = Self.snapshots(of: DoseLogEntries.shared.entries(in: context), since: cutoff)
        logSnapshotMemo = LogSnapshotMemo(context: context, revision: revision, cutoff: cutoff, snapshots: snapshots)
        return snapshots
    }

    @DatabaseActor
    private static func fetchSnapshots(since cutoff: Date, container: ModelContainer) -> [DoseSnapshot] {
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= cutoff })
        let entries = (try? context.fetch(descriptor)) ?? []
        return snapshots(of: entries)
    }

    /// Recompute every target's tolerance from the dose log and refresh the cache. Call after the dose
    /// log changes (and at launch). `now` is injectable for deterministic tests.
    ///
    /// The dose snapshot and per-substance pharmacology resolution happen on the main actor (the
    /// `@Model` entries and `SubstanceStore` are main-actor bound), then the heavy replay runs **off**
    /// the cooperative pool so the UI never stalls. A signature gate skips the work entirely when the
    /// inputs are unchanged, so navigating back into the tool is free.
    func recompute(from entries: [DoseEntry], now: Date = .now) async {
        await recompute(snapshots: Self.snapshots(of: entries), now: now)
    }

    /// ``recompute(from:now:)`` over value snapshots — the shape both the tool's
    /// `@Query` and the background fetch reduce to.
    func recompute(snapshots entries: [DoseSnapshot], now: Date = .now) async {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let signature = Self.signature(entries: entries, weightKg: weightKg, now: now)
        if signature == lastSignature { return }

        // Sendable replay values + resolve each unique substance once (kills the per-dose N+1).
        let doses = Self.replayDoses(from: entries)
        let replayed = container
        let params = await parameters(for: doses)

        let computed = await ToleranceReplay.computeOffMain(doses: doses, params: params, now: now, weightKg: weightKg)
        // A store bound during the replay (a profile switch, the demo journal shown or left) gets
        // its own replay: this one's doses were another journal's.
        guard container === replayed else { return }
        states = computed
        incompleteDataSubstances = SubstanceMechanisms.incompleteData(doses: doses, params: params, now: now)
        lastSignature = signature
        stateLogKey = Self.logKey(entries: entries, weightKg: weightKg, now: now)
        if let container { ToleranceStateCache.write(computed, container: container, now: now) }
    }

    /// The pharmacology every replay of `doses` reads: each logged substance, each name in `extra` (a
    /// projection's scheduled meds), and each class representative, resolved off the main actor on
    /// SubstanceStore's batch connection. The last read serves every call whose names it covers under
    /// the same source order, so the tool, its projection, Receptor Load and the loading card replay
    /// one log on one read; a call made while that read is running awaits it.
    func parameters(
        for doses: [ToleranceReplay.SimDose], alsoResolving extra: [String] = [],
    ) async -> [String: PharmacologyParameters] {
        let wanted = Set(doses.map(\.substance)).union(extra)
        let order = SubstanceStore.shared.enabledSourceOrder
        if let memo = parametersMemo, memo.sourceOrder == order, wanted.isSubset(of: memo.names) {
            return await memo.read.value
        }
        // The class representatives are resolved alongside the logged substances so the PK-less
        // fallback has their PK template in `params`.
        let names = wanted.union(SubstanceStore.shared.classRepresentativeNames())
        let read = Task(name: "Tolerance pharmacology read") {
            await SubstanceStore.shared.pharmacologyParametersBatchOffMain(forNames: Array(names))
        }
        parameterReadCount += 1
        parametersMemo = ParametersMemo(names: names, sourceOrder: order, read: read)
        return await read.value
    }

    /// Replay **each logged substance independently** — its own doses only — to populate
    /// ``perSubstanceStates`` for the per-substance view. Signature-gated (same dose log + weight ⇒
    /// no-op, so flipping back to the view is free) and off-main. Called lazily by the view when the
    /// per-substance mode appears, so the default per-mechanism view never pays for it.
    func recomputePerSubstance(from entries: [DoseEntry], now: Date = .now) async {
        await recomputePerSubstance(snapshots: Self.snapshots(of: entries), now: now)
    }

    /// ``recomputePerSubstance(from:now:)`` over value snapshots.
    func recomputePerSubstance(snapshots: [DoseSnapshot], now: Date = .now) async {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let signature = Self.signature(entries: snapshots, weightKg: weightKg, now: now)
        if signature == perSubstanceSignature { return }

        let doses = Self.replayDoses(from: snapshots)
        // One pharmacology read shared across the per-substance replays, as the joint recompute does.
        let params = await parameters(for: doses)

        let computed = await ToleranceReplay.computePerSubstanceOffMain(doses: doses, params: params, now: now, weightKg: weightKg)
        guard !Task.isCancelled else { return }
        perSubstanceStates = computed
        perSubstanceSignature = signature
        perSubstanceLogKey = Self.logKey(entries: snapshots, weightKg: weightKg, now: now)
    }

    // MARK: - Scheduled-med projection

    /// Replay each class's tolerance forward with its scheduled My Meds doses kept coming, so a daily
    /// medication's curve settles instead of decaying to baseline. Signature-gated on the dose log,
    /// weight, hour and the schedule (editing a My Meds item refreshes it), off-main.
    ///
    /// Seeds from ``states`` and ``perSubstanceStates``, each only once it was replayed from this same
    /// dose log: call after ``recompute(from:now:)`` and, for the By-substance projections, after
    /// ``recomputePerSubstance(from:now:)``. A call that finds a seed from another log leaves that part to
    /// the call following the replay that refreshes it.
    func recomputeProjections(
        from entries: [DoseEntry], scheduledMeds: [ScheduledMedSnapshot], now: Date = .now,
    ) async {
        await recomputeProjections(snapshots: Self.snapshots(of: entries), scheduledMeds: scheduledMeds, now: now)
    }

    /// ``recomputeProjections(from:scheduledMeds:now:)`` over value snapshots.
    func recomputeProjections(
        snapshots: [DoseSnapshot], scheduledMeds: [ScheduledMedSnapshot], now: Date = .now,
    ) async {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let logKey = Self.logKey(entries: snapshots, weightKg: weightKg, now: now)
        guard stateLogKey == logKey else { return }
        let signature = "\(Self.signature(entries: snapshots, weightKg: weightKg, now: now))|\(Self.scheduleSignature(scheduledMeds))"
        let needsPerSubstance = perSubstanceLogKey == logKey && signature != perSubstanceProjectionSignature
        guard signature != projectionSignature || needsPerSubstance else { return }

        let future = Self.futureDoses(scheduledMeds, from: now, horizonMinutes: Self.projectionHorizonMinutes)
        var computed: ToleranceProjector.Projections = ([:], [:])
        if !future.isEmpty {
            let doses = Self.replayDoses(from: snapshots)
            let params = await parameters(for: doses, alsoResolving: future.map(\.substance))
            computed = await ToleranceProjector.computeProjectionsOffMain(
                doses: doses, future: future, cycleDays: Self.cycleDays(of: scheduledMeds), params: params,
                now: now, weightKg: weightKg,
                jointSnapshot: states, perSubstanceSnapshot: needsPerSubstance ? perSubstanceStates : [:],
            )
        }
        // A newer log's replay may have landed during the awaits; its own projection call follows.
        guard !Task.isCancelled, stateLogKey == logKey else { return }
        projections = computed.joint
        projectionSignature = signature
        if needsPerSubstance, perSubstanceLogKey == logKey {
            perSubstanceProjections = computed.perSubstance
            perSubstanceProjectionSignature = signature
        }
    }

    // MARK: - Private

    /// A cheap fingerprint of everything the replay depends on: the in-window dose-log content, the body
    /// weight, and an hourly bucket of `now` (so time-decay is refreshed at most ~hourly, never on mere
    /// navigation). Stable within a process run, which is all the gate needs.
    ///
    /// Only doses **inside the lookback window** are hashed — exactly the set
    /// ``ToleranceReplay/simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` integrates —
    /// so the tool (which passes the whole `@Query`) and the background refresh (which fetches a
    /// lookback-filtered set) produce the *same* signature and dedupe against each other's work.
    private static func signature(entries: [DoseSnapshot], weightKg: Double, now: Date) -> String {
        "\(logKey(entries: entries, weightKg: weightKg, now: now))|\(Int(now.timeIntervalSince1970 / 3_600))"
    }

    /// ``signature(entries:weightKg:now:)`` without the hourly bucket: the in-window dose log and the
    /// weight a replay was run from.
    private static func logKey(entries: [DoseSnapshot], weightKg: Double, now: Date) -> String {
        let cutoff = now.addingTimeInterval(-ToleranceReplay.defaultLookbackDays * 86_400)
        // Order-independent: the tool passes a reverse-chron `@Query` while the background path fetches in
        // store order, so combine per-entry hashes with a wrapping sum (commutative) rather than a
        // sequential `Hasher`, which would differ by iteration order. A sum, never XOR: two identical
        // doses would cancel under XOR, so swapping one identical pair for another went unseen.
        // `count` guards adds/removes.
        var combined: UInt64 = 0
        var count = 0
        for entry in entries where entry.timestamp <= now && entry.timestamp >= cutoff {
            count += 1
            var hasher = Hasher()
            hasher.combine(entry.substance)
            hasher.combine(entry.dose)
            hasher.combine(entry.timestamp)
            hasher.combine(entry.productName)
            hasher.combine(entry.releaseForm)
            combined &+= UInt64(bitPattern: Int64(hasher.finalize()))
        }
        return "\(count)|\(combined)|\(weightKg)"
    }
}
