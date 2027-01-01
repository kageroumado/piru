import Foundation

/// The pure replay core: a `Sendable` dose log in, per-class tolerance out. It holds no state, reads
/// no singleton and touches no database, so the calibration gate is literally a replay of a synthetic
/// log.
enum ToleranceReplay {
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
    /// gate and is hard to make provably equal to a full replay. If profiling ever shows the yearly
    /// replay matters, a suffix-resume checkpoint is the follow-up optimization.
    nonisolated static let defaultLookbackDays = 365.0

    // The replay turns a dose log into per-target tolerance state. It is pure aside from the injected
    // `resolve` closure (production passes `SubstanceStore`), so the gate runs without a container or
    // singleton. Each substance contributes a time-resolved occupancy curve at every target it engages
    // (absolute molar concentration → Hill occupancy); contributions at a *shared* target combine via
    // `PDModel.competitiveOccupancy(_:)`, and that combined occupancy drives the per-class three-layer
    // right-shift `S(t)` with the class's `ReceptorClasses.Parameters`.

    /// A `Sendable` snapshot of one logged dose, so the heavy replay can run **off the main actor**
    /// (a SwiftData `DoseEntry` is a non-`Sendable` `@Model` and can't cross an isolation boundary).
    /// The unit→mg conversion is done while building the snapshot (on the actor that owns the entry).
    nonisolated struct SimDose {
        let substance: String
        let amountMg: Double?
        let timestamp: Date
        var release: ProductRelease?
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
        let doses = ToleranceStore.replayDoses(from: ToleranceStore.snapshots(of: entries))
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
    /// carries an **active window** `[onset, expiry]`
    /// (``ToleranceLayers/decayWindowMinutes(ke:ka:prefactorNanomolar:halfMaxNanomolar:epsOcc:track:kinetics:)``
    /// — where its occupancy crosses ``ToleranceLayers/occupancyPruneEpsilon``), and per target the
    /// integrator (1) fine-steps the 30-min grid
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
        guard let prepared = ClassWork.build(
            doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays,
        ) else { return [:] }

        var result = [ReceptorClasses.ReceptorClass: ClassTolerance](minimumCapacity: prepared.work.count)
        for work in prepared.work {
            result[work.receptorClass] = ToleranceLayers.tolerance(
                for: work, totalMinutes: prepared.totalMinutes, step: timestepMinutes,
            )
        }
        return result
    }

    /// Concurrent sibling of ``simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` —
    /// identical inputs and output, but the independent per-target replays are fanned out across a
    /// `TaskGroup`. This is the path the background ``ToleranceStore/recompute(from:now:)`` takes (via ``computeOffMain``,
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
        guard let prepared = ClassWork.build(
            doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays,
        ) else { return [:] }
        let totalMinutes = prepared.totalMinutes
        let step = timestepMinutes

        return await withTaskGroup(of: ClassTolerance.self) { group in
            for work in prepared.work {
                group.addTask { ToleranceLayers.tolerance(for: work, totalMinutes: totalMinutes, step: step) }
            }
            var result = [ReceptorClasses.ReceptorClass: ClassTolerance](minimumCapacity: prepared.work.count)
            for await state in group {
                result[state.receptorClass] = state
            }
            return result
        }
    }

    /// Run the parallel replay off the main actor and off the shared cooperative pool by pinning it to
    /// ``replayExecutor``. `withTaskExecutorPreference` makes that pin apply to the whole operation *and*
    /// the `TaskGroup` children spawned inside ``simulateConcurrently(doses:params:now:weightKg:...)`` —
    /// and, because the preference is explicit, it also overrides `NonisolatedNonsendingByDefault`
    /// (SE-0461), which would otherwise run this nonisolated async work back on the caller's (main) actor.
    /// Structured (cancellation propagates) — no manual continuation, no `concurrentPerform`.
    nonisolated static func computeOffMain(
        doses: [SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
    ) async -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        await withTaskExecutorPreference(replayExecutor) {
            await simulateConcurrently(doses: doses, params: params, now: now, weightKg: weightKg)
        }
    }

    /// Partition the log by substance and replay each partition through the pure
    /// ``simulate(doses:params:now:weightKg:timestepMinutes:lookbackDays:)`` core, so
    /// every substance's contribution is modeled with the same physiology but in isolation. Runs on the
    /// dedicated ``replayExecutor`` with the per-substance replays fanned out across a `TaskGroup`.
    nonisolated static func computePerSubstanceOffMain(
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

    /// Dedicated executor for the heavy off-main replay: a concurrent, utility-QoS dispatch queue used
    /// directly as a `TaskExecutor` (`DispatchQueue: TaskExecutor`). Pinning the replay here with
    /// `withTaskExecutorPreference` keeps the ~second-long CPU burst off **both** the main actor and
    /// Swift's *shared* cooperative pool, so it can't stall the UI or starve unrelated structured
    /// concurrency. Concurrent attribute so the `TaskGroup` fan-out actually parallelizes.
    nonisolated static let replayExecutor = DispatchQueue(
        label: "\(AppIdentity.bundleID).tolerance-replay", qos: .utility, attributes: .concurrent,
    )
}
