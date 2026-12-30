import Foundation

/// The forward projection: a class's tolerance curve replayed past `now` with its scheduled My Meds
/// doses kept coming, so a daily medication's curve settles instead of decaying to baseline.
enum ToleranceProjector {
    /// Integration steps between drawn projection points: two hours, so a dose's daily ripple is drawn
    /// whole at any hour the tool is opened.
    private nonisolated static let projectionPointStride = 4

    /// The joint projections by class, and the By-substance ones by substance and class.
    typealias Projections = (
        joint: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection],
        perSubstance: [String: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection]],
    )

    nonisolated static func computeProjectionsOffMain(
        doses: [ToleranceReplay.SimDose], future: [ToleranceReplay.SimDose], cycleDays: [String: Int], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
        jointSnapshot: [ReceptorClasses.ReceptorClass: ClassTolerance],
        perSubstanceSnapshot: [String: [ReceptorClasses.ReceptorClass: ClassTolerance]],
    ) async -> Projections {
        await withTaskExecutorPreference(ToleranceReplay.replayExecutor) {
            let jointTrails = projectTrails(
                past: doses, future: future, cycleDays: cycleDays, params: params,
                now: now, weightKg: weightKg, snapshot: jointSnapshot,
            )
            // By-substance: a scheduled med projected with only its own doses + its own future doses,
            // seeded from its alone snapshot (already rescaled onto the class gauge).
            var perSubstance: [String: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection]] = [:]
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
                let capped = trails.reduce(into: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection]()) { out, pair in
                    let trail = jointTrails[pair.key].map(pair.value.capped(by:)) ?? pair.value
                    out[pair.key] = makeProjection(trail)
                }
                if !capped.isEmpty { perSubstance[name] = capped }
            }
            return (jointTrails.mapValues(makeProjection), perSubstance)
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
    private nonisolated static func makeProjection(_ trail: ProjectedTrail) -> ToleranceStore.ToleranceProjection {
        let step = ToleranceReplay.defaultTimestepMinutes
        let last = trail.levels.count - 1
        var indices = Array(stride(from: 0, through: last, by: projectionPointStride))
        if let final = indices.last, final != last { indices.append(last) }
        let points = indices.map {
            ToleranceStore.ProjectionPoint(
                minutesFromNow: Swift.min(Double($0) * step, ToleranceStore.projectionHorizonMinutes),
                percent: trail.levels[$0],
            )
        }
        return ToleranceStore.ToleranceProjection(
            points: points,
            outcome: ToleranceStore.projectionOutcome(levels: trail.levels, stepMinutes: step, cycleMinutes: Double(trail.cycleDays) * 1_440),
        )
    }

    /// Build the per-class forward trail for every class that both (1) has a current snapshot to seed
    /// from and (2) a *future* scheduled dose contributes to. Classes with only past doses are not
    /// projected — their card keeps the decay-only curve.
    private nonisolated static func projectTrails(
        past: [ToleranceReplay.SimDose], future: [ToleranceReplay.SimDose], cycleDays: [String: Int], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double, snapshot: [ReceptorClasses.ReceptorClass: ClassTolerance],
    ) -> [ReceptorClasses.ReceptorClass: ProjectedTrail] {
        let horizon = ToleranceStore.projectionHorizonMinutes
        guard let prepared = ClassWork.build(
            doses: past + future, params: params, now: now, weightKg: weightKg,
            lookbackDays: ToleranceReplay.defaultLookbackDays, inclusionEnd: now.addingTimeInterval(horizon * 60),
        ) else { return [:] }

        var out: [ReceptorClasses.ReceptorClass: ProjectedTrail] = [:]
        for work in prepared.work {
            guard let seed = snapshot[work.receptorClass] else { continue }
            // A future dose lands past `totalMinutes`; without one this class is pure decay, not a projection.
            guard work.contributors.contains(where: { $0.onset > prepared.totalMinutes }) else { continue }
            let params = ReceptorClasses.parameters(for: work.receptorClass)
            let levels = forwardToleranceTrail(
                work: work, params: params, seed: seed, totalMinutes: prepared.totalMinutes,
                horizonMinutes: horizon, step: ToleranceReplay.defaultTimestepMinutes,
                representativeOccupancy: seed.representativeOccupancy,
                occupancyCap: work.receptorClass.gaugeOccupancyCap,
            )
            let cycle = work.contributorSubstances.compactMap { cycleDays[$0] }.reduce(1, ToleranceStore.leastCommonCycle)
            out[work.receptorClass] = ProjectedTrail(levels: levels, cycleDays: cycle)
        }
        return out
    }

    /// Testable seam: the per-class projection from a past log plus future doses, seeded from the past
    /// log's own joint snapshot — what ``ToleranceStore/recomputeProjections(from:scheduledMeds:now:)``
    /// does, without the store or the bundled DB. `cycleDays` gives a scheduled substance's cycle; one
    /// day otherwise.
    nonisolated static func projection(
        past: [ToleranceReplay.SimDose], future: [ToleranceReplay.SimDose], cycleDays: [String: Int] = [:], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
    ) -> [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection] {
        let snapshot = ToleranceReplay.simulate(doses: past, params: params, now: now, weightKg: weightKg)
        return projectTrails(
            past: past, future: future, cycleDays: cycleDays, params: params, now: now, weightKg: weightKg, snapshot: snapshot,
        ).mapValues(makeProjection)
    }

    /// Testable seam: the joint and By-substance projections, each seeded as the store seeds it — the
    /// joint snapshot of the past log, and each substance's alone snapshot on its class's gauge.
    nonisolated static func projections(
        past: [ToleranceReplay.SimDose], future: [ToleranceReplay.SimDose], cycleDays: [String: Int] = [:], params: [String: PharmacologyParameters],
        now: Date, weightKg: Double,
    ) async -> Projections {
        let joint = ToleranceReplay.simulate(doses: past, params: params, now: now, weightKg: weightKg)
        let alone = await ToleranceReplay.computePerSubstanceOffMain(doses: past, params: params, now: now, weightKg: weightKg)
        return await computeProjectionsOffMain(
            doses: past, future: future, cycleDays: cycleDays, params: params, now: now, weightKg: weightKg,
            jointSnapshot: joint, perSubstanceSnapshot: alone,
        )
    }

    /// Integrate one class's gauge forward from `now` (seeded from its current snapshot) across the
    /// horizon, with the class's past tails **and** future scheduled contributors driving occupancy,
    /// returning the level after every step. The per-cell dynamics mirror
    /// ``ToleranceLayers/integrateTarget(contributors:modulators:params:totalMinutes:step:regularityFactor:)``
    /// for the four primary ln-shift layers (the gauge reads these; the safety/effect endpoints do not
    /// change
    /// it); seeding at `totalMinutes` makes the first level equal the snapshot level, so the projected
    /// line meets the "now" dot. Bounded to the horizon, so no active-window optimization is needed.
    private nonisolated static func forwardToleranceTrail(
        work: ClassWork, params: ReceptorClasses.Parameters, seed: ClassTolerance,
        totalMinutes: Double, horizonMinutes: Double, step: Double,
        representativeOccupancy: Double, occupancyCap: Double?,
    ) -> [Double] {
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
        return levels
    }
}
