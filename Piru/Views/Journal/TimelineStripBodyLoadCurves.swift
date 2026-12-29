import SwiftData
import SwiftUI

/// Body-load mode's curves: half-life decay per substance, normalized to the
/// substance's all-time stacked peak concentration. Long tails draw as long
/// as they honestly persist — that's what this mode is for.
///
/// Rate constants, each dose's kinetics and each substance's peak are
/// resolved on first use and kept for the rest of the build.
struct StripBodyLoadCurves {
    /// The doses body-load mode draws, per substance, with each one's weight.
    struct Doses {
        /// Raw entries per substance (lowercased name, ascending).
        fileprivate let entriesBySubstance: [String: [DoseEntry]]
        /// Per-dose weight: the amount, read in the unit most of its
        /// substance's doses share so 500 mg and 1 g stack as 500 and 1 000.
        /// A dose with no amount, or in a unit that can't be read in that one,
        /// weighs nothing.
        fileprivate let weights: [PersistentIdentifier: Double]

        /// The tables for `entries` in body-load mode; empty in effect mode,
        /// which never reads them.
        init(entries: [DoseEntry], pkMode: Bool) {
            var bySubstance: [String: [DoseEntry]] = [:]
            if pkMode {
                bySubstance = Dictionary(grouping: entries) { $0.substance.lowercased() }
                for k in bySubstance.keys {
                    bySubstance[k]?.sort { $0.timestamp < $1.timestamp }
                }
            }
            var weights: [PersistentIdentifier: Double] = [:]
            if pkMode {
                for substanceEntries in bySubstance.values {
                    let quantities = substanceEntries.map(\.quantity)
                    guard let unitOf = DoseQuantity.reference(among: quantities.compactMap(\.self)) else { continue }
                    for (entry, dose) in zip(substanceEntries, quantities) {
                        weights[entry.persistentModelID] = dose?.value(inUnitOf: unitOf)
                    }
                }
            }
            entriesBySubstance = bySubstance
            self.weights = weights
        }
    }

    private let doses: Doses
    private let colorMap: [String: Color]
    /// Per-substance all-time peak concentration — the normalization scale
    /// that keeps a substance's curve continuous across slice boundaries.
    private var peakCache: [String: Double] = [:]
    /// Per-substance resolved rate constants.
    private var pkConstantsCache: [String: TimelineActivity.PKConstants?] = [:]
    /// Per-substance resolved library row.
    private var pkSubstanceCache: [String: Substance?] = [:]
    /// Per-entry resolved kinetics (product release, depot, meal, duration).
    private var pkKineticsCache: [PersistentIdentifier: DoseKinetics?] = [:]
    /// Per substance, its doses' timestamps in order and the longest
    /// six-half-life tail among them, so a slice finds the doses that reach it
    /// by bisection.
    private var pkReachCache: [String: (timestamps: [Date], longestTailMinutes: Double)] = [:]

    init(doses: Doses, colorMap: [String: Color]) {
        self.doses = doses
        self.colorMap = colorMap
    }

    /// Every substance's curve over the slice `[bottomTime, topTime)`,
    /// sampled on `grid`, in the order of the substances' keys. A substance
    /// that stays under 3 % of its peak in the slice has no series.
    mutating func series(from bottomTime: Date, to topTime: Date, grid: StripSampleGrid) -> [TimelineDayLayout.CurveSeries] {
        var result: [TimelineDayLayout.CurveSeries] = []
        for (key, substanceEntries) in doses.entriesBySubstance.sorted(by: { $0.key < $1.key }) {
            guard let name = substanceEntries.first?.substance,
                  let pk = cachedPKConstants(key: key, name: name) else { continue }

            // The doses from the oldest the longest tail can carry into the
            // slice to the last before its top, each then held to its own tail.
            let reach = pkReach(key: key, entries: substanceEntries, name: name, pk: pk)
            let earliest = bottomTime.addingTimeInterval(-reach.longestTailMinutes * 60)
            let first = reach.timestamps.partitioningIndex { $0 >= earliest }
            let end = reach.timestamps.partitioningIndex { $0 > topTime }
            let relevant: [(entry: DoseEntry, kinetics: DoseKinetics)] = first < end ? substanceEntries[first ..< end].compactMap { entry in
                guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { return nil }
                let tailMinutes = kinetics.tailMinutes(halfLives: 6)
                guard entry.timestamp >= bottomTime.addingTimeInterval(-tailMinutes * 60) else { return nil }
                return (entry, kinetics)
            } : []
            guard !relevant.isEmpty else { continue }

            var values: [Double] = []
            values.reserveCapacity(grid.samples.count)
            var sliceMax = 0.0
            for sample in grid.samples {
                var conc = 0.0
                for item in relevant {
                    let elapsed = sample.t.timeIntervalSince(item.entry.timestamp) / 60
                    if elapsed >= 0 {
                        conc += weight(of: item.entry) * item.kinetics.concentration(at: elapsed)
                    }
                }
                values.append(conc)
                sliceMax = max(sliceMax, conc)
            }

            let scale = globalPeak(key: key, name: name, pk: pk)
            guard scale > 0, sliceMax > scale * 0.03 else { continue }

            let belowTime = bottomTime.addingTimeInterval(-60)
            let below = relevant.reduce(0.0) { conc, item in
                let elapsed = belowTime.timeIntervalSince(item.entry.timestamp) / 60
                guard elapsed >= 0 else { return conc }
                return conc + weight(of: item.entry) * item.kinetics.concentration(at: elapsed)
            }
            result.append(TimelineDayLayout.CurveSeries(
                color: SubstancePalette.color(for: name, colorMap: colorMap),
                points: grid.points(values.map { $0 / scale }),
                label: CustomSubstanceStore.shared.displayName(for: name),
                valueBelow: min(below / scale, 1),
            ))
        }
        return result
    }

    /// ``TimelineActivity/resolvePKConstants(key:name:)`` memoized across slices.
    private mutating func cachedPKConstants(key: String, name: String) -> TimelineActivity.PKConstants? {
        if let cached = pkConstantsCache[key] { return cached }
        let resolved = TimelineActivity.resolvePKConstants(key: key, name: name)
        pkConstantsCache[key] = resolved
        return resolved
    }

    /// Per-entry ``DoseKinetics`` memoized across slices.
    private mutating func cachedKinetics(
        for entry: DoseEntry,
        key: String,
        name: String,
        pk: TimelineActivity.PKConstants,
    ) -> DoseKinetics? {
        let id = entry.persistentModelID
        if let cached = pkKineticsCache[id] { return cached }
        let substance: Substance?
        if let cached = pkSubstanceCache[key] {
            substance = cached
        } else {
            substance = SubstanceLibrary.lookup(name)
            pkSubstanceCache[key] = substance
        }
        let resolved = TimelineActivity.resolveKinetics(for: entry, substance: substance, baseConstants: pk)
        pkKineticsCache[id] = resolved
        return resolved
    }

    /// The doses of `key` in time order and the longest six-half-life tail
    /// among them, resolved once per build.
    private mutating func pkReach(
        key: String, entries: [DoseEntry], name: String, pk: TimelineActivity.PKConstants,
    ) -> (timestamps: [Date], longestTailMinutes: Double) {
        if let cached = pkReachCache[key] { return cached }
        var longest = 0.0
        for entry in entries {
            guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { continue }
            longest = max(longest, kinetics.tailMinutes(halfLives: 6))
        }
        let reach = (entries.map(\.timestamp), longest)
        pkReachCache[key] = reach
        return reach
    }

    /// The substance's all-time stacked peak concentration, evaluated at each
    /// dose's own peak moment. Cached — the normalization scale for every slice.
    private mutating func globalPeak(key: String, name: String, pk: TimelineActivity.PKConstants) -> Double {
        if let cached = peakCache["pk|\(key)"] { return cached }
        let substanceEntries = doses.entriesBySubstance[key] ?? []
        let modeled: [PKDose] = substanceEntries.compactMap { entry in
            guard let kinetics = cachedKinetics(for: entry, key: key, name: name, pk: pk) else { return nil }
            return PKDose(timestamp: entry.timestamp, weight: weight(of: entry), kinetics: kinetics)
        }
        let peak = Self.stackedPeak(of: modeled)
        peakCache["pk|\(key)"] = peak
        return peak
    }

    private func weight(of entry: DoseEntry) -> Double {
        doses.weights[entry.persistentModelID] ?? 0
    }

    /// One dose as body-load mode stacks it.
    nonisolated struct PKDose {
        let timestamp: Date
        let weight: Double
        let kinetics: DoseKinetics
    }

    /// The half-lives past which a dose leaves out of ``stackedPeak(of:)``:
    /// its central amount is under 0.1% of the dose by then, kt·e^(−kt) = 0.06%
    /// when absorption and elimination run at one rate.
    nonisolated static let stackedPeakTailHalfLives = 14.0

    /// The highest stacked central amount of `doses`, in time order, read at
    /// each dose's own peak: the sum there of every dose taken before it whose
    /// ``stackedPeakTailHalfLives`` tail still reaches it.
    nonisolated static func stackedPeak(of doses: [PKDose]) -> Double {
        let tails = doses.map { $0.kinetics.tailMinutes(halfLives: stackedPeakTailHalfLives) }
        let longest = tails.max() ?? 0
        let timestamps = doses.map(\.timestamp)
        var peak = 0.0
        for anchor in doses {
            let t = anchor.timestamp.addingTimeInterval(anchor.kinetics.peakMinutes * 60)
            let earliest = t.addingTimeInterval(-longest * 60)
            let first = timestamps.partitioningIndex { $0 >= earliest }
            let end = timestamps.partitioningIndex { $0 > t }
            var conc = 0.0
            for index in first ..< end {
                let elapsed = t.timeIntervalSince(timestamps[index]) / 60
                guard elapsed <= tails[index] else { continue }
                conc += doses[index].weight * doses[index].kinetics.concentration(at: elapsed)
            }
            peak = max(peak, conc)
        }
        return peak
    }
}
