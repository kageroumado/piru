import SwiftUI

/// The heights ``TimelineGraphRenderer`` draws its curves at — each dose on
/// its own, or each redose stack summed — and what a scrub reads off them.
/// Every painter that draws a curve and every readout that sits on one goes
/// through here, so the dot, the milestone and the stroke agree.
struct TimelineGraphCurves {
    let substances: [ActiveSubstanceState]
    private let derived: TimelineCurveModel.Derived
    private let stackRedoses: Bool

    init(substances: [ActiveSubstanceState], derived: TimelineCurveModel.Derived, stackRedoses: Bool) {
        self.substances = substances
        self.derived = derived
        self.stackRedoses = stackRedoses
    }

    var earliestDose: Date {
        derived.earliestDose
    }

    /// Multiplier mapping the tallest curve to full height (capped so a tiny
    /// floor value can't blow up beyond the graph).
    var yNormalization: Double {
        derived.yNormalization
    }

    /// One lane per distinct substance, in first-dose order, carrying every dose
    /// of that substance so redoses share a lane.
    var laneGroups: [TimelineCurveModel.LaneGroup] {
        TimelineCurveModel.laneGroups(of: substances)
    }

    /// Single-dose (non-stacked) height: the same saturating Hill link applied
    /// to this dose's magnitude, so a lone dose and a stacked group of the same
    /// total agree on height. The *unclamped* magnitude already encodes relative
    /// dose size (a 17 g alcohol renders ~half a 34 g, a heavy dose saturates),
    /// so no separate multi-dose multiplier is needed. `substances`/`maxDose`
    /// are retained for call-site symmetry with the stacked path.
    func heightScale(for substance: ActiveSubstanceState) -> Double {
        TimelineCurveModel.heightScale(for: substance, substances: substances, maxDose: derived.maxDoseBySubstance)
    }

    /// The amplitude this unstacked dose's curve is drawn to
    /// (``TimelineCurveModel/drawnAmplitude(for:substances:maxDose:yNorm:)``).
    func drawnAmplitude(for substance: ActiveSubstanceState) -> Double {
        TimelineCurveModel.drawnAmplitude(
            for: substance, substances: substances, maxDose: derived.maxDoseBySubstance, yNorm: yNormalization,
            ownPeakDivisors: derived.ownPeakDivisors,
        )
    }

    // MARK: Stacks

    /// Groups substance states by lowercased substance name, preserving original order.
    var stackedGroups: [[ActiveSubstanceState]] {
        derived.stackedGroups
    }

    /// A group's combined intensity at `global` minutes after `earliestDose`
    /// (``TimelineCurveModel/stackedIntensity(atGlobalMinutes:group:course:curves:earliestDose:)``).
    /// `course` and `curves` are resolved once per group: ``stackedCourse(_:)``
    /// and ``stackedCurves(_:)`` for a derived group, else by the caller per draw.
    func stackedIntensity(atGlobalMinutes global: Double, group: [ActiveSubstanceState], course: PKModel.ZeroOrderCourse?, curves: [TimelineCurveModel.IntensityCurve]?) -> Double {
        TimelineCurveModel.stackedIntensity(atGlobalMinutes: global, group: group, course: course, curves: curves, earliestDose: derived.earliestDose)
    }

    func stackedGroupRange(_ group: [ActiveSubstanceState], course: PKModel.ZeroOrderCourse?) -> (start: Double, end: Double) {
        TimelineCurveModel.stackedGroupRange(group, course: course, earliestDose: derived.earliestDose)
    }

    /// Stacked group `index`'s zero-order clearance course, from the derived model.
    func stackedCourse(_ index: Int) -> PKModel.ZeroOrderCourse? {
        derived.stackedCourses.indices.contains(index) ? derived.stackedCourses[index] : nil
    }

    /// Stacked group `index`'s fitted dose curves, from the derived model.
    func stackedCurves(_ index: Int) -> [TimelineCurveModel.IntensityCurve]? {
        derived.stackedCurves.indices.contains(index) ? derived.stackedCurves[index] : nil
    }

    /// What ``TimelineGraphCurvePainter/drawStacked(in:)`` scales the sampled
    /// curve of stacked group `index` by, computed once with the derived
    /// model. The scrub dots and the milestones read heights through it, so
    /// they sit on the line as drawn.
    func stackedAmplitudeFactor(_ index: Int) -> Double {
        derived.stackedAmplitudeFactors.indices.contains(index) ? derived.stackedAmplitudeFactors[index] : 1
    }

    // MARK: Scrub inspection

    /// One curve's value at a scrubbed instant, used by both the in-canvas dots
    /// and the SwiftUI callout. `value` is the normalized [0, 1] height on the
    /// scale every curve shares, where the dot sits; `shareOfPeak` is that height
    /// over the curve's own highest point, which is what the callout prints.
    struct ScrubSample: Identifiable {
        let id: Int
        let name: String
        /// Dose disambiguator (e.g. `"120 mg"` vs `"? mg"`) populated only when
        /// multiple samples at the same scrubbed instant share ``name``.
        let detail: String?
        let color: Color
        let value: Double
        let shareOfPeak: Double
        let phase: LocalizedStringResource?
    }

    /// Every curve present at `global` minutes (since `earliestDose`), sorted
    /// strongest-first. Handles both stacked and per-dose rendering so the
    /// readout matches whatever the canvas drew.
    func scrubSamples(atMinute global: Double) -> [ScrubSample] {
        let yNorm = yNormalization
        struct RawSample {
            let id: Int
            let name: String
            let doseDetail: String?
            let timestamp: Date
            let color: Color
            let value: Double
            let shareOfPeak: Double
            let phase: LocalizedStringResource?
        }
        var raw: [RawSample] = []
        if stackRedoses {
            for (gi, group) in stackedGroups.enumerated() {
                guard let first = group.first else { continue }
                let course = stackedCourse(gi)
                let (gStart, gEnd) = stackedGroupRange(group, course: course)
                guard global >= gStart, global <= gEnd else { continue }
                let v = min(1, max(0, stackedIntensity(atGlobalMinutes: global, group: group, course: course, curves: stackedCurves(gi)) * yNorm * stackedAmplitudeFactor(gi)))
                guard v > 0.01 else { continue }
                let leading = leadingDose(of: group, atMinute: global) ?? first
                raw.append(RawSample(
                    id: gi,
                    name: first.substanceName,
                    doseDetail: scrubDoseDetail(for: group),
                    timestamp: first.doseTimestamp,
                    color: first.tint.color,
                    value: v,
                    shareOfPeak: shareOfPeak(v, curve: gi),
                    phase: scrubPhaseName(elapsed: global - minutesFromStart(of: leading), for: leading),
                ))
            }
        } else {
            for (i, s) in substances.enumerated() {
                let offset = s.doseTimestamp.timeIntervalSince(earliestDose) / 60
                let local = global - offset
                guard local >= 0, local <= TimelineCurveModel.curveExtent(for: s) else { continue }
                let v = min(1, max(0, TimelineCurveModel.intensity(at: local, for: s) * drawnAmplitude(for: s)))
                guard v > 0.01 else { continue }
                raw.append(RawSample(
                    id: i,
                    name: s.substanceName,
                    doseDetail: scrubDoseDetail(for: [s]),
                    timestamp: s.doseTimestamp,
                    color: s.tint.color,
                    value: v,
                    shareOfPeak: shareOfPeak(v, curve: i),
                    phase: scrubPhaseName(elapsed: local, for: s),
                ))
            }
        }
        var nameCounts: [String: Int] = [:]
        var nameDetailCounts: [String: Int] = [:]
        for item in raw {
            let nameKey = item.name.lowercased()
            nameCounts[nameKey, default: 0] += 1
            if let detail = item.doseDetail {
                nameDetailCounts["\(nameKey)|\(detail)", default: 0] += 1
            }
        }
        return raw
            .sorted { $0.value > $1.value }
            .map { item in
                let nameKey = item.name.lowercased()
                let resolvedDetail: String?
                if (nameCounts[nameKey] ?? 0) > 1 {
                    if let detail = item.doseDetail, (nameDetailCounts["\(nameKey)|\(detail)"] ?? 0) > 1 {
                        let clock = AppDateText.string(from: item.timestamp, template: "j:mm")
                        resolvedDetail = "\(detail) · \(clock)"
                    } else {
                        resolvedDetail = item.doseDetail
                    }
                } else {
                    resolvedDetail = nil
                }
                return ScrubSample(
                    id: item.id,
                    name: item.name,
                    detail: resolvedDetail,
                    color: item.color,
                    value: item.value,
                    shareOfPeak: item.shareOfPeak,
                    phase: item.phase,
                )
            }
    }

    /// The clock time `global` minutes after the first dose drawn.
    func clockTime(atMinute global: Double) -> String {
        AppDateText.string(from: earliestDose.addingTimeInterval(global * 60), template: "j:mm")
    }

    /// Compact dose text used to disambiguate duplicate same-substance scrub rows.
    private func scrubDoseDetail(for group: [ActiveSubstanceState]) -> String? {
        guard let first = group.first else { return nil }
        if group.count == 1 {
            if first.isShapeOnly { return "? \(first.unit)" }
            return "\(first.amount.doseFormatted) \(first.unit)"
        }
        if group.allSatisfy(\.isShapeOnly) {
            return "? \(first.unit)"
        }
        let unit = first.unit
        if group.allSatisfy({ !$0.isShapeOnly && $0.unit == unit }) {
            let sum = group.reduce(0.0) { $0 + $1.amount }
            return "\(sum.doseFormatted) \(unit)"
        }
        return first.isShapeOnly ? "? \(unit)" : "\(first.amount.doseFormatted) \(unit)"
    }

    /// Localized phase label for a dose `elapsed` minutes in: the phase the
    /// dose-detail hero names at that moment.
    private func scrubPhaseName(elapsed: Double, for s: ActiveSubstanceState) -> LocalizedStringResource? {
        guard elapsed >= 0, elapsed <= s.totalMinutes else { return nil }
        return DosePhase.at(s, elapsedMinutes: elapsed).name
    }

    /// Minutes between the first dose drawn and this one.
    private func minutesFromStart(of dose: ActiveSubstanceState) -> Double {
        dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
    }

    /// The dose of a stack that contributes most at `global` minutes. Its phase
    /// is the stack's: after a redose the first dose may be wearing off while
    /// the curve on screen climbs to the second one's peak.
    private func leadingDose(of group: [ActiveSubstanceState], atMinute global: Double) -> ActiveSubstanceState? {
        guard group.count > 1 else { return group.first }
        return group
            .filter { global >= minutesFromStart(of: $0) }
            .max { contribution(of: $0, atMinute: global) < contribution(of: $1, atMinute: global) }
    }

    private func contribution(of dose: ActiveSubstanceState, atMinute global: Double) -> Double {
        dose.doseMagnitude * TimelineCurveModel.intensity(at: global - minutesFromStart(of: dose), for: dose)
    }

    /// A drawn height as a share of its own curve's highest point, so the crest
    /// reads 100% whatever else is on the graph.
    private func shareOfPeak(_ value: Double, curve index: Int) -> Double {
        guard derived.drawnPeaks.indices.contains(index), derived.drawnPeaks[index] > 0 else { return value }
        return min(1, value / derived.drawnPeaks[index])
    }
}
