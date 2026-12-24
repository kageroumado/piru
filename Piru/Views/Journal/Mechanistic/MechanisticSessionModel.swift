import Foundation
import SwiftUI

/// Bridges a logged session to the mechanistic ``EffectEngine``: resolves each
/// dose's pharmacology and release schedule, runs one multi-substance banded
/// simulation (10th / 50th / 90th percentiles) + Borbély ``SleepHorizon``, and
/// packages fixed per-axis ranges for the charts. Pure/off-main compute.
nonisolated enum MechanisticSessionModel {
    /// One dose reduced to Sendable facts the engine needs. Carries no color so
    /// recoloring never invalidates the simulation cache.
    struct DoseInput: Hashable, Sendable {
        let name: String
        /// The stereo code the dose was logged with (`"D"`), which selects the enantiomer's own
        /// model row where the substance has one.
        let isomer: String?
        let dose: Measurement<UnitDoseMass>
        let route: RouteOfAdministration
        /// Hours since the session start (`t = 0`).
        let hours: Double
        /// Optional brand/product name (e.g. "Concerta", "Adderall XR", "Mydayis").
        let productName: String?
        /// Optional mass-conserving formulation release inputs resolved from `product_release`.
        let releaseInputs: [EffectReleaseInput]?
        /// The share of the logged dose the product delivers to plasma, relative to the plain
        /// oral form (``ProductRelease/relativeBioavailability``).
        let relativeBioavailability: Double
        /// Gastric-emptying meal delay in hours (0 fasted, 0.45 light, 0.9 full).
        let mealLagHours: Double
        /// Flat-rate consumption duration in hours; `0` for a bolus dose.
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

    /// A dose event positioned on the chart's time axis.
    struct DoseMark: Hashable {
        let hours: Double
        let tint: P3Color
        /// What a tap on the mark names: the substance and its amount.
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
        /// The mechanistic lenses active for this session.
        let activeLenses: [EffectLens]
        /// What the dopamine and store charts frame, `nil` when the session moves dopamine too little to draw.
        let dopamine: DopamineExtent?
        /// Borbély Sleep Horizon prediction with 80% interval, `nil` when no sleep profile was supplied or no stimulant/sedative acted.
        let sleepHorizon: SleepHorizon.BandedEstimate?
        /// Tolerance multipliers applied during this simulation (for transparency badges).
        let tolerance: EffectToleranceInput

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

    /// Build a per-transporter tolerance shift from `ToleranceStore` snapshots, using ONLY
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
        return input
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

    /// Simulate the session with 80% uncertainty ribbons and Sleep Horizon.
    static func compute(
        doses: [DoseInput],
        pharmacology: [String: PharmacologyParameters],
        tMax: Double,
        tolerance: EffectToleranceInput = .naive,
        sleepProfile: SleepHorizon.Profile? = nil,
        individual: EffectIndividualParams = .population,
        posteriorSD: EffectUncertaintySD? = nil,
    ) -> Result? {
        let agents = effectAgents(doses: doses, pharmacology: pharmacology)
        guard !agents.isEmpty else { return nil }

        // Ensure Sleep Horizon has room past midnight when a sleep profile is supplied.
        let simMax = sleepProfile != nil ? max(tMax, 28.0) : tMax
        let options = EffectSimulationOptions(
            tMax: simMax,
            tolerance: tolerance,
            individual: individual,
        )
        let banded = EffectEngine.simulateWithBands(EffectParams(), agents: agents, options: options, posteriorSD: posteriorSD)
        let timeline = banded.median
        let activeLenses = EffectLens.mechanisticBase

        let bands: [String: EffectBand] = [
            EffectLens.feeling.rawValue: banded.feeling,
            EffectLens.energy.rawValue: banded.energy,
        ]

        var ranges: [String: AxisRange] = [:]
        for lens in activeLenses {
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
            // Reserve negative headroom proportional to dip depth: zero when clean, a modest
            // floor for subtle therapeutic dips (-0.005..-0.04) so nothing clips, and the full
            // comedown anchor (-0.35 Feeling / -0.75 Energy) once dips pass -0.04.
            let lo: Double = if lens.isSigned, minVal < -0.04 {
                min(anchor.lo, minVal) * 1.08
            } else if lens.isSigned, minVal < -0.005 {
                min(-0.08, minVal * 2.0)
            } else {
                0.0
            }
            ranges[lens.rawValue] = AxisRange(hi: hi * 1.06, lo: lo)
        }

        var contentSpan = doses.map(\.hours).max() ?? 0
        for lens in activeLenses {
            guard let channel = lens.channel else { continue }
            let series = timeline[keyPath: channel]
            guard series.count == timeline.t.count else { continue }
            let seriesPeak = series.reduce(0.0) { max($0, abs($1)) }
            let threshold = max(seriesPeak * 0.05, 0.04)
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
        )
    }

    /// One agent's doses: a substance name and the enantiomer row its doses are modeled on.
    private struct AgentKey: Hashable {
        let name: String
        let isomer: String?
    }

    /// Build the engine agent inputs from resolved doses, preserving formulation release profiles and meal lag.
    /// Doses of one substance share an agent unless they are modeled on different enantiomer rows
    /// (racemic methylphenidate beside dexmethylphenidate), which the engine sums at the transporter.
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
                // A product's bioavailability is a fact about swallowing it, like its release inputs.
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
}
