import AsyncAlgorithms
import Foundation
import SwiftData
import Synchronization

/// A snapshot of tolerance state for one **mechanism class**, derived by replaying the dose log and
/// aggregating every engaged target in that class (DAT+NET → Stimulants, all NMDA sites →
/// Dissociatives, …). The value type the UI reads; the SwiftData ``ToleranceState`` row is
/// its cached persistence. One card per class.
nonisolated struct ClassTolerance: Hashable, Identifiable, Sendable {
    let receptorClass: ReceptorClasses.ReceptorClass
    /// Acute ln-shift `sAcute ≥ 0` — within-session tachyphylaxis (the redose loop).
    let sAcute: Double
    /// Adaptive ln-shift `sAdaptive ≥ 0` — the days–weeks baseline shift people mean by "tolerance".
    let sAdaptive: Double
    /// Deep ln-shift `sDeep ≥ 0` — entrenched, months-scale neuroadaptation (gated off for
    /// therapeutic users).
    let sDeep: Double
    /// Synthesis ln-shift `sSynthesis ≥ 0` — the slow serotonin-synthesis pool (τ ≈ weeks) that only
    /// the synthesis-suppressing SERT releasers (MDMA-type entactogens) drive (§3.4). `0` for every
    /// other class and for the cathinone releasers, which spare synthesis and reset on the fast pool.
    let sSynthesis: Double
    /// Chronicity duty-cycle accumulator `∈ [0, 1]` (§2) — the leaky time-averaged occupancy (τ≈21 d)
    /// that, with the escalation magnitude, gates the deep layer. Integrated over the year-long replay
    /// window (see ``defaultLookbackDays``) so it reflects months of dosing pattern.
    let chronicExposure: Double
    /// Representative peak occupancy at the user's usual dose for this class (the median of the
    /// contributors' single-dose peaks) — the gauge's reference point for ``responseFraction``.
    let representativeOccupancy: Double
    /// Combined fractional occupancy across this class's active contributors **right now** (competitive
    /// Gaddum summation, metabolite tails included) — how loaded the receptor actually is at this moment,
    /// distinct from ``representativeOccupancy`` (a per-dose *peak*). `0` when nothing is on board, which
    /// says a recent but cleared drug has left the body even though it may still carry residual
    /// tolerance. Placeholder `0` on a cache reload; recomputed on the next replay.
    var occupancyNow: Double = 0
    /// Weakest-link confidence across the contributing substances' occupancy inputs and the class
    /// kinetics — the house "predicted (model, confidence)" tier.
    let confidence: ConfidenceTier
    /// Canonical sub-targets in this class that some logged dose engaged (for the card's breakdown).
    let subTargets: [String]
    /// Logged substances driving this class (those that passed the mechanism + occupancy gates), for
    /// the card's "driven by" line. Same set the engine integrated, so the chips never disagree with
    /// the number.
    let contributors: [String]
    /// Right-shift `S = exp(sAcuteSafety + sAdaptiveSafety) ≥ 1` of this class's **differential safety
    /// endpoint** (opioid respiratory, stimulant cardiovascular), or `nil` for the classes without one.
    /// It tolerizes on its own kinetics — shallower and faster-recovering for opioid respiratory, and
    /// `1` always for the stimulant cardiovascular pressor (which does not tolerize) — so the gap to
    /// ``shiftFactor`` is the safety story. Defaults `nil`: the cache reload carries no
    /// safety state, and it's `nil` for endpoint-less classes.
    let safetyShiftFactor: Double?
    /// Which harm axis ``safetyShiftFactor`` measures, or `nil` when the class has no endpoint.
    let safetyEndpointKind: ReceptorClasses.SafetyEndpoint.Kind?
    /// Per-effect right-shift `S = exp(...) ≥ 1` for the classes whose tolerance is effect-selective
    /// (GABA, α2δ) — the ladder's non-primary rows (sedation/sleep is the primary ``shiftFactor``). `1`
    /// means that effect has not tolerized. Empty for classes with one undifferentiated gauge and on a
    /// cache reload (recomputed on the next replay).
    var effectShifts: [ReceptorClasses.EffectAxis: Double] = [:]

    var id: ReceptorClasses.ReceptorClass {
        receptorClass
    }

    /// The total dose-response right-shift `S = exp(sAcute + sAdaptive + sDeep + sSynthesis) ≥ 1` —
    /// `1` is naïve, larger means the curve has shifted further right (the same dose does less). The
    /// synthesis layer keeps an MDMA-type entactogen toleranced for weeks after the fast pool relaxes.
    var shiftFactor: Double {
        Foundation.exp(sAcute + sAdaptive + sDeep + sSynthesis)
    }

    /// The gauge: fraction of the naïve effect you'd feel at your usual dose under the current
    /// right-shift (`1` = full, → small as `S` grows). See
    /// ``PDModel/responseFraction(shiftFactor:representativeOccupancy:)``.
    var responseFraction: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactor, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// One unified "how affected" axis ∈ [0, 1] for ranking and the state word — `1 − responseFraction`,
    /// so a bigger right-shift (less response at the usual dose) ranks higher.
    var severity: Double {
        1 - responseFraction
    }

    /// The **danger ratio** between the desired effect and the safety endpoint, or `nil` for a class
    /// without one. `> 1` means the desired effect is more toleranced than the safety endpoint — the
    /// gap that makes a reset dose dangerous (opioid analgesia outruns respiratory protection) or a
    /// redose toxic (the stimulant high outruns the un-toleranced pressor, where `safetyShiftFactor ≈ 1`
    /// so this collapses to ``shiftFactor`` — how far the high has pulled ahead).
    var safetyGap: Double? {
        guard let safetyShiftFactor else { return nil }
        return shiftFactor / max(1, safetyShiftFactor)
    }

    /// Fraction of naïve effect left at the usual dose for one **ladder effect** — the primary axis
    /// (sedation / sleep) reads the class ``shiftFactor``; every other effect reads ``effectShifts``.
    /// `nil` when the effect isn't modeled for this class. `1` = untouched (the flat endpoints), small =
    /// mostly faded (sedation under heavy use). This is the per-row gauge the effect ladder renders.
    func responseFraction(forEffect axis: ReceptorClasses.EffectAxis) -> Double? {
        let shift: Double
        if ReceptorClasses.parameters(for: receptorClass).primaryEffectAxis == axis {
            shift = shiftFactor
        } else if let modeled = effectShifts[axis] {
            shift = modeled
        } else {
            return nil
        }
        return PDModel.responseFraction(
            shiftFactor: shift, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// This per-substance **"alone" snapshot rescaled onto its class's shared gauge**: the class's
    /// representative occupancy, and each ln-shift layer capped at the class's own. A substance's own
    /// contribution to a shared mechanism is a *part* of what the whole class reached, so it must read at
    /// or below the class — the By-substance invariant. Putting the alone shift on the class's reference
    /// occupancy makes the two numbers comparable (both answer "less effect from the *class's* usual
    /// dose"); the layer cap closes the residual inversions the schedule-regularity and efficacy weights
    /// can open, so the part never exceeds the whole at `now` or anywhere along the recovery curve.
    func rescaledToClass(_ cls: ClassTolerance) -> ClassTolerance {
        ClassTolerance(
            receptorClass: receptorClass,
            sAcute: Swift.min(sAcute, cls.sAcute),
            sAdaptive: Swift.min(sAdaptive, cls.sAdaptive),
            sDeep: Swift.min(sDeep, cls.sDeep),
            sSynthesis: Swift.min(sSynthesis, cls.sSynthesis),
            chronicExposure: chronicExposure,
            representativeOccupancy: cls.representativeOccupancy,
            occupancyNow: occupancyNow,
            confidence: confidence,
            subTargets: subTargets,
            contributors: contributors,
            safetyShiftFactor: safetyShiftFactor,
            safetyEndpointKind: safetyEndpointKind,
            effectShifts: effectShifts,
        )
    }

    /// Confidence-derived half-width of the shift uncertainty band ∈ [0, 1). The band is
    /// `shiftFactor ÷ (1+u) ... shiftFactor × (1+u)` — wider for lower confidence, reflecting
    /// that the class kinetics are population averages with varying evidence quality.
    var uncertaintyFraction: Double {
        switch confidence {
        case .high: 0.15
        case .medium: 0.25
        case .low: 0.40
        case .unverified: 0.60
        }
    }

    /// Optimistic bound of the shift factor (less tolerance than nominal).
    var shiftFactorLow: Double {
        shiftFactor / (1 + uncertaintyFraction)
    }
    /// Pessimistic bound of the shift factor (more tolerance than nominal).
    var shiftFactorHigh: Double {
        shiftFactor * (1 + uncertaintyFraction)
    }

    /// Response fraction at the pessimistic (higher) shift — the lower bound of response.
    var responseFractionLow: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactorHigh, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// Response fraction at the optimistic (lower) shift — the upper bound of response.
    var responseFractionHigh: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactorLow, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }
}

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

    /// Default integration timestep (minutes). The closed-form ``PDModel/stepShift`` is exact for
    /// piecewise-constant occupancy, so a coarse grid stays accurate; 30 min balances fidelity against
    /// the cost of replaying a long history.
    nonisolated static let defaultTimestepMinutes = 30.0

    /// How far back the replay reaches — **1 year**
    /// (the deep carry-forward). The acute (τ ≈ hours) and adaptive (τ ≈ days–2 wk) layers self-forget
    /// far inside this window — a dose 90 days old contributes < 2 % to adaptive and ~0 to acute — so the
    /// full year leaves them unchanged. The **deep** (τ ≈ 6–9 mo) and **synthesis** (τ ≈ 2 wk) layers need
    /// months of history to reflect real entrenchment, which is what sizes the window to a year: anything
    /// shorter would understate deep for exactly the long-term users it exists to represent.
    ///
    /// A single exact replay over a persisted per-class checkpoint: the event-driven integrator already
    /// closed-form-skips idle gaps and fine-steps only inside each dose's active window, so extending the
    /// window to a year adds only the cost of the extra active windows (milliseconds, off-main) — far
    /// simpler than an incremental checkpoint whose deep drive couples nonlinearly through the chronicity
    /// gate (§2) and is hard to make provably equal to a full replay. If profiling ever shows the yearly
    /// replay matters, a suffix-resume checkpoint is the follow-up optimization.
    nonisolated static let defaultLookbackDays = 365.0

    /// The PK-complete **class representative** for each class present in `params`, derived from the
    /// records themselves: every resolved substance carries the classes it stands in for
    /// (``PharmacologyParameters/representsClasses``, from the bundled DB's `class_representatives`),
    /// so the replay needs no second table threaded alongside `params`.
    ///
    /// A class whose representative is absent, or present without usable pharmacology, has **no**
    /// fallback — its PK-less members stay listed as "can't predict yet".
    nonisolated static func representativeIndex(
        _ params: [String: PharmacologyParameters],
    ) -> [ReceptorClasses.ReceptorClass: PharmacologyParameters] {
        var out: [ReceptorClasses.ReceptorClass: PharmacologyParameters] = [:]
        for candidate in params.values {
            for cls in candidate.representsClasses where out[cls] == nil {
                out[cls] = candidate
            }
        }
        return out
    }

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
    /// contributor has no entry (its card keeps the no-new-dose curve). Populated lazily by
    /// ``recomputeProjections(from:scheduledMeds:now:)`` while the tool is shown; off-main.
    private(set) var projections: [ReceptorClasses.ReceptorClass: ToleranceProjection] = [:]
    /// Per-substance forward projections, keyed by logged substance name → its scheduled classes, for the
    /// By-substance view. Only a substance that is itself a scheduled med appears.
    private(set) var perSubstanceProjections: [String: [ReceptorClasses.ReceptorClass: ToleranceProjection]] = [:]
    /// No-new-dose trajectories for classes still driven by a previously logged exposure.
    private(set) var recoveryForecasts: [ReceptorClasses.ReceptorClass: RecoveryForecast] = [:]
    private(set) var perSubstanceRecoveryForecasts: [String: [ReceptorClasses.ReceptorClass: RecoveryForecast]] = [:]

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

    /// How many times this store has read pharmacology from the database. Tests read it to check
    /// that replays of one log share one read.
    @ObservationIgnored private(set) var parameterReadCount = 0

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var context: ModelContext?

    /// Long-lived task that keeps ``states`` warm in the background: debounced recomputes driven by
    /// ``DoseLogService`` change ticks. App-lifetime; canceled only if ``configure(container:)`` re-runs.
    @ObservationIgnored private var backgroundRefreshTask: Task<Void, Never>?

    /// Lookback for the background-warmed snapshot fetch — the full tolerance window.
    @ObservationIgnored static let warmFetchLookbackDays = defaultLookbackDays

    /// Public for the test seam; production uses ``shared``.
    init() {}

    // MARK: - Lifecycle

    /// Bind to the app's shared container, load the last cached snapshot, and start keeping the snapshot
    /// warm in the background. Call once at launch.
    func configure(container: ModelContainer) {
        self.container = container
        context = ModelContext(container)
        loadCachedSnapshot()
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
        let dose: DoseQuantity
        let timestamp: Date

        var replayDose: SimDose {
            SimDose(substance: substance, amountMg: ToleranceStore.replayMilligrams(dose, for: substance), timestamp: timestamp)
        }
    }

    /// Piru's curated Cannabis ladder records active THC mass as "mg THC".
    /// Accept that basis only when the modeled compound is THC; other qualified
    /// units (and counts such as puffs) still have no implicit mass conversion.
    private nonisolated static func replayMilligrams(_ dose: DoseQuantity, for substance: String) -> Double? {
        if let milligrams = dose.milligrams { return milligrams }
        guard SubstanceStore.routePreparation(substance).name.caseInsensitiveCompare("THC") == .orderedSame else { return nil }
        return dose.value(in: "mg THC")
    }

    /// The replay's view of a dose log: every dose that carries a number. An
    /// unknown dose has no concentration to replay, so it is not in the log at
    /// all here — every entry point folds entries through this one function.
    nonisolated static func snapshots(of entries: [DoseEntry]) -> [DoseSnapshot] {
        entries.compactMap { entry in
            entry.quantity.map { DoseSnapshot(substance: entry.substance, dose: $0, timestamp: entry.timestamp) }
        }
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
        let doses = entries.map(\.replayDose)
        let params = await parameters(for: doses)

        let computed = await Self.computeOffMain(doses: doses, params: params, now: now, weightKg: weightKg)
        states = computed
        incompleteDataSubstances = Self.incompleteData(doses: doses, params: params, now: now)
        lastSignature = signature
        stateLogKey = Self.logKey(entries: entries, weightKg: weightKg, now: now)
        persist(computed, now: now)
    }

    /// The pharmacology every replay of `doses` reads: each logged substance, each name in `extra` (a
    /// projection's scheduled meds), and each class representative, resolved off the main actor on
    /// SubstanceStore's batch connection. The last read serves every call whose names it covers under
    /// the same source order, so the tool, its projection, Receptor Load and the loading card replay
    /// one log on one read; a call made while that read is running awaits it.
    func parameters(
        for doses: [SimDose], alsoResolving extra: [String] = [],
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
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let snapshots = Self.snapshots(of: entries)
        let signature = Self.signature(entries: snapshots, weightKg: weightKg, now: now)
        if signature == perSubstanceSignature { return }

        let doses = snapshots.map(\.replayDose)
        // One pharmacology read shared across the per-substance replays, as the joint recompute does.
        let params = await parameters(for: doses)

        let computed = await Self.computePerSubstanceOffMain(doses: doses, params: params, now: now, weightKg: weightKg)
        guard !Task.isCancelled else { return }
        perSubstanceStates = computed
        perSubstanceSignature = signature
        perSubstanceLogKey = Self.logKey(entries: snapshots, weightKg: weightKg, now: now)
    }

    /// Partition the log by substance and replay each partition through the pure ``simulate`` core, so
    /// every substance's contribution is modeled with the same physiology but in isolation. Runs on the
    /// dedicated ``replayExecutor`` with the per-substance replays fanned out across a `TaskGroup`.
    private nonisolated static func computePerSubstanceOffMain(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
    ) async -> [String: [ReceptorClasses.ReceptorClass: ClassTolerance]] {
        var dosesByName: [String: [SimDose]] = [:]
        for dose in doses {
            dosesByName[dose.substance, default: []].append(dose)
        }

        return await withTaskExecutorPreference(replayExecutor) {
            // The joint class replay (every dose), so each substance's alone snapshot can be rescaled
            // onto its class's shared gauge — the part-to-whole fix.
            let joint = simulate(doses: doses, params: params, now: now, weightKg: weightKg)
            return await withTaskGroup(of: (String, [ReceptorClasses.ReceptorClass: ClassTolerance]).self) { group in
                for (name, subDoses) in dosesByName {
                    group.addTask {
                        let alone = simulate(doses: subDoses, params: params, now: now, weightKg: weightKg)
                        // Each class a substance drives alone onto its class's gauge: the joint class's
                        // reference occupancy, and the alone shift capped at the class's. A class the
                        // alone replay produces is always present in the joint one (the alone doses are a
                        // subset), but fall back to the alone snapshot if it somehow is not.
                        let rescaled = alone.mapValues { state in
                            joint[state.receptorClass].map(state.rescaledToClass) ?? state
                        }
                        return (name, rescaled)
                    }
                }
                var result: [String: [ReceptorClasses.ReceptorClass: ClassTolerance]] = [:]
                for await (name, states) in group where !states.isEmpty {
                    result[name] = states
                }
                return result
            }
        }
    }

    // MARK: - Scheduled-med projection

    /// A My Meds item reduced to what the projection reads — a `Sendable` snapshot so the forward
    /// replay runs off the main actor. `doseMg` is the item's amount already converted to milligrams
    /// (the view skips an item whose unit does not convert). As-needed items are never snapshotted:
    /// they carry no schedule to project.
    nonisolated struct ScheduledMedSnapshot: Sendable, Hashable {
        let substance: String
        let doseMg: Double
        /// The day the schedule counts from: the item's start date, or, for an item saved without one,
        /// the day its schedule opens (``AdherenceCalculator/scheduleOpens(for:entries:now:calendar:boundaryHour:)``).
        let startDate: Date
        let frequency: DoseFrequency
        let frequencyDays: [Int]
        let intervalDays: Int
        /// Minutes-from-midnight of each scheduled dose; empty means one morning dose a day.
        let reminderTimesMinutes: [Int]
        /// Today's slots that a dose logged today already satisfies; the projection doses them no more.
        var takenTodaySlots: Set<Int> = []

        /// The minutes-from-midnight a due day is dosed at.
        var slots: [Int] {
            reminderTimesMinutes.isEmpty ? [ToleranceStore.defaultProjectionSlotMinutes] : reminderTimesMinutes.sorted()
        }

        /// Days after which the schedule repeats itself.
        var cycleDays: Int {
            switch frequency {
            case .daily: 1
            case .specificDays: 7
            case .monthly: 31
            case .everyOtherDay, .weekly, .biweekly, .everyNDays: frequency.intervalDays(custom: intervalDays) ?? 1
            }
        }
    }

    /// The projection snapshot for a My Meds item, or `nil` when it must not be projected: an as-needed
    /// item carries no schedule, and an amount whose unit does not convert to milligrams (IU, drops)
    /// cannot drive an occupancy curve. There is no archived flag — a removed item is deleted — so an
    /// item that still exists is active. `startDate` replaces the item's own when given.
    static func scheduledMed(
        from item: DailyDoseItem, startDate: Date? = nil, takenTodaySlots: Set<Int> = [],
    ) -> ScheduledMedSnapshot? {
        guard !item.isAsNeeded, let milligrams = replayMilligrams(DoseQuantity(item.amount, unit: item.unit), for: item.substance) else { return nil }
        return ScheduledMedSnapshot(
            substance: item.substance, doseMg: milligrams, startDate: startDate ?? item.startDate,
            frequency: item.frequency, frequencyDays: item.frequencyDays,
            intervalDays: item.frequencyIntervalDays, reminderTimesMinutes: item.reminderTimesMinutes,
            takenTodaySlots: takenTodaySlots,
        )
    }

    /// The projection snapshots for the My Meds list, read against the journal the way adherence reads
    /// it: an item saved without a start date counts its schedule from the day it opens, and a slot a
    /// dose logged today already satisfies is not dosed again.
    static func scheduledMeds(
        from items: [DailyDoseItem], entries: [DoseEntry], now: Date = .now, calendar: Calendar = .current,
    ) -> [ScheduledMedSnapshot] {
        let scheduled = items.filter { !$0.isAsNeeded }
        guard !scheduled.isEmpty else { return [] }
        let opens = AdherenceCalculator.scheduleOpens(for: scheduled, entries: entries, now: now, calendar: calendar)
        let products = CustomSubstanceStore.shared.productMeds
        let todayStart = calendar.journalDayStart(of: calendar.journalDay(for: now))
        let todayEntries = entries.filter { $0.timestamp >= todayStart && $0.timestamp <= now }
        return scheduled.compactMap { item in
            let matcher = AdherenceCalculator.MedMatcher(item, products: products)
            let doses = todayEntries
                .filter { matcher.matches($0) }
                .map { entry in
                    let parts = calendar.dateComponents([.hour, .minute], from: entry.timestamp)
                    return (minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), slot: entry.medSlotMinutes)
                }
            let slots = item.reminderTimesMinutes.isEmpty ? [defaultProjectionSlotMinutes] : item.reminderTimesMinutes
            return scheduledMed(
                from: item, startDate: opens[ObjectIdentifier(item)],
                takenTodaySlots: takenSlots(slots, doses: doses),
            )
        }
    }

    /// Which of a day's `slots` the logged `doses` satisfy, by the rule My Meds ticks them off with: a
    /// dose checked off for a slot claims that slot, and every other dose claims the nearest open slot,
    /// in time order. `minutes` and `slots` are minutes from midnight.
    nonisolated static func takenSlots(_ slots: [Int], doses: [(minutes: Int, slot: Int?)]) -> Set<Int> {
        var open = Set(slots)
        var taken: Set<Int> = []
        var unplaced: [Int] = []
        for dose in doses.sorted(by: { $0.minutes < $1.minutes }) {
            if let slot = dose.slot, open.remove(slot) != nil {
                taken.insert(slot)
            } else {
                unplaced.append(dose.minutes)
            }
        }
        for minutes in unplaced {
            guard let nearest = open.sorted().min(by: { abs($0 - minutes) < abs($1 - minutes) }) else { break }
            open.remove(nearest)
            taken.insert(nearest)
        }
        return taken
    }

    /// One sampled point of a projected curve: minutes from `now`, and the modeled level (percent,
    /// 0–100) at that point with the schedule's future doses included.
    nonisolated struct ProjectionPoint: Sendable, Hashable {
        let minutesFromNow: Double
        let percent: Double
    }

    /// Run the replay dynamics while a past exposure can still drive tolerance, then analytically
    /// decay the final layers once it has cleared. Percent values use the same gauge as the snapshot.
    nonisolated struct RecoveryForecast: Sendable {
        let levels: [Double]
        let stepMinutes: Double
        let terminalLayers: [ToleranceRecovery.Layer]?
        let occupancy: Double
        let occupancyCap: Double?

        var peakPercent: Double { levels.max() ?? 0 }
        var replayMinutes: Double { Double(levels.count - 1) * stepMinutes }

        func percent(afterMinutes minutes: Double) -> Double {
            let time = Swift.max(0, minutes)
            if time >= replayMinutes {
                guard let terminalLayers else { return levels.last ?? 0 }
                let shift = ToleranceRecovery.shiftFactor(layers: terminalLayers, afterMinutes: time - replayMinutes)
                return (1 - PDModel.responseFraction(
                    shiftFactor: shift, representativeOccupancy: occupancy, occupancyCap: occupancyCap,
                )) * 100
            }
            let index = Int(time / stepMinutes)
            let fraction = time / stepMinutes - Double(index)
            return levels[index] + (levels[index + 1] - levels[index]) * fraction
        }

        /// The final downward crossing, not an initial period below target before lingering exposure
        /// drives the curve up again.
        func minutes(toTolerance target: Double) -> Double? {
            let percent = target * 100
            guard let lastAbove = levels.lastIndex(where: { $0 > percent }) else { return 0 }
            if lastAbove + 1 < levels.count {
                let a = levels[lastAbove]
                let b = levels[lastAbove + 1]
                return (Double(lastAbove) + (a - percent) / (a - b)) * stepMinutes
            }
            guard let terminalLayers, let beyond = ToleranceRecovery.minutes(
                toTolerance: target, layers: terminalLayers, occupancy: occupancy, occupancyCap: occupancyCap,
            ) else { return nil }
            return replayMinutes + beyond
        }
    }

    /// A class's forward projection under its My Meds schedule.
    nonisolated struct ToleranceProjection: Sendable {
        /// What the projected curve does by the end of the window.
        enum Outcome: Sendable, Equatable {
            /// It holds steady near `percent` from `atMinutes` on, over several schedule cycles.
            case settles(percent: Double, atMinutes: Double)
            /// It has not settled, and climbs at the end of the window.
            case rising
            /// It has not settled, and comes down at the end of the window.
            case falling
        }

        /// The projected curve from `now` across ``projectionHorizonMinutes``, with the scheduled doses
        /// kept coming. The chart clips it to its own window.
        let points: [ProjectionPoint]
        let outcome: Outcome

        /// The level the curve settles near (percent), when it settles inside the window.
        var settlesPercent: Double? {
            if case let .settles(percent, _) = outcome { percent } else { nil }
        }

        /// Minutes from `now` by which the curve has settled, when it does — the chart span reaches this
        /// so the settling is on screen.
        var settleMinutes: Double? {
            if case let .settles(_, minutes) = outcome { minutes } else { nil }
        }
    }

    /// The horizon the projection is computed over (8 weeks) — the longest span a chart frame takes, so
    /// a frame always has points to draw after clipping to its own, shorter window.
    nonisolated static let projectionHorizonMinutes = 56.0 * 1_440

    /// Integration steps between drawn projection points: two hours, so a dose's daily ripple is drawn
    /// whole at any hour the tool is opened.
    private nonisolated static let projectionPointStride = 4

    /// Minute-of-day a scheduled med with no reminder time is projected at (a morning dose) — the
    /// time-of-day barely moves a days-scale tolerance curve, so one stable slot suffices.
    nonisolated static let defaultProjectionSlotMinutes = 9 * 60

    /// When a projected curve counts as settled (``projectionOutcome(levels:stepMinutes:cycleMinutes:)``).
    private nonisolated enum SettleRule {
        /// The steady stretch at the end of the window spans at least this many schedule cycles…
        static let minimumCycles = 3
        /// …and at least this many days.
        static let minimumDays = 7.0
        /// Over it, every cycle's mean level stays within this share of the settled level, or within
        /// `minimumBand` percentage points when that is wider…
        static let relativeBand = 0.05
        static let minimumBand = 1.0
        /// …and the cycle means' trend would move the level by less than that band over this many days.
        static let driftDays = 28.0
    }

    /// Replay each class's tolerance forward with its scheduled My Meds doses kept coming, so a daily
    /// medication's curve can settle without dropping to baseline. Also forecast recovery for
    /// already-logged exposure, even without a schedule. Signature-gated and computed off-main.
    ///
    /// Seeds from ``states`` and ``perSubstanceStates``, each only once it was replayed from this same
    /// dose log: call after ``recompute(from:now:)`` and, for the By-substance projections, after
    /// ``recomputePerSubstance(from:now:)``. A call that finds a seed from another log leaves that part to
    /// the call following the replay that refreshes it.
    func recomputeProjections(
        from entries: [DoseEntry], scheduledMeds: [ScheduledMedSnapshot], now: Date = .now,
    ) async {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let snapshots = Self.snapshots(of: entries)
        let logKey = Self.logKey(entries: snapshots, weightKg: weightKg, now: now)
        guard stateLogKey == logKey else { return }
        let signature = "\(Self.signature(entries: snapshots, weightKg: weightKg, now: now))|\(Self.scheduleSignature(scheduledMeds))"
        let needsPerSubstance = perSubstanceLogKey == logKey && signature != perSubstanceProjectionSignature
        guard signature != projectionSignature || needsPerSubstance else { return }

        let future = Self.futureDoses(scheduledMeds, from: now, horizonMinutes: Self.projectionHorizonMinutes)
        var computed: Projections = ([:], [:], [:], [:])
        if !states.isEmpty {
            let doses = snapshots.map(\.replayDose)
            let params = await parameters(for: doses, alsoResolving: future.map(\.substance))
            computed = await Self.computeProjectionsOffMain(
                doses: doses, future: future, cycleDays: Self.cycleDays(of: scheduledMeds), params: params,
                now: now, weightKg: weightKg,
                jointSnapshot: states, perSubstanceSnapshot: needsPerSubstance ? perSubstanceStates : [:],
            )
        }
        // A newer log's replay may have landed during the awaits; its own projection call follows.
        guard !Task.isCancelled, stateLogKey == logKey else { return }
        projections = computed.joint
        recoveryForecasts = computed.recovery
        projectionSignature = signature
        if needsPerSubstance, perSubstanceLogKey == logKey {
            perSubstanceProjections = computed.perSubstance
            perSubstanceRecoveryForecasts = computed.perSubstanceRecovery
            perSubstanceProjectionSignature = signature
        }
    }

    /// Order-independent fingerprint of the scheduled-med set, so a My Meds edit changes the projection
    /// signature and nothing else does. Repeated items count once each.
    nonisolated static func scheduleSignature(_ meds: [ScheduledMedSnapshot]) -> String {
        var hasher = Hasher()
        for value in meds.map(\.hashValue).sorted() {
            hasher.combine(value)
        }
        return "\(meds.count)|\(hasher.finalize())"
    }

    /// Each scheduled substance's cycle in days; two items of one substance repeat together on the least
    /// common multiple of theirs.
    private nonisolated static func cycleDays(of meds: [ScheduledMedSnapshot]) -> [String: Int] {
        meds.reduce(into: [:]) { cycles, med in
            cycles[med.substance] = cycles[med.substance].map { leastCommonCycle($0, med.cycleDays) } ?? med.cycleDays
        }
    }

    /// The least common multiple of two cycles, capped at a year so mismatched intervals stay finite.
    private nonisolated static func leastCommonCycle(_ a: Int, _ b: Int) -> Int {
        var x = a
        var y = b
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return Swift.min(a / Swift.max(1, x) * b, 366)
    }

    /// Expand scheduled meds into their future dose events across `[now, now + horizon]` — a forward
    /// day scan gated by ``MedSchedule/isDue(startDate:frequency:frequencyDays:intervalDays:on:)``, one
    /// ``SimDose`` per due day × scheduled time (or one morning dose where no time is set). Today's
    /// slots a logged dose already satisfies are left out.
    nonisolated static func futureDoses(
        _ meds: [ScheduledMedSnapshot], from now: Date, horizonMinutes: Double,
    ) -> [SimDose] {
        guard !meds.isEmpty, horizonMinutes > 0 else { return [] }
        let calendar = Calendar.current
        let end = now.addingTimeInterval(horizonMinutes * 60)
        let today = calendar.journalDay(for: now)
        var out: [SimDose] = []
        var day = today
        while calendar.journalDayStart(of: day) <= end {
            for med in meds where MedSchedule.isDue(
                startDate: med.startDate, frequency: med.frequency,
                frequencyDays: med.frequencyDays, intervalDays: med.intervalDays, on: day,
            ) {
                for minutes in med.slots where day != today || !med.takenTodaySlots.contains(minutes) {
                    let timestamp = calendar.date(ofSlot: minutes, inJournalDay: day)
                    if timestamp > now, timestamp <= end {
                        out.append(SimDose(substance: med.substance, amountMg: med.doseMg, timestamp: timestamp))
                    }
                }
            }
            day = calendar.journalDay(after: day)
        }
        return out
    }

    /// The joint projections by class, and the By-substance ones by substance and class.
    typealias Projections = (
        joint: [ReceptorClasses.ReceptorClass: ToleranceProjection],
        perSubstance: [String: [ReceptorClasses.ReceptorClass: ToleranceProjection]],
        recovery: [ReceptorClasses.ReceptorClass: RecoveryForecast],
        perSubstanceRecovery: [String: [ReceptorClasses.ReceptorClass: RecoveryForecast]],
    )

    private nonisolated static func computeProjectionsOffMain(
        doses: [SimDose], future: [SimDose], cycleDays: [String: Int], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
        jointSnapshot: [ReceptorClasses.ReceptorClass: ClassTolerance],
        perSubstanceSnapshot: [String: [ReceptorClasses.ReceptorClass: ClassTolerance]],
    ) async -> Projections {
        await withTaskExecutorPreference(replayExecutor) {
            let jointTrails = future.isEmpty ? [:] : projectTrails(
                past: doses, future: future, cycleDays: cycleDays, params: params,
                now: now, weightKg: weightKg, snapshot: jointSnapshot,
            )
            // By-substance: a scheduled med projected with only its own doses + its own future doses,
            // seeded from its alone snapshot (already rescaled onto the class gauge).
            var perSubstance: [String: [ReceptorClasses.ReceptorClass: ToleranceProjection]] = [:]
            let futureBySubstance = Dictionary(grouping: future, by: \.substance)
            let pastBySubstance = Dictionary(grouping: doses, by: \.substance)
            for (name, subFuture) in futureBySubstance {
                guard let aloneSnapshot = perSubstanceSnapshot[name] else { continue }
                let trails = projectTrails(
                    past: pastBySubstance[name] ?? [], future: subFuture, cycleDays: cycleDays, params: params,
                    now: now, weightKg: weightKg, snapshot: aloneSnapshot,
                )
                // A part never reads above its class, so each point is held at or under the class's
                // projection at the same minute; the two are integrated on one grid.
                let capped = trails.reduce(into: [ReceptorClasses.ReceptorClass: ToleranceProjection]()) { out, pair in
                    let trail = jointTrails[pair.key].map(pair.value.capped(by:)) ?? pair.value
                    out[pair.key] = makeProjection(trail)
                }
                if !capped.isEmpty { perSubstance[name] = capped }
            }
            let recovery = makeRecoveryForecasts(
                past: doses, params: params, now: now, weightKg: weightKg, snapshot: jointSnapshot,
            )
            var aloneRecovery: [String: [ReceptorClasses.ReceptorClass: RecoveryForecast]] = [:]
            for (name, seed) in perSubstanceSnapshot {
                let forecasts = makeRecoveryForecasts(
                    past: pastBySubstance[name] ?? [], params: params, now: now, weightKg: weightKg, snapshot: seed,
                )
                if !forecasts.isEmpty { aloneRecovery[name] = forecasts }
            }
            return (jointTrails.mapValues(makeProjection), perSubstance, recovery, aloneRecovery)
        }
    }

    /// A class's projected level (percent) at every integration step from `now` — index 0 is `now` — and
    /// the cycle its schedules repeat on.
    private nonisolated struct ProjectedTrail {
        let levels: [Double]
        let cycleDays: Int

        /// This trail held at or under `whole`, step by step.
        func capped(by whole: ProjectedTrail) -> ProjectedTrail {
            ProjectedTrail(levels: zip(levels, whole.levels).map { Swift.min($0, $1) }, cycleDays: cycleDays)
        }
    }

    /// The drawn points (every ``projectionPointStride`` steps, and the last) and the outcome of a trail.
    private nonisolated static func makeProjection(_ trail: ProjectedTrail) -> ToleranceProjection {
        let step = defaultTimestepMinutes
        let last = trail.levels.count - 1
        var indices = Array(stride(from: 0, through: last, by: projectionPointStride))
        if let final = indices.last, final != last { indices.append(last) }
        let points = indices.map {
            ProjectionPoint(minutesFromNow: Swift.min(Double($0) * step, projectionHorizonMinutes), percent: trail.levels[$0])
        }
        return ToleranceProjection(
            points: points,
            outcome: projectionOutcome(levels: trail.levels, stepMinutes: step, cycleMinutes: Double(trail.cycleDays) * 1_440),
        )
    }

    /// Build the per-class forward trail for every class that both (1) has a current snapshot to seed
    /// from and (2) a *future* scheduled dose contributes to. Classes with only past doses are not
    /// given a scheduled projection — their card uses the separate no-new-dose curve.
    private nonisolated static func projectTrails(
        past: [SimDose], future: [SimDose], cycleDays: [String: Int], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double, snapshot: [ReceptorClasses.ReceptorClass: ClassTolerance],
    ) -> [ReceptorClasses.ReceptorClass: ProjectedTrail] {
        let horizon = projectionHorizonMinutes
        guard let prepared = buildClassWork(
            doses: past + future, params: params, now: now, weightKg: weightKg,
            lookbackDays: defaultLookbackDays, inclusionEnd: now.addingTimeInterval(horizon * 60),
        ) else { return [:] }

        var out: [ReceptorClasses.ReceptorClass: ProjectedTrail] = [:]
        for work in prepared.work {
            guard let seed = snapshot[work.receptorClass] else { continue }
            // A future dose lands past `totalMinutes`; without one this class is pure decay, not a projection.
            guard work.contributors.contains(where: { $0.onset > prepared.totalMinutes }) else { continue }
            let params = ReceptorClasses.parameters(for: work.receptorClass)
            let levels = forwardToleranceTrail(
                work: work, params: params, seed: seed, totalMinutes: prepared.totalMinutes,
                horizonMinutes: horizon, step: defaultTimestepMinutes,
                representativeOccupancy: seed.representativeOccupancy,
                occupancyCap: work.receptorClass.gaugeOccupancyCap,
            )
            let cycle = work.contributorSubstances.compactMap { cycleDays[$0] }.reduce(1, leastCommonCycle)
            out[work.receptorClass] = ProjectedTrail(levels: levels.levels, cycleDays: cycle)
        }
        return out
    }

    /// Testable seam for the same no-new-dose trajectory rendered by the tool.
    nonisolated static func recoveryForecasts(
        past: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
    ) -> [ReceptorClasses.ReceptorClass: RecoveryForecast] {
        makeRecoveryForecasts(
            past: past, params: params, now: now, weightKg: weightKg,
            snapshot: simulate(doses: past, params: params, now: now, weightKg: weightKg),
        )
    }

    private nonisolated static func makeRecoveryForecasts(
        past: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        snapshot: [ReceptorClasses.ReceptorClass: ClassTolerance],
    ) -> [ReceptorClasses.ReceptorClass: RecoveryForecast] {
        guard !snapshot.isEmpty, let prepared = buildClassWork(
            doses: past, params: params, now: now, weightKg: weightKg, lookbackDays: defaultLookbackDays,
        ) else { return [:] }

        let step = defaultTimestepMinutes
        var forecasts: [ReceptorClasses.ReceptorClass: RecoveryForecast] = [:]
        for work in prepared.work {
            guard let seed = snapshot[work.receptorClass],
                  let expiry = work.contributors.map(\.expiry).max(), expiry > prepared.totalMinutes else { continue }
            let untilCleared = expiry - prepared.totalMinutes
            let duration = Swift.min(projectionHorizonMinutes, ceil(untilCleared / step) * step)
            let cap = work.receptorClass.gaugeOccupancyCap
            let trail = forwardToleranceTrail(
                work: work, params: ReceptorClasses.parameters(for: work.receptorClass), seed: seed,
                totalMinutes: prepared.totalMinutes, horizonMinutes: duration, step: step,
                representativeOccupancy: seed.representativeOccupancy, occupancyCap: cap,
            )
            forecasts[work.receptorClass] = RecoveryForecast(
                levels: trail.levels, stepMinutes: step,
                terminalLayers: duration >= untilCleared ? trail.layers : nil,
                occupancy: seed.representativeOccupancy, occupancyCap: cap,
            )
        }
        return forecasts
    }

    /// Testable seam: the per-class projection from a past log plus future doses, seeded from the past
    /// log's own joint snapshot — what ``recomputeProjections(from:scheduledMeds:now:)`` does, without
    /// the store or the bundled DB. `cycleDays` gives a scheduled substance's cycle; one day otherwise.
    nonisolated static func projection(
        past: [SimDose], future: [SimDose], cycleDays: [String: Int] = [:], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
    ) -> [ReceptorClasses.ReceptorClass: ToleranceProjection] {
        let snapshot = simulate(doses: past, params: params, now: now, weightKg: weightKg)
        return projectTrails(
            past: past, future: future, cycleDays: cycleDays, params: params, now: now, weightKg: weightKg, snapshot: snapshot,
        ).mapValues(makeProjection)
    }

    /// Testable seam: the joint and By-substance projections, each seeded as the store seeds it — the
    /// joint snapshot of the past log, and each substance's alone snapshot on its class's gauge.
    nonisolated static func projections(
        past: [SimDose], future: [SimDose], cycleDays: [String: Int] = [:], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
    ) async -> Projections {
        let joint = simulate(doses: past, params: params, now: now, weightKg: weightKg)
        let alone = await computePerSubstanceOffMain(doses: past, params: params, now: now, weightKg: weightKg)
        return await computeProjectionsOffMain(
            doses: past, future: future, cycleDays: cycleDays, params: params, now: now, weightKg: weightKg,
            jointSnapshot: joint, perSubstanceSnapshot: alone,
        )
    }

    /// Integrate one class's gauge forward from `now` (seeded from its current snapshot) across the
    /// horizon, with the class's past tails **and** future scheduled contributors driving occupancy,
    /// returning the level after every step. The per-cell dynamics mirror
    /// ``integrateTarget(contributors:modulators:params:totalMinutes:step:regularityFactor:)`` for the
    /// four primary ln-shift layers (the gauge reads these; the safety/effect endpoints do not change
    /// it); seeding at `totalMinutes` makes the first level equal the snapshot level, so the projected
    /// line meets the "now" dot. Bounded to the horizon, so no active-window optimization is needed.
    private nonisolated static func forwardToleranceTrail(
        work: ClassWork, params: ReceptorClasses.Parameters, seed: ClassTolerance,
        totalMinutes: Double, horizonMinutes: Double, step: Double,
        representativeOccupancy: Double, occupancyCap: Double?,
    ) -> (levels: [Double], layers: [ToleranceRecovery.Layer]) {
        var sAcute = seed.sAcute
        var sAdaptive = seed.sAdaptive
        var sDeep = seed.sDeep
        var sSynthesis = seed.sSynthesis
        var chronicExposure = seed.chronicExposure
        let regularityFactor = work.regularityFactor
        let contributors = work.contributors.filter { $0.expiry >= totalMinutes }.sorted { $0.onset < $1.onset }
        let modulators = work.modulators.filter { $0.expiry >= totalMinutes }.sorted { $0.onset < $1.onset }
        let end = totalMinutes + horizonMinutes

        var levels: [Double] = []
        levels.reserveCapacity(Int((horizonMinutes / step).rounded(.up)) + 1)
        func record() {
            let shift = Foundation.exp(sAcute + sAdaptive + sDeep + sSynthesis)
            let response = PDModel.responseFraction(
                shiftFactor: shift, representativeOccupancy: representativeOccupancy, occupancyCap: occupancyCap,
            )
            levels.append(Swift.max(0, Swift.min(100, (1 - response) * 100)))
        }
        record()

        var t = totalMinutes
        while t < end {
            let cellLength = Swift.min(step, end - t)
            if cellLength <= 0 { break }
            let midpoint = t + cellLength / 2

            var sumRatio = 0.0
            var sumEffRatio = 0.0
            var maxEscalation = 0.0
            var anySynthesisSuppressor = false
            for contributor in contributors where contributor.onset <= midpoint && contributor.expiry >= midpoint {
                if contributor.escalation > maxEscalation { maxEscalation = contributor.escalation }
                if contributor.suppressesSynthesis { anySynthesisSuppressor = true }
                let concentration = contributor.concentrationNanomolar(afterMinutes: midpoint - contributor.onset)
                if concentration > 0, contributor.halfMaxNanomolar > 0 {
                    let ratio = concentration / contributor.halfMaxNanomolar
                    sumRatio += ratio
                    sumEffRatio += contributor.intrinsicEfficacy * ratio
                }
            }
            let occupancy = sumRatio / (1 + sumRatio)
            let efficacyDrive = sumRatio > 0 ? sumEffRatio / sumRatio : 1

            var modulation = 1.0
            for modulator in modulators where modulator.onset <= midpoint && modulator.expiry >= midpoint {
                let freeConcentration = modulator.concentrationNanomolar(afterMinutes: midpoint - modulator.onset)
                if freeConcentration > 0 {
                    let presence = freeConcentration / (modulator.halfMaxNanomolar + freeConcentration)
                    modulation *= (1 - (1 - modulator.muFactor) * presence)
                }
            }

            chronicExposure = PDModel.stepShift(
                current: chronicExposure, shiftMax: 1, occupancy: occupancy, drive: 1,
                dtMinutes: cellLength, tauMinutes: ReceptorClasses.tauChronicExposureMinutes,
            )
            sAcute = PDModel.stepShift(
                current: sAcute, shiftMax: params.acuteShiftMax, occupancy: occupancy, drive: 1,
                dtMinutes: cellLength, tauMinutes: params.tauAcuteMinutes,
            )
            let magnitude = PDModel.smoothstepGate(
                maxEscalation, threshold: ReceptorClasses.deepMagnitudeThreshold, width: ReceptorClasses.deepMagnitudeWidth,
            )
            let chronicity = PDModel.smoothstepGate(
                chronicExposure, threshold: ReceptorClasses.deepChronicityThreshold, width: ReceptorClasses.deepChronicityWidth,
            )
            sAdaptive = PDModel.stepShift(
                current: sAdaptive, shiftMax: params.adaptiveShiftMax, occupancy: occupancy,
                drive: modulation * efficacyDrive * regularityFactor, dtMinutes: cellLength,
                tauMinutes: params.tauAdaptiveMinutes,
            )
            sDeep = PDModel.stepShift(
                current: sDeep, shiftMax: params.deepShiftMax, occupancy: occupancy,
                drive: magnitude * chronicity, dtMinutes: cellLength, tauMinutes: params.tauDeepMinutes,
            )
            sSynthesis = PDModel.stepShift(
                current: sSynthesis, shiftMax: params.synthesisShiftMax, occupancy: occupancy,
                drive: (anySynthesisSuppressor ? 1 : 0) * efficacyDrive, dtMinutes: cellLength,
                tauMinutes: params.tauSynthesisMinutes,
            )

            t += cellLength
            record()
        }
        return (levels, [
            (sAcute, params.tauAcuteMinutes), (sAdaptive, params.tauAdaptiveMinutes),
            (sDeep, params.tauDeepMinutes), (sSynthesis, params.tauSynthesisMinutes),
        ])
    }

    /// What a projected curve does by the end of the window, read from whole schedule cycles counted back
    /// from its end, so the daily (or weekly) ripple averages out at whatever hour the projection starts.
    ///
    /// It settles when the last stretch of at least ``SettleRule`` `minimumCycles` cycles and
    /// `minimumDays` days holds steady: every cycle's mean within the band of the stretch's level, and
    /// the cycle means' trend too flat to leave the band within `driftDays`. It settles at the start of
    /// the earliest cycle from which every later cycle mean stays inside the band. A curve that does not
    /// settle is rising or falling by the trend of its last cycles, or, with under two cycles in the
    /// window, by where it ends against where it starts.
    ///
    /// `levels` are percentages sampled every `stepMinutes`, index 0 at `now`.
    nonisolated static func projectionOutcome(
        levels: [Double], stepMinutes: Double, cycleMinutes: Double,
    ) -> ToleranceProjection.Outcome {
        guard let start = levels.first, let end = levels.last else { return .rising }
        let steps = levels.count - 1
        let cycleSteps = Swift.max(1, Int((cycleMinutes / stepMinutes).rounded()))
        let cycleCount = steps / cycleSteps
        // Level index i is the end of step i; cycle k (oldest first) holds steps firstStep + k·cycleSteps ….
        let firstStep = steps - cycleCount * cycleSteps + 1
        let means = (0 ..< cycleCount).map { cycle in
            let lower = firstStep + cycle * cycleSteps
            return levels[lower ..< lower + cycleSteps].reduce(0, +) / Double(cycleSteps)
        }
        let cycleDays = Double(cycleSteps) * stepMinutes / 1_440
        let holdCycles = Swift.max(SettleRule.minimumCycles, Int((SettleRule.minimumDays / cycleDays).rounded(.up)))
        let tail = Array(means.suffix(holdCycles))
        let trendPerCycle = slope(tail)

        if means.count >= holdCycles {
            let level = tail.reduce(0, +) / Double(tail.count)
            let band = Swift.max(SettleRule.minimumBand, SettleRule.relativeBand * level)
            let drift = abs(trendPerCycle / cycleDays) * SettleRule.driftDays
            if drift <= band, tail.allSatisfy({ abs($0 - level) <= band }) {
                var first = means.count - 1
                while first > 0, abs(means[first - 1] - level) <= band {
                    first -= 1
                }
                let settleMinutes = Double(firstStep - 1 + first * cycleSteps) * stepMinutes
                return .settles(percent: level.rounded(), atMinutes: settleMinutes)
            }
        }
        if tail.count >= 2, trendPerCycle != 0 { return trendPerCycle > 0 ? .rising : .falling }
        return end < start ? .falling : .rising
    }

    /// The least-squares slope of `values` against their index; `0` for fewer than two values.
    private nonisolated static func slope(_ values: [Double]) -> Double {
        guard values.count >= 2 else { return 0 }
        let n = Double(values.count)
        let meanX = (n - 1) / 2
        let meanY = values.reduce(0, +) / n
        var covariance = 0.0
        var variance = 0.0
        for (index, value) in values.enumerated() {
            let dx = Double(index) - meanX
            covariance += dx * (value - meanY)
            variance += dx * dx
        }
        return covariance / variance
    }

    /// Logged substances inside the window that *would* drive a tolerance class but can't be modeled
    /// because their occupancy inputs are incomplete (no Vd / F / half-life / molar mass / graded
    /// target). These are surfaced as "can't predict yet" rather than silently contributing nothing —
    /// the heavy-kratom safety case. A substance with no tolerance-bearing target at all (action /
    /// mechanism mismatch only) is *not* incomplete data, just out of scope, so it isn't listed.
    ///
    /// A PK-less substance that a **class representative** *can* model (the missing-PK fallback below
    /// builds surrogate contributors for at least one of its classes) counts as complete: it is
    /// predicted, at a degraded confidence. Only a substance with no
    /// representative-backed fallback for any of its classes stays listed here. The eligibility test
    /// mirrors ``fallbackClasses(for:params:)`` so the two never disagree.
    nonisolated static func incompleteData(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date,
    ) -> [String] {
        let cutoff = now.addingTimeInterval(-defaultLookbackDays * 86_400)
        var seen = Set<String>()
        var result: [String] = []
        for dose in doses.sorted(by: { $0.timestamp > $1.timestamp })
            where dose.timestamp <= now && dose.timestamp >= cutoff {
            guard !seen.contains(dose.substance) else { continue }
            guard let p = params[dose.substance], !p.canComputeOccupancy else { continue }
            // A substance is tolerance-relevant when a named target classifies to a non-rebound
            // mechanism or its category alone implies one (a designer benzo with no binding rows), so a
            // vitamin with a stray binding row is never flagged. The rebound-hosting adrenergic classes
            // (§3.5) are excluded: they barely tolerize and have no tolerance curve to predict, so a
            // PK-less clonidine or propranolol produces no card rather than an "incomplete" one.
            let yardstick = mechanismYardstickNanomolar(p)
            let hasTargetMechanism = toleranceTargets(p).contains(where: {
                let cls = ReceptorClasses.classify(target: $0.target, action: $0.action)
                return cls != .unknown && !cls.hostsReboundWarningOnly
                    && withinSelectivityWindow($0, yardstick: yardstick)
            })
            guard hasTargetMechanism || !p.categoryClasses.isEmpty else { continue }
            // A representative-backed fallback (target- or category-inferred) can still model it ⇒ not incomplete.
            guard fallbackClasses(for: p, params: params).isEmpty else { continue }
            seen.insert(dose.substance)
            result.append(dose.substance)
        }
        return result
    }

    /// The tolerance classes a **PK-less** substance can still be modeled in via a class representative
    /// (missing-PK fallback): each class it belongs to — by its named, mechanism-gated targets **or** by
    /// its pharmacological category (benzodiazepine → GABA, opioid → μ, …) — for which a PK-complete
    /// class representative plus both reference doses (the substance's own and the representative's)
    /// exist. Empty ⇒ genuinely unmodelable (stays "can't predict yet"). Shared by ``buildClassWork``
    /// (which builds the surrogate contributors) and ``incompleteData``.
    ///
    /// The **category** path is what rescues the RC tail:
    /// a designer benzo / fluoro-amphetamine / RC opioid that ships no binding rows still
    /// drives its class, because its category alone identifies the mechanism. It composes with the target
    /// path, so a substance with partial bindings still picks up any category class its targets missed.
    private nonisolated static func fallbackClasses(
        for substanceParams: PharmacologyParameters, params: [String: PharmacologyParameters],
    ) -> Set<ReceptorClasses.ReceptorClass> {
        guard substanceParams.referenceDoseMg != nil else { return [] }
        let representatives = representativeIndex(params)
        func hasRepresentative(_ cls: ReceptorClasses.ReceptorClass) -> Bool {
            guard let rep = representatives[cls] else { return false }
            return rep.canComputeOccupancy && rep.referenceDoseMg != nil
        }
        var classes: Set<ReceptorClasses.ReceptorClass> = []
        let yardstick = mechanismYardstickNanomolar(substanceParams)
        for engagement in toleranceTargets(substanceParams) {
            let cls = ReceptorClasses.classify(target: engagement.target, action: engagement.action)
            guard cls != .unknown, withinSelectivityWindow(engagement, yardstick: yardstick),
                  hasRepresentative(cls) else { continue }
            classes.insert(cls)
        }
        // Category-inferred classes (independent of binding data) — the RC-tail rescue.
        for cls in substanceParams.categoryClasses where hasRepresentative(cls) {
            classes.insert(cls)
        }
        return classes
    }

    /// Run the parallel replay off the main actor and off the shared cooperative pool by pinning it to
    /// ``replayExecutor``. `withTaskExecutorPreference` makes that pin apply to the whole operation *and*
    /// the `TaskGroup` children spawned inside ``simulateConcurrently(doses:params:now:weightKg:...)`` —
    /// and, because the preference is explicit, it also overrides `NonisolatedNonsendingByDefault`
    /// (SE-0461), which would otherwise run this nonisolated async work back on the caller's (main) actor.
    /// Structured (cancellation propagates) — no manual continuation, no `concurrentPerform`.
    private nonisolated static func computeOffMain(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
    ) async -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        await withTaskExecutorPreference(replayExecutor) {
            await simulateConcurrently(doses: doses, params: params, now: now, weightKg: weightKg)
        }
    }

    /// A cheap fingerprint of everything the replay depends on: the in-window dose-log content, the body
    /// weight, and an hourly bucket of `now` (so time-decay is refreshed at most ~hourly, never on mere
    /// navigation). Stable within a process run, which is all the gate needs.
    ///
    /// Only doses **inside the lookback window** are hashed — exactly the set ``simulate`` integrates —
    /// so the tool (which passes the whole `@Query`) and the background refresh (which fetches a
    /// lookback-filtered set) produce the *same* signature and dedupe against each other's work.
    private static func signature(entries: [DoseSnapshot], weightKg: Double, now: Date) -> String {
        "\(logKey(entries: entries, weightKg: weightKg, now: now))|\(Int(now.timeIntervalSince1970 / 3_600))"
    }

    /// ``signature(entries:weightKg:now:)`` without the hourly bucket: the in-window dose log and the
    /// weight a replay was run from.
    private static func logKey(entries: [DoseSnapshot], weightKg: Double, now: Date) -> String {
        let cutoff = now.addingTimeInterval(-defaultLookbackDays * 86_400)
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
            combined &+= UInt64(bitPattern: Int64(hasher.finalize()))
        }
        return "\(count)|\(combined)|\(weightKg)"
    }

    // MARK: - Pure replay (the testable core)

    // The replay turns a dose log into per-target tolerance state. It is pure aside from the injected
    // `resolve` closure (production passes `SubstanceStore`), so the gate runs without a container or
    // singleton. Each substance contributes a time-resolved occupancy curve at every target it engages
    // (absolute molar concentration → Hill occupancy); contributions at a *shared* target combine via
    // `PDModel.competitiveOccupancy(_:)`, and that combined occupancy drives the per-class three-layer
    // right-shift `S(t)` with the class's `ReceptorClasses.Parameters`.

    /// A `Sendable` snapshot of one logged dose, so the heavy replay can run **off the main actor**
    /// (a SwiftData `DoseEntry` is a non-`Sendable` `@Model` and can't cross an isolation boundary).
    /// The unit→mg conversion is done while building the snapshot (on the actor that owns the entry).
    struct SimDose {
        let substance: String
        let amountMg: Double?
        let timestamp: Date
    }

    /// Replay a SwiftData dose log into per-target tolerance state. Thin `@MainActor` adapter over the
    /// pure ``simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` core: it snapshots the
    /// `@Model` entries into `Sendable` ``SimDose`` and resolves each **unique** substance's pharmacology
    /// exactly once (the closure production passes is `SubstanceStore`, three GRDB reads per call — so
    /// memoizing per unique name, not per entry, is what removes the N+1 over a multi-thousand-dose log).
    static func simulate(
        entries: [DoseEntry],
        now: Date,
        weightKg: Double,
        timestepMinutes: Double = defaultTimestepMinutes,
        lookbackDays: Double = defaultLookbackDays,
        representativeNames: [String] = [],
        resolve: (String) -> PharmacologyParameters?,
    ) -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        let doses = snapshots(of: entries).map(\.replayDose)
        var params: [String: PharmacologyParameters] = [:]
        var resolved = Set<String>()
        for dose in doses where resolved.insert(dose.substance).inserted {
            if let p = resolve(dose.substance) { params[dose.substance] = p }
        }
        // Resolve the class representatives too, so the PK-less fallback can model a logged
        // substance as its representative at an equivalent dose.
        for repName in representativeNames where resolved.insert(repName).inserted {
            if let p = resolve(repName) { params[repName] = p }
        }
        return simulate(
            doses: doses, params: params, now: now, weightKg: weightKg,
            timestepMinutes: timestepMinutes, lookbackDays: lookbackDays,
        )
    }

    /// The pure, `nonisolated` replay core — runs off the main actor over `Sendable` inputs.
    ///
    /// Each substance-dose contributes a time-resolved occupancy curve at every target it engages
    /// (absolute molar concentration → Hill occupancy); contributions at a *shared* target
    /// combine via ``PDModel/competitiveOccupancy(_:)``, and that combined occupancy drives the per-target
    /// three-layer right-shift `S(t)` with the class's ``ReceptorClasses/Parameters``.
    ///
    /// ## Why it is near-linear (not O(history × doses))
    /// A dose's occupancy decays to nothing within a handful of half-lives, so it is wasteful to
    /// re-evaluate every dose at every 30-min step across a year-long window. Each contributor instead
    /// carries an **active window** `[onset, expiry]` (``decayWindowMinutes`` — where its occupancy
    /// crosses ``occupancyPruneEpsilon``), and per target the integrator (1) fine-steps the 30-min grid
    /// **only inside the union of active windows**, evaluating just the *currently* active contributors,
    /// and (2) crosses idle gaps with the ODE's **exact closed-form recovery** (occupancy ≡ 0 there, so a
    /// single exponential is identical to stepping). The result matches the dense replay to within the
    /// sub-ε prune; the cost drops from ~`span/step × Σdoses` to ~`Σ(window/step)`.
    nonisolated static func simulate(
        doses: [SimDose],
        params: [String: PharmacologyParameters],
        now: Date,
        weightKg: Double,
        timestepMinutes: Double = defaultTimestepMinutes,
        lookbackDays: Double = defaultLookbackDays,
    ) -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        guard let prepared = buildClassWork(
            doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays,
        ) else { return [:] }

        var result = [ReceptorClasses.ReceptorClass: ClassTolerance](minimumCapacity: prepared.work.count)
        for work in prepared.work {
            result[work.receptorClass] = tolerance(for: work, totalMinutes: prepared.totalMinutes, step: timestepMinutes)
        }
        return result
    }

    /// Concurrent sibling of ``simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` —
    /// identical inputs and output, but the independent per-target replays are fanned out across a
    /// `TaskGroup`. This is the path the background ``recompute(from:now:)`` takes (via ``computeOffMain``,
    /// which pins it to ``replayExecutor``); the synchronous `simulate` above is kept for the small
    /// main-actor callers (cross-tolerance / opioid-reset readouts, tests) that replay narrow windows and
    /// don't benefit from fan-out.
    ///
    /// `TaskGroup` rather than `DispatchQueue.concurrentPerform`: parallelism is bounded by the executor's
    /// width (no GCD thread-explosion), and it is structured + cancellable. Group children inherit the
    /// caller's task-executor preference, so when this runs under `withTaskExecutorPreference(replayExecutor)`
    /// each per-target integration executes on that dedicated queue — off the main actor and off the shared
    /// cooperative pool. Per-target granularity (~33 children) keeps task-creation overhead negligible
    /// against the integration cost.
    nonisolated static func simulateConcurrently(
        doses: [SimDose],
        params: [String: PharmacologyParameters],
        now: Date,
        weightKg: Double,
        timestepMinutes: Double = defaultTimestepMinutes,
        lookbackDays: Double = defaultLookbackDays,
    ) async -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        guard let prepared = buildClassWork(
            doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays,
        ) else { return [:] }
        let totalMinutes = prepared.totalMinutes
        let step = timestepMinutes

        return await withTaskGroup(of: ClassTolerance.self) { group in
            for work in prepared.work {
                group.addTask { tolerance(for: work, totalMinutes: totalMinutes, step: step) }
            }
            var result = [ReceptorClasses.ReceptorClass: ClassTolerance](minimumCapacity: prepared.work.count)
            for await state in group {
                result[state.receptorClass] = state
            }
            return result
        }
    }

    /// One mechanism class's full replay input: the contributors aggregated across *all* its engaged
    /// targets, the canonical sub-targets (for the card breakdown), and the modulators acting on the
    /// class. `Sendable` so it can be handed to a `TaskGroup` child for off-actor integration.
    private struct ClassWork {
        let receptorClass: ReceptorClasses.ReceptorClass
        let subTargets: [String]
        let contributorSubstances: [String]
        /// Most-recent dose onset (minutes since the replay `start`) per logged contributor — the input
        /// to the residual-tolerance relevance filter in ``tolerance(for:totalMinutes:step:)``. A
        /// substance whose freshest dose is long enough ago that its tolerance contribution has decayed
        /// to nothing is dropped from the snapshot's ``ClassTolerance/contributors`` so the card doesn't
        /// list a drug that hasn't touched this receptor in a year.
        let contributorOnsets: [String: Double]
        let contributors: [Contributor]
        let modulators: [ModulatorContributor]
        /// Median single-dose peak occupancy across this class's contributors — the gauge's
        /// representative occupancy at the usual dose.
        let representativeOccupancy: Double
        /// Schedule-regularity gain factor `∈ (0, 1]` (§2, experimental): `1` for a perfectly regular
        /// cadence (and for < 3 doses), lower for erratic dosing — multiplies the adaptive layer's gain.
        let regularityFactor: Double
    }

    /// Shared, cheap (serial) preparation for both `simulate` variants: filter the log to the lookback
    /// window, turn each dose into per-target ``Contributor``s, and **group them by mechanism class**
    /// (action-aware, so a 5-HT2A antagonist isn't a psychedelic), so DAT+NET → one Stimulants unit and
    /// every NMDA site → one Dissociatives unit. Weak off-target engagements (peak occupancy below
    /// ``minMeaningfulOccupancy``) are dropped so they neither spawn a class nor pollute a contributor
    /// list. Returns `nil` when there is nothing to replay.
    private nonisolated static func buildClassWork(
        doses: [SimDose],
        params: [String: PharmacologyParameters],
        now: Date,
        weightKg: Double,
        lookbackDays: Double,
        inclusionEnd: Date? = nil,
    ) -> (work: [ClassWork], totalMinutes: Double)? {
        let cutoff = now.addingTimeInterval(-lookbackDays * 86_400)
        // `inclusionEnd` lets the projection keep *future* scheduled doses (timestamp > now) as
        // contributors: their onsets land past `totalMinutes`, so the now-anchored snapshot
        // integrator (which stops at `totalMinutes`) ignores them, while the forward projector steps
        // through them. Defaults to `now`, the replay's own cutoff.
        let end = inclusionEnd ?? now
        let relevant = doses
            .filter { $0.timestamp <= end && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
        guard let start = relevant.first?.timestamp, weightKg > 0 else { return nil }

        var builder = ClassWorkBuilder(weightKg: weightKg)
        for dose in relevant {
            guard let p = params[dose.substance], let doseMg = dose.amountMg else { continue }
            let onset = dose.timestamp.timeIntervalSince(start) / 60

            if p.canComputeOccupancy {
                // Direct path — model the substance on its own pharmacology (unchanged behavior).
                // Dose-relative escalation = logged mg ÷ the substance's heavy ceiling (both in
                // preparation mg, so no doseScale). 0 when no reference dose ⇒ the deep gate stays closed.
                let escalation = (p.referenceDoseMg ?? 0) > 0 ? doseMg / p.referenceDoseMg! : 0
                guard let exposure = builder.appendContributors(
                    sourceParams: p, doseMg: doseMg, escalation: escalation, onset: onset,
                    loggedName: dose.substance, restrictToClass: nil, confidenceFloor: .high,
                ) else { continue }
                builder.appendModulators(exposure: exposure, onset: onset)
                // Extend this dose's occupancy tail with its foldable active metabolites
                // (nordazepam for diazepam, …) — a delayed contributor per parent class.
                builder.appendMetaboliteContributors(
                    exposure: exposure, metabolites: p.metabolites,
                    parentOnset: onset, escalation: escalation, sourceParams: p,
                )
            } else if let refSub = p.referenceDoseMg, refSub > 0 {
                // Missing-PK fallback: model the substance AS its class representative at an
                // equivalent dose, so an RC benzo with only a dose ladder still accrues GABA tolerance.
                // The deep gate still uses the *substance's own* escalation (dose ÷ its heavy ceiling).
                let escalation = doseMg / refSub
                let representatives = Self.representativeIndex(params)
                for cls in fallbackClasses(for: p, params: params) {
                    guard let rep = representatives[cls],
                          let refRep = rep.referenceDoseMg, refRep > 0 else { continue }
                    let equivalentDoseMg: Double
                    let confidenceFloor: ConfidenceTier
                    if cls == .muOpioid, let mme = p.opioidMMEPerMg {
                        equivalentDoseMg = doseMg * mme
                        confidenceFloor = .low
                    } else if cls == .gaba, let deq = p.diazepamPerMg {
                        equivalentDoseMg = doseMg * deq
                        confidenceFloor = .low
                    } else {
                        // Generic dose-fraction proxy: the same fraction of the heavy ceiling, expressed
                        // in the representative's mg.
                        equivalentDoseMg = (doseMg / refSub) * refRep
                        confidenceFloor = .unverified
                    }
                    _ = builder.appendContributors(
                        sourceParams: rep, doseMg: equivalentDoseMg, escalation: escalation, onset: onset,
                        loggedName: dose.substance, restrictToClass: cls, confidenceFloor: confidenceFloor,
                    )
                }
            }
        }
        guard !builder.isEmpty else { return nil }
        return (builder.classWork(), now.timeIntervalSince(start) / 60)
    }

    /// Accumulates one replay's per-class state — contributors, sub-targets, single-dose peaks,
    /// "driven by" recency, and modulation edges — behind mutating append methods, and assembles the
    /// final ``ClassWork`` list. One instance lives for one
    /// ``buildClassWork(doses:params:now:weightKg:lookbackDays:)`` run.
    private nonisolated struct ClassWorkBuilder {
        let weightKg: Double

        init(weightKg: Double) {
            self.weightKg = weightKg
        }

        private var contributorsByClass: [ReceptorClasses.ReceptorClass: [Contributor]] = [:]
        private var subTargetsByClass: [ReceptorClasses.ReceptorClass: [String]] = [:]
        // Single-dose peak occupancies per class — the gauge's representative-occupancy input (median).
        private var peaksByClass: [ReceptorClasses.ReceptorClass: [Double]] = [:]
        private var seenSubTarget: [ReceptorClasses.ReceptorClass: Set<String>] = [:]
        // Substance names driving each class, in most-recent-first order (the "driven by" chips). The
        // log is walked oldest→newest, so the most recent dose of a substance wins its position.
        private var substanceRecency: [ReceptorClasses.ReceptorClass: [String: Double]] = [:]
        // Tolerance-modulation contributors keyed by the *affected* class: an NMDA
        // antagonist onboard lowers μ-opioid tolerance development, etc.
        private var modulatorsByClass: [ReceptorClasses.ReceptorClass: [ModulatorContributor]] = [:]

        /// The PK + occupancy prefactor a substance's pharmacology resolves to for one dose, plus the
        /// most-potent surviving engagement per class — the modulator-presence driver the direct path
        /// reuses. `nil` when the source can't compute occupancy.
        struct DoseExposure {
            let ke: Double
            let ka: Double
            let prefactorNanomolar: Double
            /// Set for a capacity-limited dose (ethanol) — see ``Contributor/track``.
            let track: PKModel.ConcentrationTrack?
            let bestTargetByClass: [ReceptorClasses.ReceptorClass: PharmacologyParameters.TargetEngagement]
        }

        var isEmpty: Bool {
            contributorsByClass.isEmpty
        }

        /// Build per-target ``Contributor``s for one dose from `sourceParams`' PK + targets, grouping
        /// them into the by-class accumulators. The shared path both replay stages run:
        /// - **Direct** — `sourceParams` is the substance's own pharmacology, `restrictToClass` nil,
        ///   `confidenceFloor` `.high` (a no-op `min`).
        /// - **Fallback** — `sourceParams` is a class representative's, `restrictToClass`
        ///   pins it to the one class being surrogate-modeled (so Morphine→MOR only, not its
        ///   off-targets), and `confidenceFloor` (`.low` MME / `.unverified` dose-fraction) is
        ///   `min`-combined into every contributor so the class badges as predicted-not-measured.
        ///
        /// `doseMg` is the *effective* dose to expose at (the logged mg directly, or the
        /// representative-equivalent mg); `loggedName` is always the user's logged substance so the
        /// "driven by" chips keep their name. Returns the dose's ``DoseExposure`` (for the direct
        /// path's modulators), or `nil` when the source PK is insufficient.
        mutating func appendContributors(
            sourceParams: PharmacologyParameters, doseMg: Double, escalation: Double, onset: Double,
            loggedName: String, restrictToClass: ReceptorClasses.ReceptorClass?,
            confidenceFloor: ConfidenceTier,
        ) -> DoseExposure? {
            guard sourceParams.canComputeOccupancy,
                  let vdPerKg = sourceParams.vdLPerKg, let mw = sourceParams.molarMassGramsPerMole,
                  let f = sourceParams.bioavailabilityFraction
            else { return nil }
            let vd = vdPerKg * weightKg
            guard vd > 0, mw > 0 else { return nil }
            // Capacity-limited elimination (ethanol): the dose's whole concentration curve is
            // integrated once here from Vmax/Km/Vd/ka and carried on the contributor, because no
            // (ke, ka) pair describes a decline that is linear rather than exponential. A substance
            // with a half-life never reaches this branch — see `PharmacologyParameters.saturableElimination`.
            let track = sourceParams.saturableTrackNanomolar(doseMg: doseMg, weightKg: weightKg)
            guard track != nil || (sourceParams.halfLifeMinutes ?? 0) > 0 else { return nil }
            let halfLife = sourceParams.halfLifeMinutes ?? 0
            let ke = track == nil ? PKModel.ke(fromHalfLifeMinutes: halfLife) : 0
            // §3: a real absorption rate from onset/Tmax where the substance carries one, else the
            // `4·ke` elimination-derived default. `peakOccupancy`, `decayWindowMinutes`, and the per-cell
            // integration all read this same `ka`, so timing/amplitude stay internally consistent.
            let ka = if let saturable = sourceParams.saturableElimination, track != nil {
                saturable.kaPerMin
            } else {
                sourceParams.tmaxMinutes.map { PKModel.estimateKa(timeToPeak: $0, ke: ke) }
                    ?? PKModel.defaultKa(ke: ke)
            }
            // Only badge the prediction down for a *guessed onset*: with no Tmax we fall back to `4·ke`
            // (unchanged behavior), so the onset contributes no uncertainty (`.high` = min no-op). A
            // saturable dose rides the absorption rate its own parameter set states, graded with it.
            let onsetConfidence: ConfidenceTier = if let saturable = sourceParams.saturableElimination, track != nil {
                saturable.confidence
            } else {
                sourceParams.tmaxMinutes == nil ? .high : sourceParams.tmaxConfidence
            }
            // free molar = fu·(F·dose·scale/Vd)·shape /1000 /MW ; ×1e9 → nM. One concentration()
            // call per contributor per step then multiplies this prefactor. `fractionUnbound` corrects
            // total→free plasma concentration so occupancy matches the assay conditions (Kᵢ is measured
            // against free drug). `doseScale` converts a logged preparation mass to active-compound mass.
            // A saturable dose carries its concentrations on the track instead, already in nM.
            let fu = sourceParams.fractionUnbound
            let prefactorNanomolar = fu * (f * doseMg * sourceParams.doseScale / vd) / 1_000 / mw * 1e9

            // Most-potent *surviving* target per class (targets are tightest-first, so the first per
            // class wins) — drives any modulation edge's presence curve.
            var bestTargetByClass: [ReceptorClasses.ReceptorClass: PharmacologyParameters.TargetEngagement] = [:]
            // One contributor per receptor per class: the bindings table holds a row per
            // *measurement*, so a substance measured at one receptor by several assays (ketamine's
            // seven NMDA rows, pregabalin's two α2δ-1 rows) arrives as several engagements sharing a
            // `targetBase`. The Gaddum sum below is for several ligands competing at one site; the
            // same ligand counted N times is N× its real drive. Tightest-first order makes the first
            // engagement per base the one to keep.
            var seenReceptors = Set<String>()
            let yardstick = ToleranceStore.mechanismYardstickNanomolar(sourceParams)
            for engagement in ToleranceStore.toleranceTargets(sourceParams) {
                // Mechanism-direction gate: off-mechanism engagements (a 5-HT2A antagonist, an α7
                // antagonist) classify to `.unknown` and are skipped — no card.
                let cls = ReceptorClasses.classify(target: engagement.target, action: engagement.action)
                guard cls != .unknown else { continue }
                // Selectivity gate: a target two orders of magnitude weaker than this substance's own
                // primary mechanism is not one of its mechanisms (ketamine's 42 µM μ-opioid against its
                // 300 nM NMDA), whatever the dose makes of it.
                guard ToleranceStore.withinSelectivityWindow(engagement, yardstick: yardstick) else { continue }
                // Fallback path: only build the representative's targets that fall in the one class
                // being surrogate-modeled.
                if let restrictToClass, cls != restrictToClass { continue }
                guard seenReceptors.insert("\(cls)|\(engagement.targetBase)").inserted else { continue }
                // Meaningfulness gate: skip engagements barely occupied at this dose (weak off-targets).
                let peak = if let track {
                    PKModel.occupancy(concentration: track.peakValue, halfMax: engagement.halfMaxNanomolar)
                } else {
                    ToleranceStore.peakOccupancy(
                        prefactorNanomolar: prefactorNanomolar, ke: ke, ka: ka,
                        halfMaxNanomolar: engagement.halfMaxNanomolar,
                    )
                }
                guard peak >= ToleranceStore.minMeaningfulOccupancy else { continue }
                peaksByClass[cls, default: []].append(peak)

                if bestTargetByClass[cls] == nil { bestTargetByClass[cls] = engagement }
                let expiry = onset + ToleranceStore.decayWindowMinutes(
                    ke: ke, ka: ka, prefactorNanomolar: prefactorNanomolar,
                    halfMaxNanomolar: engagement.halfMaxNanomolar, track: track,
                )
                contributorsByClass[cls, default: []].append(
                    Contributor(
                        onset: onset, expiry: expiry, ke: ke, ka: ka,
                        prefactorNanomolar: prefactorNanomolar,
                        track: track,
                        halfMaxNanomolar: engagement.halfMaxNanomolar,
                        confidence: Swift.min(sourceParams.vdConfidence, sourceParams.bioavailabilityConfidence, sourceParams.doseScaleConfidence, onsetConfidence, engagement.confidence, confidenceFloor),
                        escalation: escalation,
                        suppressesSynthesis: sourceParams.suppressesSerotoninSynthesis,
                        intrinsicEfficacy: sourceParams.intrinsicEfficacy,
                    ),
                )
                let canonical = ReceptorClasses.canonicalTarget(engagement.target)
                if seenSubTarget[cls, default: []].insert(canonical).inserted {
                    subTargetsByClass[cls, default: []].append(canonical)
                }
                substanceRecency[cls, default: [:]][loggedName] = onset
            }
            return DoseExposure(
                ke: ke, ka: ka, prefactorNanomolar: prefactorNanomolar, track: track,
                bestTargetByClass: bestTargetByClass,
            )
        }

        /// Register one dose as a tolerance modulator for any class it modulates. Presence is
        /// the occupancy of its most-potent target *of the modulating class*, so the edge fires
        /// only while the modulator is actually onboard (concentration/overlap-gated). Direct
        /// path only — a PK-less modulator can't be time-resolved.
        mutating func appendModulators(exposure: DoseExposure, onset: Double) {
            for (modClass, best) in exposure.bestTargetByClass {
                for edge in ToleranceModulation.edges(forModulatorClass: modClass) {
                    let expiry = onset + ToleranceStore.decayWindowMinutes(
                        ke: exposure.ke, ka: exposure.ka, prefactorNanomolar: exposure.prefactorNanomolar,
                        halfMaxNanomolar: best.halfMaxNanomolar, track: exposure.track,
                    )
                    modulatorsByClass[edge.affectedClass, default: []].append(
                        ModulatorContributor(
                            onset: onset, expiry: expiry, ke: exposure.ke, ka: exposure.ka,
                            prefactorNanomolar: exposure.prefactorNanomolar,
                            track: exposure.track,
                            halfMaxNanomolar: best.halfMaxNanomolar,
                            muFactor: edge.muFactor,
                        ),
                    )
                }
            }
        }

        /// Spawn additional ``Contributor``s for a dose's **foldable active metabolites**: each is
        /// a delayed, formation×potency-scaled echo of the parent at the same mechanism class, decaying
        /// on the metabolite's own (usually slower) half-life — so diazepam's nordazepam tail keeps
        /// GABA occupied for days after the parent itself has cleared. It reuses the parent dose's
        /// ``DoseExposure`` (its nM prefactor + per-class best target), routing each metabolite into the
        /// parent's engaged classes: a `scaled` metabolite shares the parent's mechanism by definition,
        /// so its occupancy adds at the same targets. `divergent`/`unknown` metabolites never reach here
        /// (``MetaboliteContributor/canFold`` gates them out) — they are a different drug, not a tail.
        mutating func appendMetaboliteContributors(
            exposure: DoseExposure, metabolites: [PharmacologyParameters.MetaboliteContributor],
            parentOnset: Double, escalation: Double, sourceParams: PharmacologyParameters,
        ) {
            guard !exposure.bestTargetByClass.isEmpty else { return }
            // The metabolite doesn't appear until the parent is absorbed and metabolized, so its onset
            // is delayed by the parent's Tmax.
            let parentTmax = PKModel.tmax(ke: exposure.ke, ka: exposure.ka)
            let baseConfidence = Swift.min(
                sourceParams.vdConfidence, sourceParams.bioavailabilityConfidence, sourceParams.doseScaleConfidence,
            )
            for metabolite in metabolites where metabolite.canFold {
                let keMetabolite = PKModel.ke(fromHalfLifeMinutes: metabolite.halfLifeMinutes)
                // Formation-rate-limited absorption (§K.5.3): the metabolite's input rate is the parent's
                // ke (it appears as the parent is eliminated). Skip the degenerate ka≈ke case the
                // one-compartment `ka/(ka−ke)` shape can't represent.
                let kaMetabolite = exposure.ke
                guard keMetabolite > 0, kaMetabolite > 0, abs(kaMetabolite - keMetabolite) > 1e-9 else { continue }
                let prefactor = metabolite.foldPrefactor * exposure.prefactorNanomolar
                guard prefactor > 0 else { continue }
                let onset = parentOnset + parentTmax
                for (cls, best) in exposure.bestTargetByClass {
                    let peak = ToleranceStore.peakOccupancy(
                        prefactorNanomolar: prefactor, ke: keMetabolite, ka: kaMetabolite,
                        halfMaxNanomolar: best.halfMaxNanomolar,
                    )
                    guard peak >= ToleranceStore.minMeaningfulOccupancy else { continue }
                    let expiry = onset + ToleranceStore.decayWindowMinutes(
                        ke: keMetabolite, ka: kaMetabolite, prefactorNanomolar: prefactor,
                        halfMaxNanomolar: best.halfMaxNanomolar,
                    )
                    // A non-clinical potency basis may be an affinity constant, not a clinical
                    // equivalence, so floor the folded contributor to `.low` (§K.5.1).
                    let confidence = metabolite.isClinicalBasis
                        ? Swift.min(baseConfidence, best.confidence)
                        : Swift.min(baseConfidence, best.confidence, .low)
                    contributorsByClass[cls, default: []].append(
                        Contributor(
                            onset: onset, expiry: expiry, ke: keMetabolite, ka: kaMetabolite,
                            prefactorNanomolar: prefactor, track: nil,
                            halfMaxNanomolar: best.halfMaxNanomolar,
                            confidence: confidence, escalation: escalation,
                            suppressesSynthesis: sourceParams.suppressesSerotoninSynthesis,
                            intrinsicEfficacy: sourceParams.intrinsicEfficacy,
                            isMetabolite: true,
                        ),
                    )
                }
            }
        }

        /// Assemble the accumulated state into the final per-class work list.
        func classWork() -> [ClassWork] {
            contributorsByClass.map { receptorClass, contributors -> ClassWork in
                let recency = substanceRecency[receptorClass] ?? [:]
                let names = recency.sorted { $0.value > $1.value }.map(\.key)
                return ClassWork(
                    receptorClass: receptorClass,
                    subTargets: subTargetsByClass[receptorClass] ?? [],
                    contributorSubstances: names,
                    contributorOnsets: recency,
                    contributors: contributors, modulators: modulatorsByClass[receptorClass] ?? [],
                    representativeOccupancy: ToleranceStore.median(peaksByClass[receptorClass] ?? []),
                    regularityFactor: ToleranceStore.scheduleRegularityFactor(contributors: contributors),
                )
            }
        }
    }

    /// Schedule-regularity gain factor `∈ (0, 1]` for a class (§2, **experimental / low-confidence**):
    /// the same exposure on a *regular* cadence anticipates more than the same doses taken erratically,
    /// so the adaptive layer's gain is weighted by dosing predictability. Measured as the inverse
    /// coefficient of variation of inter-dose intervals: `regularity = 1/(1 + CV)`, mapped to
    /// `0.7 + 0.3·regularity` so a perfectly regular cadence (`CV = 0`) is `1.0` (no change — the
    /// calibration goldens dose on a fixed daily cadence and are untouched) and erratic dosing fades to
    /// ~0.7. Returns `1` for fewer than three distinct doses (too little to judge a schedule). A
    /// down-only weight — it never boosts drive above the un-weighted value.
    private nonisolated static func scheduleRegularityFactor(contributors: [Contributor]) -> Double {
        // Distinct dose onsets (a dose spawns one contributor per target at the same onset). Spawned
        // metabolite contributors sit at parent-onset + Tmax, which is not a dosing event, so
        // they're excluded — otherwise a regular daily course reads as irregular.
        let onsets = Set(contributors.filter { !$0.isMetabolite }.map(\.onset)).sorted()
        guard onsets.count >= 3 else { return 1 }
        var intervals: [Double] = []
        for index in 1 ..< onsets.count {
            intervals.append(onsets[index] - onsets[index - 1])
        }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return 1 }
        let variance = intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)
        let coefficientOfVariation = variance.squareRoot() / mean
        let regularity = 1 / (1 + coefficientOfVariation)
        return 0.7 + 0.3 * regularity
    }

    /// Integrate one prepared ``ClassWork`` into its tolerance snapshot — the unit of work both `simulate`
    /// drivers run (serially or as a `TaskGroup` child).
    private nonisolated static func tolerance(
        for work: ClassWork, totalMinutes: Double, step: Double,
    ) -> ClassTolerance {
        let params = ReceptorClasses.parameters(for: work.receptorClass)
        let state = integrateTarget(
            contributors: work.contributors, modulators: work.modulators,
            params: params, totalMinutes: totalMinutes, step: step,
            regularityFactor: work.regularityFactor,
        )
        let inputConfidence = work.contributors.map(\.confidence).min() ?? .unverified
        // The differential safety endpoint's right-shift — `exp` of its two parallel ln-shift
        // layers, or `nil` when the class has no endpoint. Same occupancy, its own kinetics.
        let safetyShiftFactor: Double? = params.safetyEndpoint == nil
            ? nil
            : Foundation.exp(state.sAcuteSafety + state.sAdaptiveSafety)
        return ClassTolerance(
            receptorClass: work.receptorClass,
            sAcute: state.sAcute, sAdaptive: state.sAdaptive, sDeep: state.sDeep,
            sSynthesis: state.sSynthesis,
            chronicExposure: state.chronicExposure,
            representativeOccupancy: work.representativeOccupancy,
            occupancyNow: combinedOccupancy(work.contributors, atMinutes: totalMinutes),
            confidence: Swift.min(inputConfidence, params.confidence),
            subTargets: work.subTargets,
            contributors: relevantContributors(work: work, params: params, totalMinutes: totalMinutes),
            safetyShiftFactor: safetyShiftFactor,
            safetyEndpointKind: params.safetyEndpoint?.kind,
            effectShifts: state.effectShifts,
        )
    }

    /// The class's **tolerance-memory time constant** — the slowest engaged ln-shift layer, so a class
    /// with a months-scale deep layer (opioids) remembers a substance far longer than one that only
    /// adapts over days (GABA). Layers with a zero ceiling don't run, so they don't extend the memory.
    private nonisolated static func toleranceMemoryTauMinutes(_ p: ReceptorClasses.Parameters) -> Double {
        var tau = p.tauAcuteMinutes
        if p.adaptiveShiftMax > 0 { tau = Swift.max(tau, p.tauAdaptiveMinutes) }
        if p.deepShiftMax > 0 { tau = Swift.max(tau, p.tauDeepMinutes) }
        if p.synthesisShiftMax > 0 { tau = Swift.max(tau, p.tauSynthesisMinutes) }
        return tau
    }

    /// Fraction of a unit adaptive shift that must survive to `now` for a substance to still count as a
    /// contributor. At 5%, a GABA drug (adaptive τ ≈ 14 d) drops out ~6 weeks after its last dose — so a
    /// benzo taken once a year ago never appears, while one taken last week (receptors still restoring)
    /// does. This governs the *label list only*; the integrated shift number already decays on its own.
    nonisolated static let contributorRelevanceFloor = 0.05

    /// Drop contributors whose freshest dose is old enough that their residual tolerance has decayed
    /// below ``contributorRelevanceFloor`` — the fix for "the card lists every substance ever logged".
    /// Presence (drug still on board) is a separate, shorter-horizon question the occupancy surfaces
    /// answer; this is the tolerance-memory horizon, which is why a cleared-but-recent benzo stays.
    private nonisolated static func relevantContributors(
        work: ClassWork, params: ReceptorClasses.Parameters, totalMinutes: Double,
    ) -> [String] {
        let tau = toleranceMemoryTauMinutes(params)
        guard tau > 0 else { return work.contributorSubstances }
        return work.contributorSubstances.filter { name in
            guard let onset = work.contributorOnsets[name] else { return true }
            let dt = totalMinutes - onset
            return dt <= 0 || Foundation.exp(-dt / tau) >= contributorRelevanceFloor
        }
    }

    /// Median of a peak-occupancy list (sorted middle element), `0` when empty — the gauge's
    /// representative occupancy at the usual dose.
    private nonisolated static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Single-dose **peak** fractional occupancy of one engagement, evaluated at the modeled Tmax — the
    /// meaningfulness gate in ``buildClassWork``. A receptor barely touched at a typical dose shouldn't
    /// spawn a tolerance card or appear as a contributor.
    private nonisolated static func peakOccupancy(
        prefactorNanomolar: Double, ke: Double, ka: Double, halfMaxNanomolar: Double,
    ) -> Double {
        guard ke > 0, ka > 0, halfMaxNanomolar > 0, prefactorNanomolar > 0 else { return 0 }
        let tmax = PKModel.tmax(ke: ke, ka: ka)
        let peakConc = prefactorNanomolar * PKModel.concentration(at: tmax, ke: ke, ka: ka)
        return peakConc / (peakConc + halfMaxNanomolar)
    }

    /// Combined **drive** `Σ Cᵢ/Kᵢ` of a class at absolute time `t` (minutes since the replay `start`) —
    /// the competitive-summation quantity *before* the saturating `Σ/(1+Σ)` squash. Unbounded, so unlike
    /// occupancy it keeps its dynamic range and decays cleanly with concentration; it also grows linearly
    /// as substances stack, so it shows co-ingestion loading the same receptor. Pure PK — escalation and
    /// intrinsic efficacy weight the tolerance drive, not the receptor load, so this reads none of them.
    /// Metabolite contributors are ordinary members of the list, so a nordazepam tail keeps loading GABA
    /// after its parent has cleared.
    private nonisolated static func combinedDrive(_ contributors: [Contributor], atMinutes t: Double) -> Double {
        var sumRatio = 0.0
        for c in contributors where t >= c.onset && c.halfMaxNanomolar > 0 {
            sumRatio += c.concentrationNanomolar(afterMinutes: t - c.onset) / c.halfMaxNanomolar
        }
        return sumRatio
    }

    /// Combined fractional occupancy `Σ/(1+Σ)` at `t`. **Saturates** — for a tight-Kᵢ class like the real
    /// benzodiazepines it pins near 1 across a wide concentration range, so it is a poor "how much is
    /// still on board" signal (it reads ~100% for many half-lives after the last dose). Use ``loadTrail``
    /// for clearance/loading; this stays for callers that genuinely want the saturating fraction.
    private nonisolated static func combinedOccupancy(_ contributors: [Contributor], atMinutes t: Double) -> Double {
        let d = combinedDrive(contributors, atMinutes: t)
        return d / (1 + d)
    }

    /// Peak combined drive over the `windowMinutes` before `endMinutes` — the reference the load trail
    /// normalizes against, so "load" reads as a fraction of the user's *own* recent peak rather than an
    /// absolute occupancy that saturates. Samples the grid and each contributor's Tmax (so a short spike
    /// between grid points isn't missed).
    private nonisolated static func recentPeakDrive(
        _ contributors: [Contributor], endMinutes: Double, windowMinutes: Double, stepMinutes: Double,
    ) -> Double {
        let lo = Swift.max(0, endMinutes - windowMinutes)
        var peak = 0.0
        var t = lo
        while t <= endMinutes {
            peak = Swift.max(peak, combinedDrive(contributors, atMinutes: t))
            t += stepMinutes
        }
        for c in contributors {
            let tp = c.onset + c.peakOffsetMinutes
            if tp >= lo, tp <= endMinutes {
                peak = Swift.max(peak, combinedDrive(contributors, atMinutes: tp))
            }
        }
        return peak
    }

    /// Sampled **relative GABA-A load** for one class over `[now − pastHorizonMinutes, now + horizonMinutes]`
    /// at `stepMinutes` spacing: combined drive at each sample as a fraction of the user's recent peak
    /// drive (∈ [0, 1]). This is saturation-immune — it clears to ~0 once the drug is really gone, unlike
    /// absolute occupancy — which is what the withdrawal clock needs (forward only, to place the user on
    /// their own clearance) and what the loading card plots (with a short past window, so the recent doses
    /// loading the receptor are visible). Load is `0` when nothing has been dosed in the reference window.
    /// Empty only when the class isn't driven by any in-window dose. Metabolite tails are included.
    nonisolated static func loadTrail(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        receptorClass: ReceptorClasses.ReceptorClass,
        horizonMinutes: Double, stepMinutes: Double, pastHorizonMinutes: Double = 0,
        lookbackDays: Double = defaultLookbackDays,
    ) -> [(date: Date, load: Double)] {
        guard stepMinutes > 0, horizonMinutes >= 0, pastHorizonMinutes >= 0,
              let prepared = buildClassWork(doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays),
              let work = prepared.work.first(where: { $0.receptorClass == receptorClass })
        else { return [] }
        return loadSamples(
            work.contributors, now: now, totalMinutes: prepared.totalMinutes,
            pastHorizonMinutes: pastHorizonMinutes, horizonMinutes: horizonMinutes,
            stepMinutes: stepMinutes, endsAtHorizon: false,
        )
    }

    /// ``loadTrail(doses:params:now:weightKg:receptorClass:horizonMinutes:stepMinutes:pastHorizonMinutes:lookbackDays:)``
    /// for several classes over the past only, from one ``buildClassWork`` pass, each trail closing
    /// with a sample at `now`. Keyed by class; a requested class no in-window dose drives has no key.
    nonisolated static func loadTrails(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        classes: Set<ReceptorClasses.ReceptorClass>, stepMinutes: Double, pastHorizonMinutes: Double,
        lookbackDays: Double = defaultLookbackDays,
    ) -> [ReceptorClasses.ReceptorClass: [(date: Date, load: Double)]] {
        guard stepMinutes > 0, pastHorizonMinutes >= 0,
              let prepared = buildClassWork(doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays)
        else { return [:] }
        var trails: [ReceptorClasses.ReceptorClass: [(date: Date, load: Double)]] = [:]
        for work in prepared.work where classes.contains(work.receptorClass) {
            trails[work.receptorClass] = loadSamples(
                work.contributors, now: now, totalMinutes: prepared.totalMinutes,
                pastHorizonMinutes: pastHorizonMinutes, horizonMinutes: 0,
                stepMinutes: stepMinutes, endsAtHorizon: true,
            )
        }
        return trails
    }

    /// One class's relative load sampled every `stepMinutes` from `pastHorizonMinutes` before the
    /// replay's end (or its first dose, if later) to `horizonMinutes` after it. With `endsAtHorizon`
    /// the last sample sits exactly on the horizon even when the step does not land there.
    private nonisolated static func loadSamples(
        _ contributors: [Contributor], now: Date, totalMinutes: Double,
        pastHorizonMinutes: Double, horizonMinutes: Double, stepMinutes: Double, endsAtHorizon: Bool,
    ) -> [(date: Date, load: Double)] {
        let start = now.addingTimeInterval(-totalMinutes * 60)
        // Reference peak over the recent past (3 weeks) — long enough to catch the last real dosing spike,
        // short enough that a months-old course doesn't anchor "recent" load.
        var peakDrive = recentPeakDrive(contributors, endMinutes: totalMinutes, windowMinutes: 21 * 24 * 60, stepMinutes: stepMinutes)
        if endsAtHorizon {
            // The step grid can stop short of now, and a dose still absorbing peaks at now.
            peakDrive = Swift.max(peakDrive, combinedDrive(contributors, atMinutes: totalMinutes))
        }
        func load(at t: Double) -> Double {
            peakDrive > 1e-9 ? Swift.min(1, combinedDrive(contributors, atMinutes: t) / peakDrive) : 0
        }
        var points: [(date: Date, load: Double)] = []
        var t = Swift.max(0, totalMinutes - pastHorizonMinutes)
        let end = totalMinutes + horizonMinutes
        while t <= end {
            points.append((start.addingTimeInterval(t * 60), load(at: t)))
            t += stepMinutes
        }
        if endsAtHorizon, let last = points.last, start.addingTimeInterval(end * 60).timeIntervalSince(last.date) > 1 {
            points.append((start.addingTimeInterval(end * 60), load(at: end)))
        }
        return points
    }

    // MARK: - Private

    /// Dedicated executor for the heavy off-main replay: a concurrent, utility-QoS dispatch queue used
    /// directly as a `TaskExecutor` (`DispatchQueue: TaskExecutor`). Pinning the replay here
    /// keeps the ~second-long CPU burst off **both** the main actor and Swift's *shared* cooperative
    /// pool, so it can't stall the UI or starve unrelated structured concurrency — and, unlike a plain
    /// `Task.detached`, it isn't pulled back onto the caller's executor by `NonisolatedNonsendingByDefault`
    /// (SE-0461, enabled project-wide). Concurrent attribute so the `TaskGroup` fan-out actually parallelizes.
    private nonisolated static let replayExecutor = DispatchQueue(
        label: "\(AppIdentity.bundleID).tolerance-replay", qos: .utility, attributes: .concurrent,
    )

    /// Occupancy below which a contributor is treated as fully decayed and dropped from the integration.
    /// At 1e-9 the discarded tail's effect on the ln-shift layers is ≪ 1e-6 (far below the integer-percent
    /// the UI shows); the golden test (`ToleranceGoldenTests`) pins the resulting numbers to the dense
    /// replay within 1e-6 to keep this honest.
    nonisolated static let occupancyPruneEpsilon = 1e-9

    /// Minimum single-dose **peak occupancy** for an engagement to count toward its class (the
    /// meaningfulness gate in ``buildClassWork``). Below ~5% the receptor is barely engaged at a
    /// typical dose, so it shouldn't spawn a card or a contributor (drops weak off-targets such as
    /// ketamine's ~28 µM κ-opioid). Distinct from ``occupancyPruneEpsilon``, which is the numeric
    /// integration tail cutoff.
    nonisolated static let minMeaningfulOccupancy = 0.05

    /// How many times weaker than a substance's **own primary mechanism** an engagement may be and
    /// still count as one of that substance's tolerance mechanisms (the selectivity gate in
    /// ``mechanismYardstickNanomolar(_:)``).
    ///
    /// People titrate a dose against the mechanism they are taking the drug for, so the primary target
    /// sits near half-saturation (`O ≈ 0.5`, concentration ≈ its constant) at an ordinary dose. A
    /// co-engagement whose constant is `N×` higher is then at `≈ 1/(1 + N)` occupancy — 1% at `N = 100`,
    /// a fifth of ``minMeaningfulOccupancy``. So past 100× a target can only clear the occupancy gate
    /// when the primary mechanism is several-fold over-saturated, and the card it spawns says more about
    /// the dose than about the drug. The ratio is relative, never absolute, because the absolute numbers
    /// are not comparable across mechanisms: alcohol works at millimolar (GABA-A ≈ 3 mM, NMDA ≈ 50 mM)
    /// and both of those are real mechanisms, 17× apart.
    ///
    /// Rebound-only classes are excluded from being the yardstick — see ``mechanismYardstickNanomolar(_:)``.
    nonisolated static let mechanismSelectivityWindow = 100.0

    /// A substance's engaged targets **as the tolerance engine reads them**, with each reuptake
    /// transporter reduced to its uptake-function potency. Everything else passes through untouched; it
    /// is the one place the engine narrows a substance's engagements, so the yardstick, the selectivity
    /// gate, the "can't predict yet" list and the contributor builder all agree on the half-max.
    ///
    /// Tolerance to a transporter is tolerance to its *function*: how much reuptake the drug blocks at
    /// the concentrations it reaches. For a receptor measured both ways — a binding affinity (Kᵢ/Kd) and
    /// a functional uptake-inhibition IC₅₀ — the IC₅₀ is therefore the occupancy-relevant constant, even
    /// when it is the weaker number. So when a reuptake-inhibitor receptor carries a functional IC₅₀
    /// engagement, its binding-affinity engagements are dropped from the tolerance view; the receptor is
    /// represented by the IC₅₀ alone. A receptor with only a binding Kᵢ keeps it (the IC₅₀ was never
    /// measured, not measured and discarded), and the binding Kᵢ still feeds the comparative class
    /// signature and the affinity tiers, which read the full engagement set directly.
    ///
    /// The rule is mechanism-general, not substance-specific. Sertraline is the case it was written for
    /// — its DAT binding Kᵢ (25 nM) is ~13× tighter than its DA-uptake IC₅₀ (315 nM, Owens 2001), and
    /// reading the binding value made an SSRI model a stimulant-tolerance curve at an antidepressant
    /// dose. Across the library it also switches methylphenidate's NET and naphyrone's DAT/SERT to their
    /// functional constants; neither loses a tolerance class (the functional values stay well inside the
    /// selectivity window of each drug's primary transporter), so the only class-level effect is
    /// sertraline shedding the spurious stimulant card.
    nonisolated static func toleranceTargets(
        _ p: PharmacologyParameters,
    ) -> [PharmacologyParameters.TargetEngagement] {
        let functionalUptakeBases = Set(
            p.targets
                .filter { $0.action == .reuptakeInhibitor && $0.kind == .ic50 }
                .map(\.targetBase),
        )
        guard !functionalUptakeBases.isEmpty else { return p.targets }
        // Preserves the tightest-first order (a filter never reorders), which the yardstick's
        // first-match scan and the contributor builder's per-receptor dedup both depend on.
        return p.targets.filter { engagement in
            !(engagement.action == .reuptakeInhibitor
                && engagement.kind != .ic50
                && functionalUptakeBases.contains(engagement.targetBase))
        }
    }

    /// The half-max constant of a substance's **tightest tolerance-bearing engagement** — the
    /// denominator of the selectivity gate above. `nil` when the substance engages no tolerance class.
    ///
    /// Reads ``toleranceTargets(_:)`` (still tightest-first), so a reuptake transporter contributes its
    /// uptake-function IC₅₀, not its tighter binding affinity — and this is a first-match scan. A
    /// rebound-only class (``ReceptorClasses/ReceptorClass/hostsReboundWarningOnly``) cannot be the
    /// yardstick: those model a discontinuation rebound rather than a tolerance curve, and a
    /// sub-nanomolar adrenergic affinity would otherwise disqualify every real mechanism the substance
    /// has (CBG binds α₂ at 0.2 nM and CB1 at 380 nM — CB1 is still what CBG does).
    private nonisolated static func mechanismYardstickNanomolar(_ p: PharmacologyParameters) -> Double? {
        toleranceTargets(p).first {
            let cls = ReceptorClasses.classify(target: $0.target, action: $0.action)
            return cls != .unknown && !cls.hostsReboundWarningOnly && $0.halfMaxNanomolar > 0
        }?.halfMaxNanomolar
    }

    /// Whether `engagement` is close enough to the substance's own primary mechanism to be one of its
    /// tolerance mechanisms — the selectivity gate (``mechanismSelectivityWindow``). Applied wherever a
    /// target is turned into class membership, so the contributor path, the missing-PK fallback and the
    /// "can't predict yet" list all agree on which mechanisms a substance has.
    private nonisolated static func withinSelectivityWindow(
        _ engagement: PharmacologyParameters.TargetEngagement, yardstick: Double?,
    ) -> Bool {
        guard let yardstick, yardstick > 0 else { return true }
        return engagement.halfMaxNanomolar <= mechanismSelectivityWindow * yardstick
    }

    /// One substance-dose's contribution to one target: PK shape + the nM prefactor + that target's
    /// half-saturation constant, plus the `[onset, expiry]` active window that bounds the integration.
    private nonisolated struct Contributor {
        let onset: Double
        let expiry: Double
        let ke: Double
        let ka: Double
        let prefactorNanomolar: Double
        /// The dose's integrated free-concentration curve in nM, for a substance whose elimination is
        /// **capacity-limited** (ethanol): `dC/dt = absorption − Vmax·C/(Km+C)` has no closed form, so
        /// the shape is sampled once per dose and read back by interpolation. `nil` for the
        /// first-order contributors, which multiply ``prefactorNanomolar`` by the Bateman shape.
        let track: PKModel.ConcentrationTrack?
        let halfMaxNanomolar: Double
        let confidence: ConfidenceTier
        /// Dose-relative **escalation** factor `dose ÷ the substance's heavy ceiling` for the dose
        /// that spawned this contributor — the deep-layer gate's signal (`0` when the substance has
        /// no reference dose, which keeps the gate closed). Identical across all of a dose's targets.
        let escalation: Double
        /// Whether the source substance suppresses serotonin synthesis (§3.4) — drives the SERT class's
        /// slow synthesis pool. `true` only for the MDMA-type entactogens; the fallback surrogates
        /// follow their representative (MDMA ⇒ `true`). Identical across all of a dose's targets.
        let suppressesSynthesis: Bool
        /// Source substance's **intrinsic efficacy** ∈ (0, 1] (§5c) — scales the adaptive/synthesis
        /// tolerance *drive* this contributor produces, so a partial agonist (mitragynine) entrenches
        /// less per unit occupancy. `1` for a full agonist / unknown. Identical across a dose's targets.
        let intrinsicEfficacy: Double
        /// Whether this contributor is a **spawned active metabolite** rather than a real logged
        /// dose. Its onset is the parent's onset + Tmax, which is not a dosing event — so it must be
        /// excluded from ``scheduleRegularityFactor`` (else a regular daily course reads as irregular,
        /// its cadence halved by the interleaved metabolite onsets).
        var isMetabolite = false

        /// Free concentration (nM) `dt` minutes after this contributor's onset — the one place the
        /// two elimination shapes meet, so every consumer (the drive sum, the peak, the active
        /// window) reads a capacity-limited dose the same way it reads a first-order one.
        func concentrationNanomolar(afterMinutes dt: Double) -> Double {
            guard dt >= 0 else { return 0 }
            if let track { return track.value(atMinutes: dt) }
            return prefactorNanomolar * PKModel.concentration(at: dt, ke: ke, ka: ka)
        }

        /// Minutes from onset to this contributor's peak concentration.
        var peakOffsetMinutes: Double {
            track?.peakMinutes ?? PKModel.tmax(ke: ke, ka: ka)
        }
    }

    /// One co-active substance's tolerance-modulation contribution at one affected class.
    private nonisolated struct ModulatorContributor {
        let onset: Double
        let expiry: Double
        let ke: Double
        let ka: Double
        let prefactorNanomolar: Double
        /// The integrated curve for a capacity-limited modulator — see ``Contributor/track``.
        let track: PKModel.ConcentrationTrack?
        let halfMaxNanomolar: Double
        let muFactor: Double

        /// Free concentration (nM) `dt` minutes after onset, by whichever elimination shape applies.
        func concentrationNanomolar(afterMinutes dt: Double) -> Double {
            guard dt >= 0 else { return 0 }
            if let track { return track.value(atMinutes: dt) }
            return prefactorNanomolar * PKModel.concentration(at: dt, ke: ke, ka: ka)
        }
    }

    /// Minutes after onset by which this contributor's occupancy has decayed below
    /// ``occupancyPruneEpsilon`` — its active-window length. Inverts the Hill isotherm and the
    /// one-compartment decay tail: occupancy `< ε ⇔ C < ε/(1−ε)·K`, and on the tail
    /// `C ≈ prefactor·(ka/(ka−ke))·e^{−ke·dt}`, so `dt = ln(peakAmp / Cthreshold) / ke`. Always covers at
    /// least the absorption peak (`Tmax`) so a contributor is never dropped before it has acted, and the
    /// `ka/(ka−ke)` coefficient over-estimates the amplitude, so the window errs long (safe).
    private nonisolated static func decayWindowMinutes(
        ke: Double, ka: Double, prefactorNanomolar: Double, halfMaxNanomolar: Double,
        epsOcc: Double = occupancyPruneEpsilon, track: PKModel.ConcentrationTrack? = nil,
    ) -> Double {
        guard halfMaxNanomolar > 0 else { return 0 }
        // A capacity-limited dose states its own window: the concentration reaches zero rather than
        // trailing an exponential, so the grid's crossing is the window, with no tail to extrapolate.
        if let track {
            return Swift.max(
                track.peakMinutes * 1.5,
                track.endMinutes(atOrBelow: (epsOcc / (1 - epsOcc)) * halfMaxNanomolar),
            )
        }
        guard ke > 0, ka > 0, prefactorNanomolar > 0 else { return 0 }
        let tmax = PKModel.tmax(ke: ke, ka: ka)
        let cThreshold = (epsOcc / (1 - epsOcc)) * halfMaxNanomolar
        let coeff = abs(ka - ke) < 1e-10 ? 1 : ka / (ka - ke)
        let peakAmp = prefactorNanomolar * Swift.max(coeff, 1e-300)
        let ratio = peakAmp / cThreshold
        let dtTail = ratio > 1 ? log(ratio) / ke : 0
        return Swift.max(tmax * 1.5, dtTail)
    }

    /// Integrate one class's three right-shift layers (`sAcute`/`sAdaptive`/`sDeep`) over
    /// `[0, totalMinutes]`, fine-stepping only inside the contributors' merged active windows and
    /// crossing idle gaps with the exact closed-form layer decay (see
    /// ``simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)``).
    private nonisolated static func integrateTarget(
        contributors rawContributors: [Contributor],
        modulators rawModulators: [ModulatorContributor],
        params: ReceptorClasses.Parameters,
        totalMinutes: Double,
        step: Double,
        regularityFactor: Double = 1,
    ) -> (sAcute: Double, sAdaptive: Double, sDeep: Double, sSynthesis: Double, sAcuteSafety: Double, sAdaptiveSafety: Double, chronicExposure: Double, effectShifts: [ReceptorClasses.EffectAxis: Double]) {
        var sAcute = 0.0
        var sAdaptive = 0.0
        var sDeep = 0.0
        // The slow serotonin-synthesis pool — gated per-cell on whether any currently-active
        // contributor is a synthesis suppressor (MDMA-type), so the SERT class recovers over weeks for
        // entactogens but only days for the cathinones. `0` for every class with `synthesisShiftMax 0`.
        var sSynthesis = 0.0
        // The chronicity duty-cycle accumulator (§2) — the leaky time-averaged occupancy that gates the
        // deep layer. Reaches months of history via the 1-year replay window (see `defaultLookbackDays`).
        var chronicExposure = 0.0
        // The differential safety endpoint's two parallel ln-shift layers — acute + adaptive
        // only, no deep, no escalation gate; driven by the same occupancy. Left at 0 when the class has
        // no endpoint (the result then `exp`s to a neutral `1`).
        var sAcuteSafety = 0.0
        var sAdaptiveSafety = 0.0
        let safetyEndpoint = params.safetyEndpoint
        // The effect-ladder endpoints (§5): one adaptive-only ln-shift per effect, same occupancy, its
        // own kinetics. Parallel to `sEffect` by index. Empty for non-ladder classes.
        let effectEndpoints = params.effectEndpoints
        var sEffect = [Double](repeating: 0, count: effectEndpoints.count)
        func effectShifts() -> [ReceptorClasses.EffectAxis: Double] {
            guard !effectEndpoints.isEmpty else { return [:] }
            return Dictionary(uniqueKeysWithValues: effectEndpoints.indices.map { (effectEndpoints[$0].axis, exp(sEffect[$0])) })
        }
        guard totalMinutes > 0, step > 0, !rawContributors.isEmpty else {
            return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts())
        }

        let contributors = rawContributors.sorted { $0.onset < $1.onset }
        let modulators = rawModulators.sorted { $0.onset < $1.onset }

        // Merge contributor windows into the disjoint intervals where *some* contributor is active
        // (occupancy ≥ ε). Outside them occupancy is 0, so every layer decays toward 0 analytically —
        // no need to walk the grid.
        var merged: [(lo: Double, hi: Double)] = []
        for c in contributors {
            if var last = merged.last, c.onset <= last.hi {
                last.hi = Swift.max(last.hi, c.expiry)
                merged[merged.count - 1] = last
            } else {
                merged.append((c.onset, c.expiry))
            }
        }

        let lastCell = Int((totalMinutes / step).rounded(.up)) - 1
        guard lastCell >= 0 else { return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts()) }

        /// Closed-form recovery over an idle span of `minutes` (occupancy ≡ 0): each ln-shift layer
        /// decays toward 0 (with no active contributor the escalation gate is closed anyway, so deep
        /// only relaxes). Exact for the linear leaky integrators. The safety endpoint's two layers
        /// decay on their own time-constants — the opioid respiratory layer recovers *faster* than
        /// the analgesic adaptive (τ 10 d vs 20 d), the source of the reset-after-break overdose gap.
        func recover(_ minutes: Double) {
            guard minutes > 0 else { return }
            sAcute *= exp(-minutes / params.tauAcuteMinutes)
            sAdaptive *= exp(-minutes / params.tauAdaptiveMinutes)
            sDeep *= exp(-minutes / params.tauDeepMinutes)
            sSynthesis *= exp(-minutes / params.tauSynthesisMinutes)
            chronicExposure *= exp(-minutes / ReceptorClasses.tauChronicExposureMinutes)
            if let safetyEndpoint {
                sAcuteSafety *= exp(-minutes / safetyEndpoint.tauAcuteMinutes)
                sAdaptiveSafety *= exp(-minutes / safetyEndpoint.tauAdaptiveMinutes)
            }
            for i in effectEndpoints.indices {
                sEffect[i] *= exp(-minutes / effectEndpoints[i].tauAdaptiveMinutes)
            }
        }

        var activeContributors: [Contributor] = []
        var activeModulators: [ModulatorContributor] = []
        var nextContributor = 0
        var nextModulator = 0
        var lastSteppedCell = -1 // index of the last grid cell that was fine-stepped

        for interval in merged {
            // Cells (interior midpoint = (index + 0.5)·step) whose midpoint falls inside this window.
            let firstCell = Swift.max(0, Int((interval.lo / step - 0.5).rounded(.up)))
            let lastCellInRun = Swift.min(lastCell, Int((interval.hi / step - 0.5).rounded(.down)))
            guard firstCell <= lastCellInRun else { continue }

            // Jump the idle cells between the last fine-stepped cell and this run.
            if firstCell > lastSteppedCell + 1 {
                recover(Double(firstCell - lastSteppedCell - 1) * step)
            }

            for cell in firstCell ... lastCellInRun {
                let cellStart = Double(cell) * step
                let cellLength = Swift.min(step, totalMinutes - cellStart)
                if cellLength <= 0 { break }
                let midpoint = cellStart + cellLength / 2

                while nextContributor < contributors.count, contributors[nextContributor].onset <= midpoint {
                    activeContributors.append(contributors[nextContributor]); nextContributor += 1
                }
                while nextModulator < modulators.count, modulators[nextModulator].onset <= midpoint {
                    activeModulators.append(modulators[nextModulator]); nextModulator += 1
                }

                // Combined occupancy via **Gaddum competitive summation** (§4): `Σ(Cᵢ/Kᵢ)/(1 + Σ(Cᵢ/Kᵢ))`,
                // the correct form for several ligands competing at one shared target. It reduces exactly
                // to `C/(C+K)` for a single ligand (so single-substance behavior is unchanged) but does
                // not over-count co-occupancy the way the probabilistic union `1 − ∏(1 − Oᵢ)` did (two
                // half-sat ligands → 0.667, not 0.75). Accumulated inline while compacting expired
                // contributors in place — no per-cell allocation (the hot path over a dense log). The
                // peak escalation among the *currently-active* contributors drives the deep gate.
                var sumRatio = 0.0
                // Σ efficacyᵢ·(Cᵢ/Kᵢ) — the numerator of the occupancy-weighted intrinsic efficacy that
                // scales the adaptive/synthesis drive (§5c).
                var sumEffRatio = 0.0
                var maxEscalation = 0.0
                // Whether any currently-active contributor suppresses serotonin synthesis (§3.4) —
                // the slow synthesis pool's drive (OR over survivors).
                var anySynthesisSuppressor = false
                var writeIndex = 0
                for readIndex in activeContributors.indices {
                    let contributor = activeContributors[readIndex]
                    if contributor.expiry < midpoint { continue }
                    if writeIndex != readIndex { activeContributors[writeIndex] = contributor }
                    writeIndex += 1
                    if contributor.escalation > maxEscalation { maxEscalation = contributor.escalation }
                    if contributor.suppressesSynthesis { anySynthesisSuppressor = true }
                    let concentration = contributor.concentrationNanomolar(afterMinutes: midpoint - contributor.onset)
                    if concentration > 0 {
                        let ratio = concentration / contributor.halfMaxNanomolar
                        sumRatio += ratio
                        sumEffRatio += contributor.intrinsicEfficacy * ratio
                    }
                }
                if writeIndex < activeContributors.count {
                    activeContributors.removeLast(activeContributors.count - writeIndex)
                }
                let occupancy = sumRatio / (1 + sumRatio)
                // Occupancy-weighted intrinsic efficacy of the currently-bound contributors (§5c): full
                // agonists (efficacy 1) leave the drive unchanged and every single-full-agonist golden is
                // untouched; a partial-agonist-dominated class (mitragynine at μ) entrenches less. `1`
                // when nothing is bound this cell (no drive accrues then anyway).
                let efficacyDrive = sumRatio > 0 ? sumEffRatio / sumRatio : 1

                // μ(t): tolerance-modulation factor driving the adaptive layer only,
                // same inline-compaction pattern.
                var modulation = 1.0
                if !activeModulators.isEmpty {
                    var modWriteIndex = 0
                    for readIndex in activeModulators.indices {
                        let modulator = activeModulators[readIndex]
                        if modulator.expiry < midpoint { continue }
                        if modWriteIndex != readIndex { activeModulators[modWriteIndex] = modulator }
                        modWriteIndex += 1
                        let freeConcentration = modulator.concentrationNanomolar(afterMinutes: midpoint - modulator.onset)
                        if freeConcentration > 0 {
                            let presence = freeConcentration / (modulator.halfMaxNanomolar + freeConcentration)
                            modulation *= (1 - (1 - modulator.muFactor) * presence)
                        }
                    }
                    if modWriteIndex < activeModulators.count {
                        activeModulators.removeLast(activeModulators.count - modWriteIndex)
                    }
                }

                // Chronicity duty-cycle accumulator (§2): a leaky integrator toward the current occupancy
                // (shiftMax 1, drive 1, τ≈21 d) — it sits near the time-averaged occupancy, so many
                // doses/day → high, once-daily therapeutic → ~0.1–0.2, occasional → ~0.
                chronicExposure = PDModel.stepShift(
                    current: chronicExposure, shiftMax: 1, occupancy: occupancy, drive: 1,
                    dtMinutes: cellLength, tauMinutes: ReceptorClasses.tauChronicExposureMinutes,
                )

                // Advance the ln-shift layers. The **deep** layer's drive is the product of two
                // smoothsteps (§2): how *heavy* dosing is (magnitude, on the dose-relative escalation) ×
                // how *sustained* it is (chronicity, on `chronicExposure`). Neither alone suffices — a
                // heavy one-off binge or a therapeutic daily dose both stay dark; deep entrenches only
                // under sustained heavy use. Magnitude keys on escalation because saturating occupancy
                // makes therapeutic and heavy dosing look identical at the receptor.
                sAcute = PDModel.stepShift(
                    current: sAcute, shiftMax: params.acuteShiftMax, occupancy: occupancy,
                    drive: 1, dtMinutes: cellLength, tauMinutes: params.tauAcuteMinutes,
                )
                let magnitude = PDModel.smoothstepGate(
                    maxEscalation, threshold: ReceptorClasses.deepMagnitudeThreshold, width: ReceptorClasses.deepMagnitudeWidth,
                )
                let chronicity = PDModel.smoothstepGate(
                    chronicExposure, threshold: ReceptorClasses.deepChronicityThreshold, width: ReceptorClasses.deepChronicityWidth,
                )
                let gate = magnitude * chronicity
                // The adaptive layer's gain also carries the schedule-regularity factor (experimental,
                // low-confidence): the same exposure on a regular cadence anticipates more than erratic
                // dosing. `1` for perfectly regular (and for < 3 doses), ≤ 1 for erratic — never boosts.
                sAdaptive = PDModel.stepShift(
                    current: sAdaptive, shiftMax: params.adaptiveShiftMax, occupancy: occupancy,
                    drive: modulation * efficacyDrive * regularityFactor, dtMinutes: cellLength,
                    tauMinutes: params.tauAdaptiveMinutes,
                )
                sDeep = PDModel.stepShift(
                    current: sDeep, shiftMax: params.deepShiftMax, occupancy: occupancy,
                    drive: gate, dtMinutes: cellLength, tauMinutes: params.tauDeepMinutes,
                )
                // The slow synthesis pool (§3.4): same occupancy, driven only while a
                // synthesis-suppressing contributor is active — so MDMA-type entactogens build this
                // weeks-τ pool while the cathinone releasers (drive 0) never do. Inert for every class
                // whose `synthesisShiftMax` is 0 (no shift accrues regardless of the drive).
                sSynthesis = PDModel.stepShift(
                    current: sSynthesis, shiftMax: params.synthesisShiftMax, occupancy: occupancy,
                    drive: (anySynthesisSuppressor ? 1 : 0) * efficacyDrive, dtMinutes: cellLength,
                    tauMinutes: params.tauSynthesisMinutes,
                )

                // The differential safety endpoint's two parallel layers — same occupancy,
                // its own kinetics, no deep and no escalation gate. The acute layer is `drive: 1`; the
                // adaptive layer shares the primary's tolerance-modulation `μ`.
                if let safetyEndpoint {
                    sAcuteSafety = PDModel.stepShift(
                        current: sAcuteSafety, shiftMax: safetyEndpoint.acuteShiftMax, occupancy: occupancy,
                        drive: 1, dtMinutes: cellLength, tauMinutes: safetyEndpoint.tauAcuteMinutes,
                    )
                    sAdaptiveSafety = PDModel.stepShift(
                        current: sAdaptiveSafety, shiftMax: safetyEndpoint.adaptiveShiftMax, occupancy: occupancy,
                        drive: modulation, dtMinutes: cellLength, tauMinutes: safetyEndpoint.tauAdaptiveMinutes,
                    )
                }

                // The effect-ladder endpoints (§5) — adaptive-only, same occupancy and the primary's
                // tolerance-modulation μ, each on its own kinetics. A `shiftMax 0` endpoint (anxiolysis,
                // memory, coordination) never accrues, so its shift stays exp(0) = 1: no tolerance.
                for i in effectEndpoints.indices {
                    sEffect[i] = PDModel.stepShift(
                        current: sEffect[i], shiftMax: effectEndpoints[i].adaptiveShiftMax, occupancy: occupancy,
                        drive: modulation, dtMinutes: cellLength, tauMinutes: effectEndpoints[i].tauAdaptiveMinutes,
                    )
                }
            }
            lastSteppedCell = lastCellInRun
        }

        // Final idle tail from the last fine-stepped cell to `now` (covers a partial last cell exactly).
        recover(totalMinutes - Double(lastSteppedCell + 1) * step)
        return (sAcute, sAdaptive, sDeep, sSynthesis, sAcuteSafety, sAdaptiveSafety, chronicExposure, effectShifts())
    }

    // MARK: - Persistence (cache)

    /// Reload the cached per-class snapshot. The `ToleranceState.target` column stores the
    /// ``ReceptorClasses/ReceptorClass`` raw value (the entity is a disposable cache; the column
    /// name is kept to avoid a non-additive rename). Sub-targets aren't persisted — they're recomputed
    /// on the next replay, which the background refresh kicks off at launch anyway.
    private func loadCachedSnapshot() {
        guard let context else { return }
        guard let rows = try? context.fetch(FetchDescriptor<ToleranceState>()) else { return }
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
        states = loaded
    }

    /// The newest ``persist(_:now:)`` call; a persist task writes only while it is still the newest.
    private nonisolated static let persistGeneration = Mutex(0)

    /// Write the durable ``ToleranceState`` cache **off the main actor**, on
    /// ``DatabaseActor``.
    ///
    /// The save is a SwiftData store flush, measured at ~190 ms on the main thread at launch, so it
    /// runs off main. These rows are a *cache*, written only here and re-read only at
    /// launch via ``loadCachedSnapshot()``; the in-memory ``states`` are the live source of truth the
    /// UI observes. Running the write on the shared database actor keeps concurrent persists ordered
    /// (last writer wins *deterministically*) alongside every other background database operation;
    /// the 2 s debounce and signature gate make overlap rare.
    ///
    /// The save runs under a ``BackgroundActivity``. A dose-log tick can arrive while the app is in
    /// the background (a notification action, a watch-logged dose, a background launch), and the
    /// replay it starts finishes seconds later; a save still committing when iOS suspends the app
    /// holds a lock on the App Group store, which RunningBoard punishes with a `0xdead10cc` kill.
    /// When the system refuses the hold, the save is skipped: the in-memory ``states`` stay current,
    /// and the next launch's replay rewrites the cache. Waiting for the hold is a suspension point, so
    /// a persist that a newer one overtook while waiting steps aside and leaves the write to it.
    private func persist(_ computed: [ReceptorClasses.ReceptorClass: ClassTolerance], now: Date) {
        guard let container else { return }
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

            for (receptorClass, t) in computed {
                let key = receptorClass.rawValue
                if let row = byKey[key] {
                    row.sAcute = t.sAcute
                    row.sAdaptive = t.sAdaptive
                    row.sDeep = t.sDeep
                    row.sSynthesis = t.sSynthesis
                    row.chronicExposure = t.chronicExposure
                    row.lastUpdated = now
                } else {
                    context.insert(ToleranceState(
                        target: key, sAcute: t.sAcute, sAdaptive: t.sAdaptive,
                        sDeep: t.sDeep, sSynthesis: t.sSynthesis,
                        chronicExposure: t.chronicExposure, lastUpdated: now,
                    ))
                }
                byKey[key] = nil
            }
            // Leftover rows: a key that is not a class raw value (a per-receptor key from an older cache
            // shape) is deleted. A class no longer driven by any in-window dose is reset to naïve
            // (all layers 0 ⇒ S = 1) rather than deleted (stable row set; a recovered class reads rested).
            for (key, stale) in byKey {
                if ReceptorClasses.ReceptorClass(rawValue: key) == nil {
                    context.delete(stale)
                } else {
                    stale.sAcute = 0
                    stale.sAdaptive = 0
                    stale.sDeep = 0
                    stale.sSynthesis = 0
                    stale.chronicExposure = 0
                    stale.lastUpdated = now
                }
            }

            try? context.save()
        }
    }
}
