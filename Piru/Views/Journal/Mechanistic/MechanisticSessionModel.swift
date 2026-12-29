import Foundation
import SwiftUI

/// Bridges a logged session to the mechanistic ``EffectEngine`` v3.2: resolves each
/// dose's pharmacology and release schedule, runs one multi-substance 3-axis banded
/// simulation (Mood / Focus / Body 10th / 50th / 90th percentiles) + Borbély ``SleepHorizon``,
/// and packages fixed per-axis ranges for the charts. Pure/off-main compute.
nonisolated enum MechanisticSessionModel {
    /// One dose reduced to Sendable facts the engine needs. Carries no color so
    /// recoloring never invalidates the simulation cache.
    struct DoseInput: Hashable, Sendable {
        let name: String
        /// The stereo code the dose was logged with (`"D"`, `"S"`), which selects the enantiomer's own profile.
        let isomer: String?
        let dose: Measurement<UnitDoseMass>
        let route: RouteOfAdministration
        /// Hours since the session start (`t = 0`). Negative for pre-session carryover doses.
        let hours: Double
        let productName: String?
        let releaseInputs: [EffectReleaseInput]?
        let relativeBioavailability: Double
        let mealLagHours: Double
        let consumptionDurationHours: Double

        init(
            name: String,
            isomer: String? = nil,
            dose: Measurement<UnitDoseMass>,
            route: RouteOfAdministration,
            hours: Double,
            productName: String? = nil,
            releaseInputs: [EffectReleaseInput]? = nil,
            relativeBioavailability: Double = 1,
            mealLagHours: Double = 0,
            consumptionDurationHours: Double = 0,
        ) {
            self.name = name
            self.isomer = isomer
            self.dose = dose
            self.route = route
            self.hours = hours
            self.productName = productName
            self.releaseInputs = releaseInputs
            self.relativeBioavailability = relativeBioavailability
            self.mealLagHours = mealLagHours
            self.consumptionDurationHours = max(0, consumptionDurationHours)
        }
    }

    /// One Sendable snapshot of a historical user check-in note for EB-MAP calibration.
    struct CheckInSnapshot: Hashable, Sendable {
        let sessionStartDate: Date
        let timestamp: Date
        /// Logged mood on Piru's `-3...+3` scale.
        let moodRating: Int?
        /// Logged energy/focus on Piru's `-3...+3` scale.
        let energyRating: Int?
        let heartRateBpm: Double?
        let prompted: Bool

        /// Map Piru's `-3...+3` mood rating onto signed v3.2 Mood model units (`-1.05...+1.05`).
        var modelMood: Double? {
            moodRating.map { Double(max(-3, min(3, $0))) * 0.35 }
        }

        /// Map Piru's `-3...+3` energy rating onto signed v3.2 Focus model units (`-2.10...+2.10`).
        var modelFocus: Double? {
            energyRating.map { Double(max(-3, min(3, $0))) * 0.70 }
        }
    }

    /// One prior session packaged as Sendable inputs for Empirical Bayes MAP calibration.
    struct CalibrationSessionInput: Hashable, Sendable {
        let startDate: Date
        let doses: [DoseInput]
        let tolerance: EffectToleranceInput
        let checkIns: [CheckInSnapshot]
        let deltaHR: [PersonalPKUpdater.HeartRatePoint]
        let sleepOnsetClockContinuousHour: Double?

        init(
            startDate: Date,
            doses: [DoseInput],
            tolerance: EffectToleranceInput,
            checkIns: [CheckInSnapshot] = [],
            deltaHR: [PersonalPKUpdater.HeartRatePoint] = [],
            sleepOnsetClockContinuousHour: Double? = nil,
        ) {
            self.startDate = startDate
            self.doses = doses
            self.tolerance = tolerance
            self.checkIns = checkIns
            self.deltaHR = deltaHR
            self.sleepOnsetClockContinuousHour = sleepOnsetClockContinuousHour
        }
    }

    /// A dose event positioned on the chart's time axis.
    struct DoseMark: Hashable {
        let hours: Double
        let tint: P3Color
        let title: String
    }

    /// Fixed hi/lo bounds for one axis over the whole session.
    struct AxisRange: Hashable {
        let hi: Double
        let lo: Double
        var span: Double {
            max(hi - lo, 0.0001)
        }
    }

    /// Everything the Effect Estimates screen renders for a modeled session.
    struct Result {
        let timeline: EffectTimeline
        /// 80% uncertainty bands keyed by ``EffectLens/rawValue``.
        let bands: [String: EffectBand]
        /// Keyed by ``EffectLens/rawValue`` (mechanistic lenses only).
        let ranges: [String: AxisRange]
        /// Last hour any mechanistic channel is still meaningfully active.
        let contentSpan: Double
        /// The mechanistic lenses active for this session (Mood, Focus, Body).
        let activeLenses: [EffectLens]
        /// What the dopamine and store charts frame, `nil` when the session moves dopamine too little to draw.
        let dopamine: DopamineExtent?
        /// Borbély Sleep Horizon prediction with 80% interval, `nil` when no sleep profile was supplied.
        let sleepHorizon: SleepHorizon.BandedEstimate?
        /// Tolerance multipliers applied during this simulation (for transparency badges).
        let tolerance: EffectToleranceInput
        /// Fitted personal EB-MAP posterior when check-ins calibrated this simulation.
        let personalization: PersonalPKUpdater.Posterior?

        /// The value of a lens's channel nearest a given hour.
        func value(of lens: EffectLens, atHour hour: Double) -> Double {
            guard let channel = lens.channel else { return 0 }
            let series = timeline[keyPath: channel]
            let t = timeline.t
            guard !series.isEmpty, series.count == t.count else { return 0 }
            var lo = 0
            var hi = t.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if t[mid] < hour { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0, abs(t[lo - 1] - hour) <= abs(t[lo] - hour) { lo -= 1 }
            return series[lo]
        }
    }

    /// The session-wide extent of the modeled dopamine channels.
    nonisolated struct DopamineExtent {
        let peak: Double
        let storeFloor: Double
        let span: Double

        /// The store chart shows only when the store visibly empties (< 98% full).
        var storeDips: Bool {
            storeFloor < 0.98
        }

        static func of(_ timeline: EffectTimeline, contentSpan: Double, tMax: Double) -> DopamineExtent? {
            let t = timeline.t
            guard t.count == timeline.D.count, t.count == timeline.adaptedD.count, t.count == timeline.store.count else { return nil }
            let peak = max(timeline.D.max() ?? 1, timeline.adaptedD.max() ?? 1)
            guard peak > 1.05 else { return nil }
            var last = 0.0
            for i in stride(from: t.count - 1, through: 0, by: -1)
                where timeline.D[i] > 1.02 || timeline.adaptedD[i] > 1.02 || timeline.store[i] < 0.99 {
                last = t[i]
                break
            }
            return DopamineExtent(
                peak: peak,
                storeFloor: timeline.store.min() ?? 1,
                span: min(max(contentSpan, last + 0.5), tMax),
            )
        }
    }

    // MARK: - ProductRelease conversion

    /// Convert Piru's curated `ProductRelease` into engine-level `EffectReleaseInput`s.
    static func releaseInputs(from release: ProductRelease?, productName: String?) -> [EffectReleaseInput]? {
        guard let release, !release.inputs.isEmpty else { return nil }
        let isConcerta = productName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "concerta"
        return release.inputs.map { input in
            let kind: EffectReleaseInput.Kind = switch input.kind {
            case let .firstOrder(tmaxMin):
                .firstOrder(tmaxHours: tmaxMin.map { $0 / 60.0 })
            case let .firstOrderHalfLife(minutes):
                .firstOrderHalfLife(hours: minutes / 60.0)
            case let .zeroOrder(minutes):
                .zeroOrder(durationHours: minutes / 60.0, ascending: isConcerta)
            }
            return EffectReleaseInput(fraction: input.fraction, lagHours: input.lagMinutes / 60.0, kind: kind)
        }
    }

    // MARK: - Tolerance handshake

    /// Build a per-receptor tolerance shift from `ToleranceStore` snapshots, using ONLY
    /// `sAdaptive + sDeep` (plus `sSynthesis` for SERT) — explicitly excluding `sAcute` so
    /// intra-session acute tolerance is owned solely by `EffectEngine` with zero double-counting.
    static func toleranceInput(
        from states: [ReceptorClasses.ReceptorClass: ClassTolerance],
    ) -> EffectToleranceInput {
        var input = EffectToleranceInput.naive
        if let stim = states[.catecholamineStimulant] {
            let slowShift = exp(max(0, stim.sAdaptive + stim.sDeep))
            input.sDAT = slowShift
            input.sNET = slowShift
            input.sAutonomic = max(1.0, stim.safetyShiftFactor ?? 1.0)
        }
        if let sert = states[.serotonergicReleaser] {
            input.sSERT = exp(max(0, sert.sAdaptive + sert.sDeep + sert.sSynthesis))
        }
        if let opioid = states[.muOpioid] {
            input.sOpioid = exp(max(0, opioid.sAdaptive + opioid.sDeep))
        }
        if let gaba = states[.gaba] {
            input.sGaba = exp(max(0, gaba.sAdaptive + gaba.sDeep))
        }
        if let ht2a = states[.psychedelic5HT2A] {
            input.s5HT2A = exp(max(0, ht2a.sAdaptive + ht2a.sDeep))
        }
        if let nmda = states[.nmdaAntagonist] {
            input.sNMDA = exp(max(0, nmda.sAdaptive + nmda.sDeep))
        }
        return input
    }

    // MARK: - Historical dose conversion & check-in MAP calibration

    /// Convert resolved ``DoseInput``s into ``EffectToleranceEngine/HistoricalDose``s using
    /// `SubstanceModelDatabase` (which overlays v3.2 catalog entries when SQLite lacks a row).
    static func historicalDoses(
        from doses: [DoseInput],
        pharmacology: [String: PharmacologyParameters],
    ) -> [EffectToleranceEngine.HistoricalDose] {
        doses.compactMap { dose in
            guard let params = modelParams(for: dose, in: pharmacology) else { return nil }
            let route = EffectRouteProfile.from(dose.route)
            let delivered = route.isOralFamily ? dose.relativeBioavailability : 1.0
            let key = SubstanceModelDatabase.effectiveModelKey(
                name: dose.name,
                isomer: dose.isomer,
                productName: dose.productName,
            )
            let ceiling = EffectSubstanceCatalog.therapeuticCeilingMg[key] ?? params.refDoseMg
            return EffectToleranceEngine.HistoricalDose(
                substance: key,
                mg: dose.dose.value(in: .milligrams) * delivered,
                hours: dose.hours,
                route: route,
                product: dose.productName,
                isomer: dose.isomer,
                releaseInputs: dose.releaseInputs,
                mealLagHours: dose.mealLagHours,
                durationHours: dose.consumptionDurationHours,
                params: params,
                ceilingMg: ceiling,
            )
        }
    }

    /// Fit personal EB-MAP random effects and baseline Mood/Focus offsets from prior sessions
    /// carrying structured check-ins (`mood` / `energy` ratings) and/or Apple Health heart-rate
    /// and sleep-onset observations. Returns `nil` when fewer than 2 valid observations exist
    /// or the optimizer fails to converge.
    static func fitPersonalization(
        sessions: [CalibrationSessionInput],
        pharmacology: [String: PharmacologyParameters],
        bodyWeightKg: Double? = nil,
        wakeClockHour: Double = 7.0,
        habitualBedClockHour: Double = 23.0,
    ) -> PersonalPKUpdater.Posterior? {
        var records: [PersonalPKUpdater.SessionRecord] = []
        var totalObs = 0
        for s in sessions {
            let agents = effectAgents(doses: s.doses, pharmacology: pharmacology)
            guard !agents.isEmpty else { continue }
            var checkIns: [PersonalPKUpdater.CheckInPoint] = []
            for note in s.checkIns {
                let m = note.modelMood
                let f = note.modelFocus
                guard m != nil || f != nil else { continue }
                let h = note.timestamp.timeIntervalSince(s.startDate) / 3_600
                guard h >= -0.25, h <= 36.0 else { continue }
                checkIns.append(PersonalPKUpdater.CheckInPoint(
                    hoursSinceStart: max(0, h),
                    mood: m,
                    focus: f,
                    prompted: note.prompted,
                ))
                if m != nil { totalObs += 1 }
                if f != nil { totalObs += 1 }
            }
            let hrPoints = s.deltaHR.filter {
                $0.hoursSinceStart.isFinite
                    && $0.deltaBpm.isFinite
                    && $0.hoursSinceStart >= 0.0
                    && $0.hoursSinceStart <= 36.0
            }
            totalObs += hrPoints.count
            let sleepOnset = s.sleepOnsetClockContinuousHour.flatMap { $0.isFinite ? $0 : nil }
            if sleepOnset != nil { totalObs += 1 }

            guard !checkIns.isEmpty || !hrPoints.isEmpty || sleepOnset != nil else { continue }
            records.append(PersonalPKUpdater.SessionRecord(
                agents: agents,
                tolerance: s.tolerance,
                sleepProfile: SleepHorizon.Profile(
                    sessionStart: s.startDate,
                    wakeClockHour: wakeClockHour,
                    habitualBedClockHour: habitualBedClockHour,
                ),
                bodyWeightKg: bodyWeightKg,
                deltaHR: hrPoints,
                sleepOnsetClockContinuousHour: sleepOnset,
                checkIns: checkIns,
            ))
        }
        guard totalObs >= 2, !records.isEmpty else { return nil }
        let post = PersonalPKUpdater.fit(sessions: records, bodyWeightKg: bodyWeightKg)
        guard post.converged, post.observationsUsed >= 2 else { return nil }
        return post
    }

    // MARK: - Params resolution & gating

    private static func modelParams(for dose: DoseInput, in pharmacology: [String: PharmacologyParameters]) -> SubstanceModelParams? {
        SubstanceModelDatabase.params(
            name: dose.name,
            isomer: dose.isomer,
            productName: dose.productName,
            pharmacology: pharmacology[SubstanceModelDatabase.normalize(dose.name)],
        )
    }

    /// Whether the session contains at least one substance the engine was calibrated on.
    static func supportsMechanisticView(_ doses: [DoseInput], pharmacology: [String: PharmacologyParameters]) -> Bool {
        doses.contains { dose in
            guard SubstanceModelDatabase.isCalibratedTrigger(dose.name),
                  let params = modelParams(for: dose, in: pharmacology) else { return false }
            return SubstanceModelDatabase.triggersMechanisticView(params)
        }
    }

    // MARK: - Compute (off-main)

    /// Simulate the session with 80% uncertainty ribbons across Mood, Focus, and Body, plus Sleep Horizon.
    /// `nil` when nothing is modeled, or when the task was canceled during the simulation.
    static func compute(
        doses: [DoseInput],
        pharmacology: [String: PharmacologyParameters],
        tMax: Double,
        tolerance: EffectToleranceInput = .naive,
        sleepProfile: SleepHorizon.Profile? = nil,
        individual: EffectIndividualParams = .population,
        posteriorSD: EffectUncertaintySD? = nil,
        bodyWeightKg: Double? = nil,
        carryover: EffectCarryoverState? = nil,
        personalization: PersonalPKUpdater.Posterior? = nil,
    ) -> Result? {
        let agents = effectAgents(doses: doses, pharmacology: pharmacology)
        guard !agents.isEmpty else { return nil }

        // Ensure Sleep Horizon has room past midnight when a sleep profile is supplied.
        let simMax = sleepProfile != nil ? max(tMax, 28.0) : tMax
        let options = EffectSimulationOptions(
            tMax: simMax,
            dt: 1.0 / 60.0,
            sampleStride: 1,
            tolerance: tolerance,
            individual: individual,
            bodyWeightKg: bodyWeightKg,
            carryover: carryover,
        )
        let banded = EffectEngine.simulateWithBands(EffectParams(), agents: agents, options: options, posteriorSD: posteriorSD)
        guard !Task.isCancelled else { return nil }
        let timeline = banded.median
        let activeLenses = EffectLens.mechanisticBase

        let bands: [String: EffectBand] = [
            EffectLens.mood.rawValue: banded.feeling,
            EffectLens.focus.rawValue: banded.energy,
            EffectLens.body.rawValue: banded.body,
        ]

        var ranges: [String: AxisRange] = [:]
        for lens in activeLenses {
            if lens == .body {
                ranges[lens.rawValue] = AxisRange(hi: 100.0, lo: 0.0)
                continue
            }
            guard let channel = lens.channel else { continue }
            let series = timeline[keyPath: channel]
            let band = bands[lens.rawValue]
            let anchor = lens.referenceScale
            var hi = anchor.hi
            var minVal = 0.0
            for value in series {
                if value > hi { hi = value }
                if value < minVal { minVal = value }
            }
            if let p90 = band?.p90 {
                for value in p90 where value > hi { hi = value }
            }
            if let p10 = band?.p10 {
                for value in p10 where value < minVal { minVal = value }
            }
            let lo: Double = if lens.isSigned, minVal < -0.04 {
                min(anchor.lo, minVal) * 1.08
            } else if lens.isSigned, minVal < -0.005 {
                min(-0.08, minVal * 2.0)
            } else {
                0.0
            }
            ranges[lens.rawValue] = AxisRange(hi: hi * 1.06, lo: lo)
        }

        let inWindowDoses = doses.filter { $0.hours >= 0 }
        var contentSpan = inWindowDoses.map(\.hours).max() ?? 0
        for lens in activeLenses {
            guard let channel = lens.channel else { continue }
            let series = timeline[keyPath: channel]
            guard series.count == timeline.t.count else { continue }
            let seriesPeak = series.reduce(0.0) { max($0, abs($1)) }
            let floor = lens == .body ? 6.0 : 0.04
            let threshold = max(seriesPeak * 0.05, floor)
            for i in stride(from: series.count - 1, through: 0, by: -1) where abs(series[i]) > threshold {
                contentSpan = max(contentSpan, timeline.t[i])
                break
            }
        }
        contentSpan = min(max(contentSpan + 0.5, 2.0), tMax)
        let dopamine = DopamineExtent.of(timeline, contentSpan: contentSpan, tMax: tMax)

        let sleepHorizon: SleepHorizon.BandedEstimate? = if let sleepProfile {
            SleepHorizon.computeBanded(banded: banded, profile: sleepProfile)
        } else {
            nil
        }

        return Result(
            timeline: timeline,
            bands: bands,
            ranges: ranges,
            contentSpan: dopamine?.span ?? contentSpan,
            activeLenses: activeLenses,
            dopamine: dopamine,
            sleepHorizon: sleepHorizon,
            tolerance: tolerance,
            personalization: personalization,
        )
    }

    /// One agent's doses: a substance name and the enantiomer row its doses are modeled on.
    private struct AgentKey: Hashable {
        let name: String
        /// The stereo code the dose was logged with (`"D"`, `"S"`), which selects the enantiomer's own profile.
        let isomer: String?
    }

    /// Build the engine agent inputs from resolved doses, preserving formulation release profiles and meal lag.
    static func effectAgents(doses: [DoseInput], pharmacology: [String: PharmacologyParameters]) -> [EffectAgent] {
        var groups: [AgentKey: [DoseInput]] = [:]
        var order: [AgentKey] = []
        for dose in doses {
            let key = AgentKey(
                name: SubstanceModelDatabase.effectiveModelKey(
                    name: dose.name,
                    isomer: dose.isomer,
                    productName: dose.productName,
                ),
                isomer: SubstanceModelDatabase.modeledIsomer(
                    name: dose.name,
                    isomer: dose.isomer,
                    productName: dose.productName,
                ),
            )
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(dose)
        }

        var agents: [EffectAgent] = []
        for key in order {
            guard let members = groups[key], let first = members.first,
                  let params = modelParams(for: first, in: pharmacology)
            else { continue }
            let effectDoses = members.map { dose in
                let route = EffectRouteProfile.from(dose.route)
                let delivered = route.isOralFamily ? dose.relativeBioavailability : 1
                return EffectDose(
                    t: dose.hours,
                    mg: dose.dose.value(in: .milligrams) * delivered,
                    route: route,
                    releaseInputs: dose.releaseInputs,
                    mealLagHours: dose.mealLagHours,
                    durationHours: dose.consumptionDurationHours,
                )
            }
            agents.append(EffectAgent(params: params, doses: effectDoses))
        }
        return agents
    }
}

// MARK: - Off-main memoization

@MainActor
final class MechanisticModelCache {
    static let shared = MechanisticModelCache()

    private var store: [Int: MechanisticSessionModel.Result] = [:]
    private var order: [Int] = []
    private let limit = 60

    func cached(_ key: Int) -> MechanisticSessionModel.Result? {
        guard let value = store[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    func insert(_ key: Int, _ value: MechanisticSessionModel.Result) {
        if store[key] == nil { order.append(key) }
        store[key] = value
        while order.count > limit {
            let evict = order.removeFirst()
            store[evict] = nil
        }
    }

    func clear() {
        store.removeAll()
        order.removeAll()
    }
}
