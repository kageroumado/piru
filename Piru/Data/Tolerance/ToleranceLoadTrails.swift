import Foundation

/// The relative-load trails Receptor Load and the GABA loading card draw, read from the same
/// pharmacology and replay preparation as the tolerance snapshot.
enum ToleranceLoadTrails {
    /// Forward relative-load curve for one class from `now` (∈ [0, 1], fraction of the user's recent peak
    /// drive) — the saturation-immune clearance the withdrawal clock and the receptor-loading card read.
    /// Resolves pharmacology + body weight exactly as ``ToleranceStore/recompute(from:now:)`` does, then
    /// evaluates the class's active contributors off main.
    static func loadTrail(
        for receptorClass: ReceptorClasses.ReceptorClass,
        from entries: [DoseEntry],
        store: ToleranceStore = .shared,
        now: Date = .now,
        pastHorizon: TimeInterval = 0,
        horizon: TimeInterval = 21 * 86_400,
        step: TimeInterval = 3 * 3_600,
    ) async -> [(date: Date, load: Double)] {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let doses = ToleranceStore.replayDoses(from: ToleranceStore.snapshots(of: entries))
        let params = await store.parameters(for: doses)
        return loadTrail(
            doses: doses, params: params, now: now, weightKg: weightKg,
            receptorClass: receptorClass, horizonMinutes: horizon / 60, stepMinutes: step / 60,
            pastHorizonMinutes: pastHorizon / 60,
        )
    }

    /// The past relative-load trail of every class in `classes` over `[now − pastHorizon, now]`, keyed
    /// by class; a class no in-window dose drives has no key. One pharmacology read and one replay
    /// preparation serve all the classes, off the main actor, and every trail ends with a sample at
    /// `now` whatever the step. The values match ``loadTrail(for:from:store:now:pastHorizon:horizon:step:)``
    /// at every sample the two share.
    static func loadTrails(
        for classes: Set<ReceptorClasses.ReceptorClass>,
        from entries: [DoseEntry],
        store: ToleranceStore = .shared,
        now: Date = .now,
        pastHorizon: TimeInterval,
        step: TimeInterval,
    ) async -> [ReceptorClasses.ReceptorClass: [(date: Date, load: Double)]] {
        let weightKg = UserProfileStore.shared.effectiveWeightKg
        let doses = ToleranceStore.replayDoses(from: ToleranceStore.snapshots(of: entries))
        let params = await store.parameters(for: doses)
        return await loadTrailsOffMain(
            doses: doses, params: params, now: now, weightKg: weightKg, classes: classes,
            stepMinutes: step / 60, pastHorizonMinutes: pastHorizon / 60,
        )
    }

    /// Sampled **relative GABA-A load** for one class over `[now − pastHorizonMinutes, now + horizonMinutes]`
    /// at `stepMinutes` spacing: combined drive at each sample as a fraction of the user's recent peak
    /// drive (∈ [0, 1]). This is saturation-immune — it clears to ~0 once the drug is really gone, unlike
    /// absolute occupancy — which is what the withdrawal clock needs (forward only, to place the user on
    /// their own clearance) and what the loading card plots (with a short past window, so the recent doses
    /// loading the receptor are visible). Load is `0` when nothing has been dosed in the reference window.
    /// Empty only when the class isn't driven by any in-window dose. Metabolite tails are included.
    nonisolated static func loadTrail(
        doses: [ToleranceReplay.SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        receptorClass: ReceptorClasses.ReceptorClass,
        horizonMinutes: Double, stepMinutes: Double, pastHorizonMinutes: Double = 0,
        lookbackDays: Double = ToleranceReplay.defaultLookbackDays,
    ) -> [(date: Date, load: Double)] {
        guard stepMinutes > 0, horizonMinutes >= 0, pastHorizonMinutes >= 0,
              let prepared = ClassWork.build(doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays),
              let work = prepared.work.first(where: { $0.receptorClass == receptorClass })
        else { return [] }
        return loadSamples(
            work.contributors, now: now, totalMinutes: prepared.totalMinutes,
            pastHorizonMinutes: pastHorizonMinutes, horizonMinutes: horizonMinutes,
            stepMinutes: stepMinutes, endsAtHorizon: false,
        )
    }

    /// ``loadTrails(doses:params:now:weightKg:classes:stepMinutes:pastHorizonMinutes:lookbackDays:)``
    /// on ``ToleranceReplay/replayExecutor``, like the other replays.
    @concurrent
    nonisolated static func loadTrailsOffMain(
        doses: [ToleranceReplay.SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        classes: Set<ReceptorClasses.ReceptorClass>, stepMinutes: Double, pastHorizonMinutes: Double,
    ) async -> [ReceptorClasses.ReceptorClass: [(date: Date, load: Double)]] {
        await withTaskExecutorPreference(ToleranceReplay.replayExecutor) {
            loadTrails(
                doses: doses, params: params, now: now, weightKg: weightKg, classes: classes,
                stepMinutes: stepMinutes, pastHorizonMinutes: pastHorizonMinutes,
            )
        }
    }

    /// ``loadTrail(doses:params:now:weightKg:receptorClass:horizonMinutes:stepMinutes:pastHorizonMinutes:lookbackDays:)``
    /// for several classes over the past only, from one
    /// ``ClassWork/build(doses:params:now:weightKg:lookbackDays:inclusionEnd:)`` pass, each trail closing
    /// with a sample at `now`. Keyed by class; a requested class no in-window dose drives has no key.
    nonisolated static func loadTrails(
        doses: [ToleranceReplay.SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        classes: Set<ReceptorClasses.ReceptorClass>, stepMinutes: Double, pastHorizonMinutes: Double,
        lookbackDays: Double = ToleranceReplay.defaultLookbackDays,
    ) -> [ReceptorClasses.ReceptorClass: [(date: Date, load: Double)]] {
        guard stepMinutes > 0, pastHorizonMinutes >= 0,
              let prepared = ClassWork.build(doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays)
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
        _ contributors: [ToleranceLayers.Contributor], now: Date, totalMinutes: Double,
        pastHorizonMinutes: Double, horizonMinutes: Double, stepMinutes: Double, endsAtHorizon: Bool,
    ) -> [(date: Date, load: Double)] {
        let start = now.addingTimeInterval(-totalMinutes * 60)
        // Reference peak over the recent past (3 weeks) — long enough to catch the last real dosing spike,
        // short enough that a months-old course doesn't anchor "recent" load.
        var peakDrive = ToleranceLayers.recentPeakDrive(contributors, endMinutes: totalMinutes, windowMinutes: 21 * 24 * 60, stepMinutes: stepMinutes)
        if endsAtHorizon {
            // The step grid can stop short of now, and a dose still absorbing peaks at now.
            peakDrive = Swift.max(peakDrive, ToleranceLayers.combinedDrive(contributors, atMinutes: totalMinutes))
        }
        func load(at t: Double) -> Double {
            peakDrive > 1e-9 ? Swift.min(1, ToleranceLayers.combinedDrive(contributors, atMinutes: t) / peakDrive) : 0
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
}
