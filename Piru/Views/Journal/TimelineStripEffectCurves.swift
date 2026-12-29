import SwiftUI

/// The strip's effect curves: per substance, its doses' states with the
/// weights and drawn ends every slice samples them with, and the colors they
/// are drawn in.
///
/// Samples every substance's **acute effect intensity** — the same
/// phase-based curves the journal cards and session detail draw, so a dose's
/// spine curve ends when its effects end, not when the last molecule clears
/// (that's the %-badge's and In Your System's job). By default the width is
/// the dose's strength on its substance's ladder — `amount / heavy`, so a
/// heavy dose reaches the lane's edge and a common one sits well inside it —
/// which makes widths comparable across substances and days alike. A
/// relative ``TimelineCurveScale`` instead measures each dose against the
/// substance's largest recent one (``relativeWeights(states:lookback:)``):
/// widths then compare a substance with itself, and a lone dose fills the
/// lane.
struct StripEffectCurves {
    /// The per-substance tables, made once per log. They hold no colors, so a
    /// log's tables stand for every build whose doses resolve alike.
    struct Tables {
        /// Effect states per substance (lowercased canonical name) — the same
        /// acute-effect curves every other timeline surface draws. Doses
        /// without duration data have no state and appear as dots/cards only,
        /// exactly as they render as markers elsewhere.
        fileprivate let statesBySubstance: [String: [ActiveSubstanceState]]
        /// Resolved once per log, rather than rebuilding a clearance pool per chart pixel.
        fileprivate let zeroOrderDisplayCurvesBySubstance: [String: ZeroOrderDisplayCurve]
        /// Under a relative ``TimelineCurveScale``: per substance, each
        /// state's weight divided by its reference crest, parallel to
        /// ``statesBySubstance``. Empty under ``TimelineCurveScale/doseStrength``,
        /// where the curve reads ``ActiveSubstanceState/doseIntensity`` as is.
        fileprivate let relativeWeightsBySubstance: [String: [Double]]
        /// Per substance, the weight each state's curve is drawn with,
        /// parallel to ``statesBySubstance`` — the scale's weight divided by
        /// its ``stackDivisors(states:weights:ends:)`` divisor, so a stack of
        /// doses keeps its shape at the lane's edge instead of being clipped
        /// flat there. Empty in body-load mode.
        fileprivate let effectWeightsBySubstance: [String: [Double]]
        /// Per substance, the minutes after each dose its curve is drawn to
        /// (``visibleDrawMinutes(for:weight:drawEnd:)``), parallel to
        /// ``statesBySubstance``.
        fileprivate let curveEndsBySubstance: [String: [Double]]

        /// The tables for `states`, one per dose that resolves duration data.
        init(states: [ActiveSubstanceState], curveScale: TimelineCurveScale, pkMode: Bool) {
            let grouped = Dictionary(grouping: states) { Self.seriesKey(for: $0) }
                .mapValues { $0.sorted { $0.doseTimestamp < $1.doseTimestamp } }
            let zeroOrderCourses = grouped.compactMapValues { TimelineCurveModel.zeroOrderCourse(for: $0) }
            let relative: [String: [Double]] = if let lookback = curveScale.lookback, !pkMode {
                grouped.compactMapValues { substanceStates in
                    substanceStates.allSatisfy(\.isShapeOnly) ? nil : StripEffectCurves.relativeWeights(states: substanceStates, lookback: lookback)
                }
            } else {
                [:]
            }
            let curveEnds = Dictionary(uniqueKeysWithValues: grouped.map { key, states in
                var ends = states.map(StripEffectCurves.drawMinutes(for:))
                if let end = zeroOrderCourses[key]?.circulationEnd, let last = states.last {
                    ends[ends.count - 1] = max(ends[ends.count - 1], end.timeIntervalSince(last.doseTimestamp) / 60)
                }
                return (key, ends)
            })
            let effectWeights: [String: [Double]] = pkMode ? [:] : Dictionary(uniqueKeysWithValues: grouped.map { key, substanceStates in
                let base = relative[key] ?? substanceStates.map(\.doseIntensity)
                if zeroOrderCourses[key] != nil { return (key, relative[key] ?? substanceStates.map(\.doseMagnitude)) }
                let ends = curveEnds[key] ?? substanceStates.map(StripEffectCurves.drawMinutes(for:))
                let divisors = StripEffectCurves.stackDivisors(states: substanceStates, weights: base, ends: ends)
                return (key, zip(base, divisors).map { $0 / $1 })
            })
            zeroOrderDisplayCurvesBySubstance = Dictionary(uniqueKeysWithValues: zeroOrderCourses.map { key, course in
                let weights = effectWeights[key] ?? grouped[key, default: []].map(\.doseMagnitude)
                return (key, ZeroOrderDisplayCurve(course: course, weights: weights))
            })
            curveEndsBySubstance = Dictionary(uniqueKeysWithValues: grouped.map { key, substanceStates in
                let ends = curveEnds[key] ?? substanceStates.map(StripEffectCurves.drawMinutes(for:))
                if zeroOrderCourses[key] != nil { return (key, ends) }
                guard let weights = effectWeights[key] else { return (key, ends) }
                return (key, substanceStates.indices.map { i in
                    StripEffectCurves.visibleDrawMinutes(for: substanceStates[i], weight: weights[i], drawEnd: ends[i])
                })
            })
            statesBySubstance = grouped
            relativeWeightsBySubstance = relative
            effectWeightsBySubstance = effectWeights
        }

        /// Series grouping key separating shape-only (unknown/level) doses from
        /// measured doses of the same substance so a measured solid curve and an
        /// unmeasured dotted timing curve never merge.
        private nonisolated static func seriesKey(for state: ActiveSubstanceState) -> String {
            let base = state.substanceName.lowercased()
            return state.isShapeOnly ? "\(base)|shape-only" : base
        }
    }

    private let tables: Tables
    private let colorMap: [String: Color]
    /// Each curve's color, by its states' canonical name.
    private let curveColors: [String: Color]
    /// Per substance, its longest drawn curve in minutes, so a slice finds
    /// the states that reach it by bisection.
    private var longestCurveEndCache: [String: Double] = [:]

    init(tables: Tables, colorMap: [String: Color]) {
        self.tables = tables
        self.colorMap = colorMap
        var curveColors: [String: Color] = [:]
        for states in tables.statesBySubstance.values {
            for state in states where curveColors[state.canonicalName] == nil {
                curveColors[state.canonicalName] = SubstancePalette.color(for: state.canonicalName, colorMap: colorMap)
            }
        }
        self.curveColors = curveColors
    }

    /// How long each dose's curve holds the strip's live edge open
    /// (``liveEdgeMinutes(for:weight:drawEnd:)``), from its dose.
    func liveEdgeIntervals() -> [DateInterval] {
        tables.statesBySubstance.flatMap { key, substanceStates in
            let ends = tables.curveEndsBySubstance[key] ?? []
            let weights = tables.effectWeightsBySubstance[key]
            return zip(substanceStates.indices, ends).map { index, end in
                let state = substanceStates[index]
                let held = weights.map { Self.liveEdgeMinutes(for: state, weight: $0[index], drawEnd: end) } ?? end
                return DateInterval(start: state.doseTimestamp, duration: max(0, held * 60))
            }
        }
    }

    /// Every substance's curve over the slice `[bottomTime, topTime)`,
    /// sampled on `grid`, in the order of the substances' keys. A substance
    /// whose curve stays a sliver in the slice has no series.
    mutating func series(from bottomTime: Date, to topTime: Date, grid: StripSampleGrid) -> [TimelineDayLayout.CurveSeries] {
        var result: [TimelineDayLayout.CurveSeries] = []
        for (key, states) in tables.statesBySubstance.sorted(by: { $0.key < $1.key }) {
            if let curve = tables.zeroOrderDisplayCurvesBySubstance[key], let first = states.first {
                let values = grid.samples.map { curve.value(at: $0.t) }
                guard (values.max() ?? 0) > Self.minimumVisibleIntensity else { continue }
                result.append(TimelineDayLayout.CurveSeries(
                    color: color(of: first),
                    points: grid.points(values),
                    isUnscaled: tables.relativeWeightsBySubstance[key] == nil && states.allSatisfy(\.doseIsUnscaled),
                    label: first.displayLabel(),
                    valueBelow: min(curve.value(at: bottomTime.addingTimeInterval(-60)), 1),
                ))
                continue
            }
            let ends = tables.curveEndsBySubstance[key] ?? states.map(Self.drawMinutes(for:))
            // Only states whose drawn curve overlaps this slice contribute:
            // in time order, those from the oldest the longest curve can
            // carry into the slice to the last before its top.
            let longest = longestCurveEnd(key: key, ends: ends)
            let earliest = bottomTime.addingTimeInterval(-longest * 60)
            let first = states.partitioningIndex { $0.doseTimestamp >= earliest }
            let indices = states.indices[first...].prefix(while: { states[$0].doseTimestamp <= topTime }).filter { i in
                states[i].doseTimestamp.addingTimeInterval(ends[i] * 60) >= bottomTime
            }
            guard !indices.isEmpty else { continue }
            let relevant = indices.map { states[$0] }
            let relevantEnds = indices.map { ends[$0] }
            let weights = tables.effectWeightsBySubstance[key].map { all in indices.map { all[$0] } }
                ?? relevant.map(\.doseIntensity)

            var values: [Double] = []
            var phases: [TimelineCurvePhase?] = []
            values.reserveCapacity(grid.samples.count)
            phases.reserveCapacity(grid.samples.count)
            var sliceMax = 0.0
            let stack = EffectStack(states: relevant, weights: weights, ends: relevantEnds)
            for sample in grid.samples {
                let v = stack.value(at: sample.t)
                values.append(v)
                phases.append(Self.drawnPhase(at: sample.t, states: relevant, ends: relevantEnds))
                sliceMax = max(sliceMax, v)
            }

            guard sliceMax > Self.minimumVisibleIntensity else { continue }
            // With no ladder or no numeric dose there is no strength to read,
            // only the neutral `unknownIntensity`; the dotted stroke says so.
            // A relative scale reads measured amounts, while shape-only
            // (unknown/level) curves remain dotted under every scale.
            let isShapeOnly = relevant.allSatisfy(\.isShapeOnly)
            let isUnscaled = isShapeOnly || (tables.relativeWeightsBySubstance[key] == nil && relevant.allSatisfy(\.doseIsUnscaled))

            // The weights already bring every stack within the lane; the clamp
            // only absorbs the residue of sampling the stack at its crests.
            let below = stack.value(at: bottomTime.addingTimeInterval(-60))
            result.append(TimelineDayLayout.CurveSeries(
                color: color(of: relevant[0]), points: grid.points(values, phases: phases), isUnscaled: isUnscaled,
                label: relevant[0].displayLabel(),
                valueBelow: min(below, 1),
            ))
        }
        return result
    }

    /// The earliest dose time at which a curve differs from `previous`'s:
    /// before it, every substance has the same states with the same weights,
    /// drawn ends and colors in both. `.distantFuture` when none differs.
    /// `.distantPast` when a zero-order course differs, since it draws from
    /// one clearance pool over the whole log, and when a substance gains or
    /// loses its relative scale.
    func changed(since previous: StripEffectCurves) -> Date {
        var changedFrom = Date.distantFuture
        let old = previous.tables
        for key in Set(tables.statesBySubstance.keys).union(old.statesBySubstance.keys) {
            let states = tables.statesBySubstance[key] ?? []
            let oldStates = old.statesBySubstance[key] ?? []
            let weights = tables.effectWeightsBySubstance[key] ?? []
            let oldWeights = old.effectWeightsBySubstance[key] ?? []
            let ends = tables.curveEndsBySubstance[key] ?? []
            let oldEnds = old.curveEndsBySubstance[key] ?? []
            guard weights.count == states.count, ends.count == states.count,
                  oldWeights.count == oldStates.count, oldEnds.count == oldStates.count,
                  (tables.relativeWeightsBySubstance[key] == nil) == (old.relativeWeightsBySubstance[key] == nil)
            else { return .distantPast }
            var same = 0
            let shared = min(states.count, oldStates.count)
            while same < shared, states[same] == oldStates[same], weights[same] == oldWeights[same], ends[same] == oldEnds[same],
                  color(of: states[same]) == previous.color(of: oldStates[same]) {
                same += 1
            }
            if same == states.count, same == oldStates.count { continue }
            if tables.zeroOrderDisplayCurvesBySubstance[key] != nil || old.zeroOrderDisplayCurvesBySubstance[key] != nil {
                return .distantPast
            }
            // Each substance's states ascend by dose time, so every state
            // past the shared run is dosed at or after these two.
            if same < states.count {
                changedFrom = min(changedFrom, states[same].doseTimestamp)
            }
            if same < oldStates.count {
                changedFrom = min(changedFrom, oldStates[same].doseTimestamp)
            }
        }
        return changedFrom
    }

    /// The longest drawn curve among `key`'s states, in minutes, worked out
    /// once per build from its ``Tables/curveEndsBySubstance`` entry.
    private mutating func longestCurveEnd(key: String, ends: [Double]) -> Double {
        if let cached = longestCurveEndCache[key] { return cached }
        let longest = ends.max() ?? 0
        longestCurveEndCache[key] = longest
        return longest
    }

    /// The palette's color for `state`'s substance, resolved once per build.
    private func color(of state: ActiveSubstanceState) -> Color {
        curveColors[state.canonicalName] ?? SubstancePalette.color(for: state.canonicalName, colorMap: colorMap)
    }

    // MARK: Curve math

    /// A slice skips a substance whose stacked intensity never rises above
    /// this — the last sliver of a curve ending just past the slice's edge.
    private nonisolated static let minimumVisibleIntensity = 0.02

    /// The share of the lane below which a curve no longer holds the strip's
    /// live edge open: narrow enough to be the tail, wide enough to see.
    private nonisolated static let liveEdgeIntensity = 0.1

    /// Stacked effect intensity for one substance at `t` — each dose's
    /// phase-curve shape scaled by its weight (`weights[i]` for `states[i]`),
    /// summed, each drawn up to `ends[i]` minutes past its dose. Unit weight
    /// would send every dose to the lane cap and flatten the peaks. Shape-only
    /// (unknown/level) series take the upper envelope so overlapping unmeasured
    /// doses remain at neutral height.
    nonisolated static func effectValue(at t: Date, states: [ActiveSubstanceState], weights: [Double], ends: [Double]) -> Double {
        EffectStack(states: states, weights: weights, ends: ends).value(at: t)
    }

    /// ``effectValue(at:states:weights:ends:)`` for one stack sampled many
    /// times: the zero-order course and each dose's fitted curve are resolved
    /// once, in `init`.
    nonisolated struct EffectStack {
        private let display: ZeroOrderDisplayCurve?
        private let timestamps: [Date]
        private let curves: [TimelineCurveModel.IntensityCurve]
        private let weights: [Double]
        private let ends: [Double]
        private let shapeOnly: Bool

        init(states: [ActiveSubstanceState], weights: [Double], ends: [Double]) {
            display = TimelineCurveModel.zeroOrderDisplayCurve(for: states, weights: weights)
            let count = display == nil ? min(states.count, weights.count, ends.count) : 0
            timestamps = states.prefix(count).map(\.doseTimestamp)
            curves = states.prefix(count).map(TimelineCurveModel.IntensityCurve.init(for:))
            self.weights = Array(weights.prefix(count))
            self.ends = Array(ends.prefix(count))
            shapeOnly = !states.isEmpty && states.allSatisfy(\.isShapeOnly)
        }

        func value(at t: Date) -> Double {
            if let display { return display.value(at: t) }
            var total = 0.0
            for i in curves.indices {
                let minutes = t.timeIntervalSince(timestamps[i]) / 60
                guard minutes >= 0, minutes <= ends[i] else { continue }
                let value = weights[i] * curves[i].value(at: minutes)
                total = shapeOnly ? max(total, value) : total + value
            }
            return total
        }
    }

    /// The stroke phase at `t`: ``TimelineCurvePhase/phase(at:states:)``, and
    /// on a drawn tail past a dose's modeled total (`ends[i]`, see
    /// ``drawMinutes(for:)``) the phase that total ended in, so the tail keeps
    /// its color instead of reverting to the substance's own.
    nonisolated static func drawnPhase(at t: Date, states: [ActiveSubstanceState], ends: [Double]) -> TimelineCurvePhase? {
        if let phase = TimelineCurvePhase.phase(at: t, states: states) { return phase }
        var newest: (start: Date, phase: TimelineCurvePhase)?
        for (state, end) in zip(states, ends) {
            let minutes = t.timeIntervalSince(state.doseTimestamp) / 60
            guard minutes > state.totalMinutes, minutes <= end,
                  let phase = TimelineCurvePhase.phase(minutes: state.totalMinutes, of: state) else { continue }
            if newest.map({ state.doseTimestamp > $0.start }) ?? true {
                newest = (state.doseTimestamp, phase)
            }
        }
        return newest?.phase
    }

    /// Minutes after the dose its curve is drawn to: the effect window, or
    /// further while the shape is still above baseline at the window's end,
    /// out to where it has settled onto the axis
    /// (``TimelineCurveModel/curveExtent(for:)``, about 1.5 % of the crest).
    /// A profile's `totalMinutes` can fall where the shape still stands at a
    /// seventh of its crest (kratom); ending there would draw a vertical cut.
    nonisolated static func drawMinutes(for state: ActiveSubstanceState) -> Double {
        max(state.totalMinutes, TimelineCurveModel.curveExtent(for: state))
    }

    /// ``drawMinutes(for:)`` cut short where the curve, drawn at `weight` of the
    /// lane, falls below ``minimumVisibleIntensity`` of it. A dose drawn at a
    /// quarter of the lane otherwise spends its last hours as a sliver a point
    /// wide (20 mg of memantine would trail four hours of it), because the shape
    /// lands on the axis relative to its own crest, not to the lane. A dose
    /// that never clears the bar keeps its full end; the slice skips it anyway.
    nonisolated static func visibleDrawMinutes(for state: ActiveSubstanceState, weight: Double, drawEnd: Double) -> Double {
        guard weight > 0 else { return drawEnd }
        let fraction = minimumVisibleIntensity / weight
        guard fraction < 1 else { return drawEnd }
        return min(drawEnd, TimelineCurveModel.fallMinutes(for: state, toFraction: fraction))
    }

    /// How long a dose's effect curve, drawn at `weight` of the lane, holds the
    /// strip's live edge open: until it narrows below ``liveEdgeIntensity`` of
    /// the lane, or to half its own crest for a dose too light to reach that,
    /// and never past `drawEnd`. A long half-life's tail (memantine's) is
    /// drawn down to a sliver; held to that, the edge would stand most of a
    /// screen of empty hours above Now.
    nonisolated static func liveEdgeMinutes(for state: ActiveSubstanceState, weight: Double, drawEnd: Double) -> Double {
        guard weight > 0 else { return drawEnd }
        let fraction = min(liveEdgeIntensity / weight, 0.5)
        return min(drawEnd, TimelineCurveModel.fallMinutes(for: state, toFraction: fraction))
    }

    /// Per-dose divisors that keep one substance's stacked curve within the
    /// lane, for `states` in ascending time order with their `weights` and
    /// drawn `ends` (minutes).
    ///
    /// Each weight caps its own dose at the lane's edge, but a redose stacks
    /// on a curve still running, and the sum can pass it. A dose is divided by
    /// the tallest stacked value its own drawn curve passes through — sampled
    /// at the come-up end, crest and peak end of every dose overlapping it —
    /// and never by less than 1. Every dose running at a moment is divided by
    /// at least the stack there, so the sum stays at or under the edge; a dose
    /// that overlaps no other keeps exactly its weight. Dividing per dose, not
    /// per moment, keeps the curve
    /// continuous where the divisor changes.
    nonisolated static func stackDivisors(states: [ActiveSubstanceState], weights: [Double], ends: [Double]) -> [Double] {
        guard weights.count == states.count, ends.count == states.count else {
            return Array(repeating: 1, count: states.count)
        }
        let longest = ends.max() ?? 0
        return states.indices.map { i in
            let start = states[i].doseTimestamp
            let end = start.addingTimeInterval(ends[i] * 60)
            // Sorted by dose time: an overlapping dose started at most one
            // longest curve earlier, and no later than this curve's end.
            let earliest = start.addingTimeInterval(-longest * 60)
            var lo = i
            while lo > 0, states[lo - 1].doseTimestamp >= earliest {
                lo -= 1
            }
            var hi = i
            while hi + 1 < states.count, states[hi + 1].doseTimestamp <= end {
                hi += 1
            }
            let peers = (lo ... hi).filter { j in
                states[j].doseTimestamp.addingTimeInterval(ends[j] * 60) >= start
            }
            guard peers.count > 1 else { return 1 }
            let peerStates = peers.map { states[$0] }
            let peerWeights = peers.map { weights[$0] }
            let peerEnds = peers.map { ends[$0] }
            var tallest = 0.0
            let stack = EffectStack(states: peerStates, weights: peerWeights, ends: peerEnds)
            for peer in peerStates {
                let crest = (peer.comeupEndMinutes + peer.peakEndMinutes) / 2
                for minutes in [peer.comeupEndMinutes, crest, peer.peakEndMinutes] {
                    let t = peer.doseTimestamp.addingTimeInterval(minutes * 60)
                    guard t >= start, t <= end else { continue }
                    tallest = max(tallest, stack.value(at: t))
                }
            }
            return max(1, tallest)
        }
    }

    /// One substance's per-dose curve weights under a relative
    /// ``TimelineCurveScale``, for `states` in ascending time order.
    ///
    /// A dose weighs its amount on the ladder (``ActiveSubstanceState/doseMagnitude``,
    /// uncapped so doses past heavy still rank), or its raw amount when the
    /// substance has no ladder. The curves stack those weights, and each
    /// dose's crest — the stacked value midway through its peak — is a
    /// candidate reference. A dose is then divided by the tallest crest among
    /// the doses in `lookback` before it, itself included (every dose, before
    /// or after, when `lookback` is infinite), so the largest recent dose
    /// reaches the lane's edge. Dividing per dose, not per moment, keeps the
    /// stacked curve continuous where the reference changes.
    static func relativeWeights(states: [ActiveSubstanceState], lookback: TimeInterval) -> [Double] {
        guard !states.isEmpty else { return [] }
        // Raw amounts only when no dose can be read on a ladder and every dose
        // carries a numeric amount; an unknown-amount dose has no number to rank.
        let usesAmount = states.allSatisfy { $0.doseIsUnscaled && $0.amount > 0 }
        let raw = states.map { usesAmount ? $0.amount : $0.doseMagnitude }
        let ends = states.map(drawMinutes(for:))
        let longest = ends.max() ?? 0

        let crests = states.indices.map { j in
            let state = states[j]
            let crest = state.doseTimestamp.addingTimeInterval(
                (state.comeupEndMinutes + state.peakEndMinutes) / 2 * 60,
            )
            // Only doses taken within the longest effect before the crest can
            // still be running at it.
            let earliest = crest.addingTimeInterval(-longest * 60)
            var lo = j
            while lo > 0, states[lo - 1].doseTimestamp >= earliest {
                lo -= 1
            }
            var hi = j
            while hi + 1 < states.count, states[hi + 1].doseTimestamp <= crest {
                hi += 1
            }
            return effectValue(at: crest, states: Array(states[lo ... hi]), weights: Array(raw[lo ... hi]), ends: Array(ends[lo ... hi]))
        }

        if lookback.isInfinite {
            let reference = crests.max() ?? 0
            return raw.map { reference > 0 ? $0 / reference : 0 }
        }
        return states.indices.map { i in
            let earliest = states[i].doseTimestamp.addingTimeInterval(-lookback)
            var reference = crests[i]
            var j = i
            while j > 0, states[j - 1].doseTimestamp >= earliest {
                j -= 1
                reference = max(reference, crests[j])
            }
            return reference > 0 ? raw[i] / reference : 0
        }
    }
}
