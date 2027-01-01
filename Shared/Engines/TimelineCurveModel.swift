import Foundation
import os

/// Pure curve-synthesis math behind ``TimelineGraphView``, extracted into a
/// namespace of static functions so it can run anywhere (the off-main
/// `computeDerived` pass, widget snapshots) and be tested directly.
///
/// Everything here is a pure function of its inputs: the Bateman/phase-shaped
/// effect curves, the `Hill(Σ magnitude·bell)` redose merge, amplitude
/// γ-compression, tail scanning, and the lane/tick layout math. No view state —
/// ``TimelineModelCache`` and the `Derived` memoization wiring stay with the
/// view.
nonisolated enum TimelineCurveModel {
    /// All input-derived geometry that does **not** depend on zoom/pan/scrub —
    /// computed exactly once in `init` so the `Canvas` closure and the span
    /// accessors read O(1) stored values instead of re-walking the PK curves on
    /// every property access. This collapses the former recomputation diamond
    /// (each `visibleSpan`/`totalSpan` read re-ran the 240-step `renderedTail`
    /// scan ~10×, and `earliestDose` re-mapped + re-`min`'d the dose array on
    /// every one of its 24 call sites) down to a single evaluation per instance.
    struct Derived {
        let earliestDose: Date
        let maxDoseBySubstance: [String: Double]
        let stackedGroups: [[ActiveSubstanceState]]
        /// Per ``stackedGroups`` entry, its ``zeroOrderCourse(for:)``, resolved
        /// once so a curve sampled hundreds of times per draw never rebuilds
        /// the clearance course per sample.
        let stackedCourses: [PKModel.ZeroOrderCourse?]
        /// Per ``stackedGroups`` entry, each dose's ``IntensityCurve`` in group
        /// order, fitted once so a sampled stack never refits a dose per sample.
        var stackedCurves: [[IntensityCurve]] = []
        /// Per ``stackedGroups`` entry, what its sampled curve is scaled by
        /// (``stackedAmplitudeFactor(_:earliestDose:yNorm:)``): the drawn
        /// curve, the scrub dots and the milestones all read this one value.
        let stackedAmplitudeFactors: [Double]
        /// Per lowercased substance name, the highest point its unstacked doses
        /// reach before scaling — set only for ``TimelineCurveHeight/ownPeak``,
        /// where each dose is drawn at its height over this, so the
        /// substance's tallest dose fills the graph.
        var ownPeakDivisors: [String: Double]?
        /// The highest point of each curve as drawn, in drawing order: one per
        /// ``stackedGroups`` entry when redoses stack, else one per dose. A
        /// height over its own entry here is that curve's share of its peak.
        let drawnPeaks: [Double]
        let peakCurveValue: Double
        let yNormalization: Double
        /// `renderedTail(threshold: 0.01)` — the full scrollable extent, out to
        /// where the last drawn curve meets the baseline.
        let rawDataTail: Double
        /// `renderedTail(threshold: 0.20, framing: true)` — labeled-active window.
        let rawActivityTail: Double
    }

    /// One lane per distinct substance, in first-dose order, carrying every dose
    /// of that substance so redoses share a lane.
    struct LaneGroup {
        let name: String
        let tint: P3Color
        let doses: [ActiveSubstanceState]
    }

    /// A duration-less substance rendered as its own lane: a name label plus a
    /// baseline row of dots, one per dose.
    struct MarkerLane {
        let name: String
        let tint: P3Color
        let markers: [DoseMarker]
    }

    /// Hard cap on the timeline window (48h). Activity past this is clipped so
    /// the meaningful first two days stay legible.
    nonisolated static let maxDisplayMinutes: Double = 48 * 60

    /// How long after its last dose a day-bounded graph keeps drawing.
    nonisolated static let dayBoundMinutes: Double = 24 * 60

    /// Target number of time labels on the x-axis for consistency.
    nonisolated static let targetTickCount: Int = 8

    /// Choose a clean tick interval that yields ~8 labels for the given span.
    nonisolated static func intervalForSpan(_ span: Double) -> Double {
        let candidates: [Double] = [15, 30, 60, 120, 240, 480, 720, 1_440]
        let ideal = span / Double(targetTickCount)
        return candidates.first { $0 >= ideal } ?? 1_440
    }

    /// Build the entire ``Derived`` model in dependency order — once, in `init`.
    /// Every helper it calls is `static`/pure precisely so this can run before
    /// the view's stored properties are initialized.
    nonisolated static func computeDerived(
        substances: [ActiveSubstanceState],
        markers: [DoseMarker],
        stackRedoses: Bool,
        dayBounded: Bool,
        currentTime: Date,
        curveHeight: TimelineCurveHeight = .doseStrength,
    ) -> Derived {
        let earliest = (substances.map(\.doseTimestamp) + markers.map(\.timestamp)).min() ?? currentTime
        var maxDose: [String: Double] = [:]
        for s in substances {
            let key = s.substanceName.lowercased()
            maxDose[key] = max(maxDose[key] ?? 0, s.amount)
        }
        let groups = stackRedoses ? Self.stackedGroups(of: substances) : []
        let courses = groups.map(zeroOrderCourse(for:))
        let stackedCurves = groups.map { $0.map(IntensityCurve.init(for:)) }
        let peak = Self.peakCurveValue(
            substances: substances,
            stackedGroups: groups,
            stackedCourses: courses,
            stackedCurves: stackedCurves,
            earliestDose: earliest,
            maxDose: maxDose,
            stackRedoses: stackRedoses,
        )
        let yNorm = min(1.0 / peak, 20.0)
        let displayCap = displayCap(substances: substances, markers: markers, earliestDose: earliest, dayBounded: dayBounded)
        let ownPeak = curveHeight == .ownPeak
        let amplitudeFactors: [Double] = if ownPeak {
            ownPeakStackedFactors(groups: groups, courses: courses, curves: stackedCurves, earliestDose: earliest, yNorm: yNorm)
        } else {
            groups.indices.map { index in
                stackedAmplitudeFactor(groups[index], course: courses[index], curves: stackedCurves[index], earliestDose: earliest, yNorm: yNorm)
            }
        }
        let divisors = ownPeak && !stackRedoses ? ownPeakDivisors(substances: substances, maxDose: maxDose) : nil
        let drawnPeaks: [Double] = if stackRedoses {
            groups.indices.map { index in
                let (group, course, curves, factor) = (groups[index], courses[index], stackedCurves[index], amplitudeFactors[index])
                let range = stackedGroupRange(group, course: course, earliestDose: earliest)
                return sampledPeak(from: range.start, to: range.end) {
                    stackedIntensity(atGlobalMinutes: $0, group: group, course: course, curves: curves, earliestDose: earliest) * yNorm * factor
                }
            }
        } else {
            substances.map { substance in
                let amplitude = drawnAmplitude(for: substance, substances: substances, maxDose: maxDose, yNorm: yNorm, ownPeakDivisors: divisors)
                let curve = IntensityCurve(for: substance)
                return sampledPeak(from: 0, to: curveExtent(for: substance)) { curve.value(at: $0) * amplitude }
            }
        }
        // The own-peak heights lift a light substance's curve, so its tail
        // stays above the threshold longer: scan what is drawn.
        let tailFactors = ownPeak ? amplitudeFactors : nil
        let dataTail = Self.renderedTail(threshold: 0.01, framing: false, substances: substances, stackedGroups: groups, stackedCourses: courses, stackedCurves: stackedCurves, earliestDose: earliest, yNorm: yNorm, maxDose: maxDose, stackRedoses: stackRedoses, displayCap: displayCap, stackedFactors: tailFactors, ownPeakDivisors: divisors)
        let activityTail = Self.renderedTail(threshold: 0.20, framing: true, substances: substances, stackedGroups: groups, stackedCourses: courses, stackedCurves: stackedCurves, earliestDose: earliest, yNorm: yNorm, maxDose: maxDose, stackRedoses: stackRedoses, displayCap: displayCap, stackedFactors: tailFactors, ownPeakDivisors: divisors)
        return Derived(
            earliestDose: earliest,
            maxDoseBySubstance: maxDose,
            stackedGroups: groups,
            stackedCourses: courses,
            stackedCurves: stackedCurves,
            stackedAmplitudeFactors: amplitudeFactors,
            ownPeakDivisors: divisors,
            drawnPeaks: drawnPeaks,
            peakCurveValue: peak,
            yNormalization: yNorm,
            rawDataTail: dataTail,
            rawActivityTail: activityTail,
        )
    }

    /// How far the axis may reach, in minutes after the first dose. A
    /// day-bounded host (journal card, day detail) shows the 24 h after the
    /// *last* dose, so a late redose keeps its whole curve; every other host
    /// stops at ``maxDisplayMinutes``.
    nonisolated static func displayCap(
        substances: [ActiveSubstanceState], markers: [DoseMarker], earliestDose: Date, dayBounded: Bool,
    ) -> Double {
        guard dayBounded else { return maxDisplayMinutes }
        let latest = (substances.map(\.doseTimestamp) + markers.map(\.timestamp)).max() ?? earliestDose
        return latest.timeIntervalSince(earliestDose) / 60 + dayBoundMinutes
    }

    /// The highest value `height` takes at ``stackedCurveSteps`` even steps.
    private nonisolated static func sampledPeak(from start: Double, to end: Double, height: (Double) -> Double) -> Double {
        guard end > start else { return 0 }
        return (0 ... stackedCurveSteps).reduce(0) { peak, step in
            max(peak, height(start + Double(step) / Double(stackedCurveSteps) * (end - start)))
        }
    }

    /// Empirically find where the rendered curve envelope returns toward
    /// baseline: the latest minute at which the tallest drawn curve still
    /// exceeds `threshold` of full graph height. Params/scale are precomputed
    /// once (not per sample) so the scan stays cheap.
    ///
    /// When `framing` is true, curves that never decay below `threshold` within
    /// the window (persistent long-acting background like a daily maintenance
    /// med) are dropped from the envelope, so they don't drag the default frame
    /// out to days and crush the acute action. They still count toward the full
    /// scrollable extent (`framing: false`). If every curve is persistent, none
    /// are dropped, so a long-acting-only day still shows its curve.
    nonisolated static func renderedTail(
        threshold: Double,
        framing: Bool,
        substances: [ActiveSubstanceState],
        stackedGroups: [[ActiveSubstanceState]],
        stackedCourses: [PKModel.ZeroOrderCourse?],
        stackedCurves: [[IntensityCurve]]? = nil,
        earliestDose: Date,
        yNorm: Double,
        maxDose: [String: Double],
        stackRedoses: Bool,
        displayCap: Double,
        stackedFactors: [Double]? = nil,
        ownPeakDivisors: [String: Double]? = nil,
    ) -> Double {
        var curves: [(Double) -> Double] = []
        var upper: Double = 1

        if stackRedoses {
            for (index, (group, course)) in zip(stackedGroups, stackedCourses).enumerated() {
                let doseCurves = stackedCurves?[index]
                upper = max(upper, Self.stackedGroupRange(group, course: course, earliestDose: earliestDose).end)
                let factor = stackedFactors.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? 1
                curves.append { t in
                    Self.stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: doseCurves, earliestDose: earliestDose) * yNorm * factor
                }
            }
        } else {
            for s in substances {
                let offset = s.doseTimestamp.timeIntervalSince(earliestDose) / 60
                let scale = Self.drawnAmplitude(for: s, substances: substances, maxDose: maxDose, yNorm: yNorm, ownPeakDivisors: ownPeakDivisors)
                let curve = IntensityCurve(for: s)
                upper = max(upper, offset + Self.curveExtent(for: s))
                curves.append { t in
                    let local = t - offset
                    return local >= 0 ? curve.value(at: local) * scale : 0
                }
            }
        }
        upper = min(upper, displayCap)

        var contributing = curves
        if framing {
            let transient = curves.filter { $0(upper) < threshold }
            if !transient.isEmpty { contributing = transient }
        }

        let steps = 240
        var lastActive: Double = 0
        for i in 0 ... steps {
            let t = Double(i) / Double(steps) * upper
            var h = 0.0
            for curve in contributing {
                h = max(h, curve(t))
                if h >= threshold { break }
            }
            if h >= threshold { lastActive = t }
        }
        return max(lastActive, 1)
    }

    /// Single-dose (non-stacked) height: the same saturating Hill link applied
    /// to this dose's magnitude, so a lone dose and a stacked group of the same
    /// total agree on height. The *unclamped* magnitude already encodes relative
    /// dose size (a 17 g alcohol renders ~half a 34 g, a heavy dose saturates),
    /// so no separate multi-dose multiplier is needed. `substances`/`maxDose`
    /// are retained for call-site symmetry with the stacked path.
    nonisolated static func heightScale(
        for substance: ActiveSubstanceState,
        substances _: [ActiveSubstanceState],
        maxDose _: [String: Double],
    ) -> Double {
        max(0.0001, hill(substance.doseMagnitude))
    }

    /// The amplitude an unstacked dose's curve is drawn to: its ``heightScale(for:substances:maxDose:)``
    /// normalized by `yNorm` so the tallest curve fills the graph, then lifted by
    /// ``compressedAmplitude(_:)``. The drawn curve, its now-dot, the scrub dots and
    /// readout, the milestones and the tail scan all multiply ``intensity(at:for:)``
    /// by this one value, so each lands on the line the canvas draws.
    ///
    /// With `ownPeakDivisors` (``TimelineCurveHeight/ownPeak``) the dose is
    /// drawn at its height over its substance's highest dose instead, uncompressed,
    /// so the tallest reaches the top and a dose twice the size stands twice as tall.
    nonisolated static func drawnAmplitude(
        for substance: ActiveSubstanceState,
        substances: [ActiveSubstanceState],
        maxDose: [String: Double],
        yNorm: Double,
        ownPeakDivisors: [String: Double]? = nil,
    ) -> Double {
        let scale = heightScale(for: substance, substances: substances, maxDose: maxDose)
        if let divisor = ownPeakDivisors?[substance.substanceName.lowercased()], divisor > 0 {
            return scale / divisor
        }
        return compressedAmplitude(scale * yNorm)
    }

    /// Per lowercased substance name, the highest unscaled point any of its
    /// doses reaches: its ``heightScale(for:substances:maxDose:)`` times the
    /// peak of its own curve, which is below 1 only for a dose taken over time.
    nonisolated static func ownPeakDivisors(substances: [ActiveSubstanceState], maxDose: [String: Double]) -> [String: Double] {
        var divisors: [String: Double] = [:]
        for substance in substances {
            let scale = heightScale(for: substance, substances: substances, maxDose: maxDose)
            var peak = 1.0
            if let duration = substance.consumptionDurationMinutes, duration > 0 {
                let curve = IntensityCurve(for: substance)
                peak = sampledPeak(from: 0, to: curveExtent(for: substance)) { curve.value(at: $0) }
            }
            let key = substance.substanceName.lowercased()
            divisors[key] = max(divisors[key] ?? 0, scale * max(peak, 0.0001))
        }
        return divisors
    }

    /// The ``TimelineCurveHeight/ownPeak`` factor for each stacked group: one
    /// over the highest point any group of the same substance reaches, so that
    /// substance's summed curve tops out at the graph's full height and its
    /// redoses keep their size against it.
    nonisolated static func ownPeakStackedFactors(
        groups: [[ActiveSubstanceState]],
        courses: [PKModel.ZeroOrderCourse?],
        curves: [[IntensityCurve]],
        earliestDose: Date,
        yNorm: Double,
    ) -> [Double] {
        let peaks = groups.indices.map { index in
            let range = stackedGroupRange(groups[index], course: courses[index], earliestDose: earliestDose)
            return sampledPeak(from: range.start, to: range.end) {
                stackedIntensity(atGlobalMinutes: $0, group: groups[index], course: courses[index], curves: curves[index], earliestDose: earliestDose)
            }
        }
        var substancePeak: [String: Double] = [:]
        for (group, peak) in zip(groups, peaks) {
            guard let key = group.first?.substanceName.lowercased() else { continue }
            substancePeak[key] = max(substancePeak[key] ?? 0, peak)
        }
        return groups.map { group in
            guard let key = group.first?.substanceName.lowercased(), let peak = substancePeak[key], peak > 0, yNorm > 0 else { return 1 }
            return 1 / (peak * yNorm)
        }
    }

    /// Highest curve peak across all substances/groups. Used to normalize the
    /// y-axis so the tallest curve fills the height — a lone low dose then
    /// reaches the top instead of rendering as a flat sliver, and multiple
    /// curves keep their relative proportions.
    nonisolated static func peakCurveValue(
        substances: [ActiveSubstanceState],
        stackedGroups: [[ActiveSubstanceState]],
        stackedCourses: [PKModel.ZeroOrderCourse?],
        stackedCurves: [[IntensityCurve]]? = nil,
        earliestDose: Date,
        maxDose: [String: Double],
        stackRedoses: Bool,
    ) -> Double {
        if stackRedoses {
            var maxV = 0.0
            for (index, (group, course)) in zip(stackedGroups, stackedCourses).enumerated() {
                let (s, e) = Self.stackedGroupRange(group, course: course, earliestDose: earliestDose)
                guard e > s else { continue }
                let curves = stackedCurves?[index]
                let steps = 48
                for i in 0 ... steps {
                    let t = s + Double(i) / Double(steps) * (e - s)
                    maxV = max(maxV, Self.stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: curves, earliestDose: earliestDose))
                }
            }
            return max(maxV, 0.0001)
        } else {
            return max(substances.map { substance in
                let scale = Self.heightScale(for: substance, substances: substances, maxDose: maxDose)
                guard let duration = substance.consumptionDurationMinutes, duration > 0 else { return scale }
                let curve = IntensityCurve(for: substance)
                let peak = Self.sampledPeak(from: 0, to: Self.curveExtent(for: substance)) {
                    curve.value(at: $0)
                }
                return scale * max(peak, 0.0001)
            }.max() ?? 1, 0.0001)
        }
    }

    // MARK: - Heavy-dose threshold region

    /// Height, in the same `0...1` units the curves are drawn in, at which the
    /// substance's published heavy-dose bound falls — or `nil` when there is no
    /// honest place to put it.
    ///
    /// The y-axis carries **shape, not magnitude**: it is normalized so the
    /// tallest curve on screen fills the height, which means a height only means
    /// something relative to the other curves sharing it. So this answers only
    /// for a graph showing **one substance**, where "relative to the other
    /// curves" collapses to "relative to itself" and the axis becomes readable
    /// as that substance's own dose scale. Mixed graphs get `nil` rather than a
    /// line whose position would change when an unrelated dose is logged.
    ///
    /// It also returns `nil` whenever the answer is off the top of the graph,
    /// which is the common case and the important one: a dose below the heavy
    /// bound puts the threshold *above* the curve's peak, i.e. above full
    /// height. Nothing is drawn — the region appears exactly when the modeled
    /// level actually reaches it.
    ///
    /// Two renderers, two arithmetics, because they normalize differently:
    ///
    /// - **Stacked** (`stackRedoses`): values are `hill(Σ magnitude·bell)·yNorm`,
    ///   so the threshold is `hill(threshold)·yNorm`. The per-group amplitude
    ///   compression is exactly `1` for a lone group (its peak is already `1`
    ///   after normalization), so it drops out.
    /// - **Non-stacked**: a dose is drawn as `bell(t)` scaled to amplitude
    ///   `hill(magnitude)·yNorm`, which for a lone dose is `1`. The level reaches
    ///   the bound where `magnitude·bell = threshold`, i.e. at height
    ///   `threshold / magnitude`.
    ///
    /// Both give `1.0` — the curve's own crest — for a dose sitting exactly on
    /// the bound, which is the shared check that they agree.
    nonisolated static func heavyThresholdHeight(
        substances: [ActiveSubstanceState],
        stackedGroups: [[ActiveSubstanceState]],
        stackRedoses: Bool,
        yNormalization: Double,
    ) -> Double? {
        guard let first = substances.first else { return nil }
        // One substance only — see above. (Redoses of it are fine and are the
        // interesting case: three doses can clear a bound one dose doesn't.)
        let name = first.substanceName.lowercased()
        guard substances.allSatisfy({ $0.substanceName.lowercased() == name }) else { return nil }
        // Every dose must agree on the bound; they will, being the same
        // substance and route ladder, but a disagreement means one of them was
        // scaled off a fallback and the region would be meaningless.
        let thresholds = substances.map(\.heavyThresholdMagnitude)
        guard let threshold = thresholds.first ?? nil, threshold > 0,
              thresholds.allSatisfy({ $0 == threshold }) else { return nil }

        let height: Double
        if stackRedoses {
            guard stackedGroups.count == 1 else { return nil }
            height = hill(threshold) * yNormalization
        } else {
            guard substances.count == 1 else { return nil }
            let magnitude = max(first.doseMagnitude, 0.0001)
            height = threshold / magnitude
        }
        // Above the plot, or flush with its ceiling where the band would be a
        // hairline nobody can read.
        guard height > 0, height <= 0.98 else { return nil }
        return height
    }

    /// Compression exponent applied to each curve's *amplitude* — the peak
    /// height it's scaled to — never to its time-varying shape. Linear
    /// (`1.0`) makes a threshold dose beside a heavy one collapse to an
    /// unreadable sliver and its long elimination skirt hug the axis. `< 1`
    /// lifts the low end (a 10 %-of-peak dose rises to ~32 % at `0.5`) while
    /// pinning the tallest curve at full height and preserving dose ordering.
    /// Because only the amplitude is scaled, onset/peak/offset proportions —
    /// and the relative tail length — are untouched; the light dose simply
    /// reads as a real hump instead of a flat smear.
    nonisolated static let amplitudeGamma: Double = 0.5

    /// Map a linear normalized amplitude in `[0, 1]` to its display height,
    /// compressing the low end so faint doses stay legible next to heavy ones.
    nonisolated static func compressedAmplitude(_ amplitude: Double) -> Double {
        pow(min(max(amplitude, 0), 1), amplitudeGamma)
    }

    // MARK: - Intensity (mechanistic Bateman PK curve)

    /// Normalized `[0, 1]` effect intensity at `minutes` past the dose. For a
    /// bolus dose, delegates the shape to ``effectShape(at:for:)`` times
    /// ``toleranceGate(at:for:)``. For a dose consumed uniformly over a span
    /// (`consumptionDurationMinutes > 0`), convolves the bolus intensity across
    /// `[0, duration]` — conserving AUC and genuinely blunting the peak when the
    /// span is comparable to or longer than the bolus peak.
    nonisolated static func intensity(at minutes: Double, for s: ActiveSubstanceState) -> Double {
        IntensityCurve(for: s).value(at: minutes)
    }

    /// Number of midpoint slices used to integrate flat-rate consumption across
    /// `duration` minutes. Keeps the Riemann sum crisp across both 5-minute and
    /// multi-hour spans without making per-pixel evaluation heavy.
    nonisolated static func convolutionSteps(for duration: Double) -> Int {
        min(max(Int((duration / 3).rounded(.up)), 12), 32)
    }

    /// One dose's ``intensity(at:for:)`` with everything that does not depend
    /// on the minute (the fitted curve, a zero-order peak, the consumption
    /// slices) worked out once. A caller sampling a state many times builds
    /// one and reads it per sample.
    nonisolated struct IntensityCurve {
        private nonisolated enum Shape {
            /// Zero-order, taken at once: body content over its own peak.
            case zeroOrderBolus(doseMg: Double, kinetics: PKModel.ZeroOrderKinetics, peak: Double)
            /// Zero-order, consumed over a span: the one-dose course over its peak.
            case zeroOrderSpread(course: PKModel.ZeroOrderCourse, peak: Double)
            /// A measured course, consumed over a span.
            case spreadCourse(EffectCourse, steps: Int, step: Double)
            /// The fitted bell, consumed over a span, each slice gated.
            case spreadBell(EffectCurveParams, Gate, steps: Int, step: Double)
            /// A measured course, taken at once.
            case course(EffectCourse)
            /// The fitted bell, taken at once, gated.
            case bell(EffectCurveParams, Gate)
        }

        /// ``toleranceGate(at:peakEnd:total:tachyphylaxis:)``'s fixed arguments.
        private nonisolated struct Gate {
            let peakEnd: Double
            let total: Double
            let tachyphylaxis: Double

            func value(at minutes: Double) -> Double {
                TimelineCurveModel.toleranceGate(at: minutes, peakEnd: peakEnd, total: total, tachyphylaxis: tachyphylaxis)
            }
        }

        /// The zero-order origin the spread course is laid out from.
        private static let origin = Date(timeIntervalSinceReferenceDate: 0)

        private let shape: Shape

        init(for s: ActiveSubstanceState) {
            let duration = s.consumptionDurationMinutes ?? 0
            if let (kinetics, doseMg) = TimelineCurveModel.zeroOrderKinetics(for: s),
               let zeroOrder = Self.zeroOrderShape(doseMg: doseMg, kinetics: kinetics, consumptionDurationMinutes: duration) {
                shape = zeroOrder
            } else if duration > 0 {
                let steps = TimelineCurveModel.convolutionSteps(for: duration)
                let step = duration / Double(steps)
                if let course = s.effectCourse {
                    shape = .spreadCourse(course, steps: steps, step: step)
                } else {
                    let anchors = s.bolusAnchors ?? CurveAnchors(
                        onsetEnd: s.onsetEndMinutes,
                        comeupEnd: s.comeupEndMinutes,
                        peakEnd: s.peakEndMinutes,
                        offsetEnd: s.offsetEndMinutes,
                    )
                    shape = .spreadBell(
                        EffectCurveParams(anchors: anchors, peakSpreadMinutes: s.peakSpreadMinutes),
                        Gate(peakEnd: anchors.peakEnd, total: s.bolusTotalMinutes ?? s.totalMinutes, tachyphylaxis: s.tachyphylaxis),
                        steps: steps, step: step,
                    )
                }
            } else if let course = s.effectCourse {
                shape = .course(course)
            } else {
                shape = .bell(
                    EffectCurveParams(for: s),
                    Gate(peakEnd: s.peakEndMinutes, total: s.totalMinutes, tachyphylaxis: s.tachyphylaxis),
                )
            }
        }

        /// The zero-order shape for one dose, or `nil` for a dose too small
        /// to form a peak (the phase curve stands in).
        private static func zeroOrderShape(
            doseMg: Double, kinetics: PKModel.ZeroOrderKinetics, consumptionDurationMinutes duration: Double,
        ) -> Shape? {
            guard duration > 0 else {
                let peakT = PKModel.zeroOrderPeakMinutes(doseMg: doseMg, kinetics: kinetics)
                guard peakT > 0 else { return nil }
                let peak = PKModel.zeroOrderBodyContent(doseMg: doseMg, at: peakT, kinetics: kinetics)
                guard peak > 0 else { return nil }
                return .zeroOrderBolus(doseMg: doseMg, kinetics: kinetics, peak: peak)
            }
            let peakT = PKModel.ZeroOrderCourse.singleDosePeakMinutes(
                doseMg: doseMg,
                kinetics: kinetics,
                consumptionDurationMinutes: duration,
            )
            guard peakT > 0 else { return nil }
            let course = PKModel.ZeroOrderCourse(
                doses: [.init(timestamp: origin, amountMg: doseMg, endTime: origin.addingTimeInterval(duration * 60))],
                kinetics: kinetics,
            )
            let peak = course.content(at: origin.addingTimeInterval(peakT * 60)).circulatingMg
            guard peak > 0 else { return nil }
            return .zeroOrderSpread(course: course, peak: peak)
        }

        /// Normalized `[0, 1]` effect intensity at `minutes` past the dose.
        func value(at minutes: Double) -> Double {
            guard minutes >= 0 else { return 0 }
            switch shape {
            case let .zeroOrderBolus(doseMg, kinetics, peak):
                return min(1, max(0, PKModel.zeroOrderBodyContent(doseMg: doseMg, at: minutes, kinetics: kinetics) / peak))
            case let .zeroOrderSpread(course, peak):
                let current = course.content(at: Self.origin.addingTimeInterval(minutes * 60)).circulatingMg
                return min(1, max(0, current / peak))
            case let .spreadCourse(course, steps, step):
                var sum = 0.0
                for k in 0 ..< steps {
                    let u = minutes - (Double(k) + 0.5) * step
                    if u > 0 { sum += course.value(at: u) }
                }
                return sum / Double(steps)
            case let .spreadBell(params, gate, steps, step):
                var sum = 0.0
                for k in 0 ..< steps {
                    let u = minutes - (Double(k) + 0.5) * step
                    guard u > 0 else { continue }
                    let shape = params.value(at: u)
                    if shape > 0 {
                        sum += shape * gate.value(at: u)
                    }
                }
                return sum / Double(steps)
            case let .course(course):
                let shape = course.value(at: minutes)
                return shape > 0 ? shape : 0
            case let .bell(params, gate):
                let shape = params.value(at: minutes)
                guard shape > 0 else { return 0 }
                return shape * gate.value(at: minutes)
            }
        }
    }

    /// Zero-order elimination kinetics + the logged dose in **milligrams** for a substance whose
    /// clearing enzyme saturates across its dose range (alcohol). `nil` for every first-order
    /// substance, or when the dose can't be read as a mass — both fall back to the phase bell.
    ///
    /// Which substances those are is a database fact, resolved on the phone and carried on the state
    /// (``ActiveSubstanceState/zeroOrder``), so the widget and Live Activity — which link no GRDB —
    /// reach the same answer as the app.
    nonisolated static func zeroOrderKinetics(for s: ActiveSubstanceState) -> (PKModel.ZeroOrderKinetics, doseMg: Double)? {
        zeroOrderKinetics(s.zeroOrder, amount: s.amount, unit: s.unit)
    }

    /// The kinetics paired with the dose (mg), so the state *builder* can consult the same model the
    /// curve uses before an `ActiveSubstanceState` exists. `nil` for a first-order substance
    /// (`kinetics == nil`) or an unreadable dose.
    nonisolated static func zeroOrderKinetics(_ kinetics: PKModel.ZeroOrderKinetics?, amount: Double, unit: String) -> (PKModel.ZeroOrderKinetics, doseMg: Double)? {
        guard let kinetics, let mg = zeroOrderDoseMilligrams(amount: amount, unit: unit) else { return nil }
        return (kinetics, mg)
    }

    /// Dose-scaled phase boundaries (minutes) for a zero-order substance, derived from its own
    /// kinetics so the phase bar, phase-band coloring, now-line active window, and "{elapsed} in ·
    /// {remaining} left" readout all track the same clock as the curve — which for alcohol *grows
    /// with dose* instead of sitting on a fixed profile. `nil` for first-order substances, unreadable
    /// doses, or a dose too small to form a real peak (all fall back to the fixed `DurationProfile`).
    ///
    /// The curve is an absorption rise to a BAC peak (`zeroOrderPeakMinutes`) followed by a long
    /// linear decline to clearance (`zeroOrderClearMinutes`), so the whole descending limb maps to a
    /// single wide "offset" and there is no afterglow.
    nonisolated static func zeroOrderBoundaries(
        _ kinetics: PKModel.ZeroOrderKinetics?,
        amount: Double,
        unit: String,
        consumptionDurationMinutes duration: Double = 0,
    )
        -> (onsetEnd: Double, comeupEnd: Double, peakEnd: Double, offsetEnd: Double, total: Double)? {
        guard let (kinetics, doseMg) = zeroOrderKinetics(kinetics, amount: amount, unit: unit) else { return nil }
        let peak: Double
        let clear: Double
        if duration > 0 {
            peak = PKModel.ZeroOrderCourse.singleDosePeakMinutes(
                doseMg: doseMg,
                kinetics: kinetics,
                consumptionDurationMinutes: duration,
            )
            guard peak > 0 else { return nil }
            let origin = Date(timeIntervalSinceReferenceDate: 0)
            let course = PKModel.ZeroOrderCourse(
                doses: [.init(timestamp: origin, amountMg: doseMg, endTime: origin.addingTimeInterval(duration * 60))],
                kinetics: kinetics,
            )
            clear = course.circulationEnd.map { $0.timeIntervalSince(origin) / 60 } ?? 0
        } else {
            peak = PKModel.zeroOrderPeakMinutes(doseMg: doseMg, kinetics: kinetics)
            clear = PKModel.zeroOrderClearMinutes(doseMg: doseMg, kinetics: kinetics)
        }
        guard peak > 0, clear > peak else { return nil }
        // A short crest around the BAC peak, clamped so it never crosses into the decline.
        let peakEnd = min(peak * 1.15, (peak + clear) / 2)
        return (onsetEnd: peak * 0.35, comeupEnd: peak * 0.85, peakEnd: peakEnd, offsetEnd: clear, total: clear)
    }

    /// The logged amount in milligrams of ethanol. Mass units convert directly;
    /// colloquial **drink/unit** counts convert at the standard-drink mass so alcohol
    /// logged "2 drinks" still drives the zero-order ceiling model instead of falling
    /// back to the generic phase bell. A volume unit (mL of a *drink*) isn't a mass and
    /// returns `nil` so the caller falls back rather than mistaking mL for mg.
    nonisolated static func zeroOrderDoseMilligrams(amount: Double, unit: String) -> Double? {
        guard amount.isFinite, amount > 0 else { return nil }
        return DoseQuantity(amount, unit: unit, aliases: standardDrinkAliases).milligrams
    }

    /// The spellings of a US standard drink this model reads as ethanol mass.
    private nonisolated static let standardDrinkAliases = ["drink", "drinks", "unit", "units", "standard drink", "standard drinks"]
        .map { UnitAlias(label: $0, amountPerUnit: ByVolumeDosing.usStandardDrinkGrams, unit: "g") }

    /// Subjective effect-strength curve in `[0, 1]`, built directly from the
    /// dose's duration phases rather than a plasma-concentration model. The graph
    /// shows *how strong the effects feel*, not blood level.
    ///
    /// The shape is a **split flat-top generalized Gaussian times a bounded crest
    /// dome** — one smooth arc through the phase anchors instead of pieces joined
    /// at phase boundaries. Per side of the crest instant μ:
    ///
    ///     shape(t) = exp(−½·(|t−μ|/σ)^p) · dome(|t−μ|/S)
    ///
    /// with `(σ, p)` solved in closed form so the curve passes ``footLo`` at the
    /// end of onset, ``crestHi`` at the end of come-up (see
    /// ``effectiveComeupEnd``), ``crestHi`` again at the end of peak, and
    /// ``tailLo`` at the end of offset. The dome sags at most ``domeSag`` far
    /// from the crest, so a long peak reads as a gently domed plateau, and the
    /// product is C¹ everywhere (C² for every non-degenerate profile): monotone
    /// rise, one crest, monotone fall — no false cap or slope break at the
    /// crest's edges. Phase-range spreads, when the state carries them, delay
    /// the full-effect anchor, broaden the dome, and extend the tail landing;
    /// absent spreads degrade exactly to the midpoint fit.
    nonisolated static func effectShape(at minutes: Double, for s: ActiveSubstanceState) -> Double {
        guard minutes >= 0 else { return 0 }
        // Zero-order substances (alcohol) ignore the fixed phase windows: their curve is a dose-scaled
        // linear-decline BAC shape, so duration grows with dose — the defining property the bell can't show.
        if let (kinetics, doseMg) = zeroOrderKinetics(for: s),
           let shape = PKModel.zeroOrderShape(doseMg: doseMg, at: minutes, kinetics: kinetics) {
            return shape
        }
        // An extended-release product a classroom study measured follows that course.
        if let course = s.effectCourse { return course.value(at: minutes) }
        return EffectCurveParams(for: s).value(at: minutes)
    }

    /// All fit parameters for one dose's effect curve — a pure function of the
    /// state, cheap enough to compute per call (one closed-form solve per side).
    nonisolated struct EffectCurveParams {
        let mu: Double
        let sigmaUp: Double, exponentUp: Double, domeScaleUp: Double
        let sigmaDown: Double, exponentDown: Double, domeScaleDown: Double

        /// Height where come-up ends / offset begins.
        static let crestHi = 0.92
        /// Height at the end of onset.
        static let footLo = 0.03
        /// Height at the end of offset (+ half its spread).
        static let tailLo = 0.03
        /// Max crest sag; the dome never drops below `1 − domeSag`.
        static let domeSag = 0.10
        /// The crest instant sits this far into the come-up-end → peak-end window.
        static let peakBias = 0.40
        /// Exponent clamps: the floor keeps every side at least super-Gaussian
        /// (C² across the crest); the fall ceiling stops a short offset window
        /// from fitting a cliff, and the rise ceiling only bounds genuine
        /// sub-minute IV walls.
        static let exponentFloor = 1.6, riseCeiling = 1_000.0, fallCeiling = 6.0

        init(for s: ActiveSubstanceState) {
            let anchors = s.bolusAnchors ?? TimelineCurveModel.curveAnchors(
                onsetEnd: s.onsetEndMinutes, comeupEnd: s.comeupEndMinutes,
                peakEnd: s.peakEndMinutes, offsetEnd: s.offsetEndMinutes,
                comeupSpread: s.comeupSpreadMinutes, offsetSpread: s.offsetSpreadMinutes,
            )
            self.init(anchors: anchors, peakSpreadMinutes: s.peakSpreadMinutes)
        }

        init(anchors: CurveAnchors, peakSpreadMinutes: Double?) {
            let a = anchors.onsetEnd
            let bAnchor = anchors.comeupEnd
            let cAnchor = anchors.peakEnd
            let dAnchor = anchors.offsetEnd
            mu = bAnchor + Self.peakBias * (cAnchor - bAnchor)

            let rUp = max(mu - bAnchor, 1e-3)
            let rDown = max(cAnchor - mu, 1e-3)
            let domeHalf = (peakSpreadMinutes ?? 0) / 2
            domeScaleUp = rUp + domeHalf
            domeScaleDown = rDown + domeHalf

            // The dome's value at a fixed u is a constant, so dividing it out
            // of each anchor target leaves the core alone to solve in closed
            // form — both anchors then hold exactly for the product.
            (sigmaUp, exponentUp) = Self.fit(
                near: rUp, far: mu - a,
                hi: Self.crestHi / Self.dome(rUp / domeScaleUp),
                lo: Self.footLo / Self.dome((mu - a) / domeScaleUp),
                ceiling: Self.riseCeiling, keepFarOnClamp: false,
            )
            (sigmaDown, exponentDown) = Self.fit(
                near: rDown, far: dAnchor - mu,
                hi: Self.crestHi / Self.dome(rDown / domeScaleDown),
                lo: Self.tailLo / Self.dome((dAnchor - mu) / domeScaleDown),
                ceiling: Self.fallCeiling, keepFarOnClamp: true,
            )
        }

        /// Bounded crest sag: 1 at the crest, easing toward `1 − domeSag` far
        /// away — with zero slope at the crest, so the two sides meet C¹.
        static func dome(_ u: Double) -> Double {
            1 - domeSag * (1 - exp(-0.5 * u * u))
        }

        /// Two-anchor closed-form solve for `(σ, p)`. Both anchors hold exactly
        /// while `p` lands inside its clamp; a clamped `p` honors one anchor,
        /// chosen by `keepFarOnClamp` — the fall keeps "effects ended" where the
        /// data put it, the rise keeps full-effect-at-come-up-end.
        static func fit(
            near: Double, far: Double, hi: Double, lo: Double,
            ceiling: Double, keepFarOnClamp: Bool,
        ) -> (Double, Double) {
            let rNear = max(near, 1e-3)
            let rFar = max(far, rNear * 1.005)
            let hNear = -2 * log(min(hi, 0.995))
            let hFar = -2 * log(min(max(lo, 1e-6), 0.9))
            let exact = log(hFar / hNear) / log(rFar / rNear)
            let p = min(max(exact, exponentFloor), ceiling)
            let sigma = (p != exact && keepFarOnClamp)
                ? rFar / pow(hFar, 1 / p)
                : rNear / pow(hNear, 1 / p)
            return (sigma, p)
        }

        func value(at minutes: Double) -> Double {
            let fromCrest = minutes - mu
            let z, u, p: Double
            if fromCrest < 0 {
                z = -fromCrest / sigmaUp
                u = -fromCrest / domeScaleUp
                p = exponentUp
            } else {
                z = fromCrest / sigmaDown
                u = fromCrest / domeScaleDown
                p = exponentDown
            }
            let core = z > 0 ? exp(-0.5 * pow(z, p)) : 1
            return core * Self.dome(u)
        }
    }

    /// The four instants a dose's effect curve is fitted through, in minutes
    /// after the dose: where the onset ends (the foot), where full effect is
    /// reached, where the plateau ends, and where the tail lands.
    nonisolated struct CurveAnchors: Equatable, Hashable, Codable, Sendable {
        let onsetEnd: Double
        let comeupEnd: Double
        let peakEnd: Double
        let offsetEnd: Double

        private enum CodingKeys: String, CodingKey {
            case onsetEnd = "a"
            case comeupEnd = "b"
            case peakEnd = "c"
            case offsetEnd = "d"
        }
    }

    /// Phase boundaries of a phase-bell curve convolved uniformly over
    /// `consumptionDurationMinutes`, measured at the curve's own `footLo`,
    /// `crestHi`, and `tailLo` fractions of its peak — matching
    /// ``EffectCourse/phaseBoundaries``.
    nonisolated static func convolvedBellBoundaries(
        bolus: CurveAnchors,
        bolusTotal: Double,
        peakSpreadMinutes: Double?,
        tachyphylaxis: Double,
        consumptionDurationMinutes duration: Double,
    ) -> CurveAnchors {
        let params = EffectCurveParams(anchors: bolus, peakSpreadMinutes: peakSpreadMinutes)
        let bolusEnd = max(bolus.offsetEnd, params.mu + params.sigmaDown * pow(-2 * log(0.015), 1 / params.exponentDown))
        let horizon = min(max(bolusEnd + duration, 1), maxDisplayMinutes)
        let steps = convolutionSteps(for: duration)
        let step = duration / Double(steps)
        return sampleConvolvedBoundaries(horizon: horizon) { t in
            var sum = 0.0
            for k in 0 ..< steps {
                let u = t - (Double(k) + 0.5) * step
                guard u > 0 else { continue }
                let shape = params.value(at: u)
                if shape > 0 {
                    sum += shape * toleranceGate(at: u, peakEnd: bolus.peakEnd, total: bolusTotal, tachyphylaxis: tachyphylaxis)
                }
            }
            return sum / Double(steps)
        }
    }

    /// Phase boundaries of a measured ``EffectCourse`` convolved uniformly over
    /// `consumptionDurationMinutes`.
    nonisolated static func convolvedCourseBoundaries(
        course: EffectCourse,
        consumptionDurationMinutes duration: Double,
    ) -> CurveAnchors {
        let horizon = min(max(course.fallMinutes(toFraction: 0.015) + duration, 1), maxDisplayMinutes)
        let steps = convolutionSteps(for: duration)
        let step = duration / Double(steps)
        return sampleConvolvedBoundaries(horizon: horizon) { t in
            var sum = 0.0
            for k in 0 ..< steps {
                let u = t - (Double(k) + 0.5) * step
                if u > 0 { sum += course.value(at: u) }
            }
            return sum / Double(steps)
        }
    }

    /// Reads the `footLo` / `crestHi` / `tailLo` crossings off a sampled
    /// convolved curve normalized to its own peak.
    private nonisolated static func sampleConvolvedBoundaries(
        horizon: Double,
        evaluate: (Double) -> Double,
    ) -> CurveAnchors {
        let sampleCount = 240
        var values = [Double](repeating: 0, count: sampleCount + 1)
        var peak = 0.0
        var peakIndex = 0
        for i in 0 ... sampleCount {
            let t = Double(i) / Double(sampleCount) * horizon
            let v = evaluate(t)
            values[i] = v
            if v > peak { peak = v; peakIndex = i }
        }
        guard peak > 0 else {
            return CurveAnchors(onsetEnd: 0, comeupEnd: 1, peakEnd: 2, offsetEnd: max(horizon, 3))
        }
        let step = horizon / Double(sampleCount)
        func firstCrossing(_ threshold: Double) -> Double {
            let target = peak * threshold
            for i in 1 ... sampleCount where values[i] >= target {
                let a = values[i - 1], b = values[i]
                let f = b > a ? (target - a) / (b - a) : 1
                return (Double(i - 1) + min(max(f, 0), 1)) * step
            }
            return Double(peakIndex) * step
        }
        func lastCrossing(_ threshold: Double) -> Double {
            let target = peak * threshold
            for i in stride(from: sampleCount - 1, through: 0, by: -1) where values[i] >= target {
                let a = values[i], b = values[i + 1]
                let f = a > b ? (a - target) / (a - b) : 0
                return (Double(i) + min(max(f, 0), 1)) * step
            }
            return Double(peakIndex) * step
        }
        let onsetEnd = firstCrossing(EffectCurveParams.footLo)
        let comeupEnd = max(firstCrossing(EffectCurveParams.crestHi), onsetEnd + 0.1)
        let peakEnd = max(lastCrossing(EffectCurveParams.crestHi), comeupEnd + 0.1)
        let offsetEnd = max(lastCrossing(EffectCurveParams.tailLo), peakEnd + 1)
        return CurveAnchors(onsetEnd: onsetEnd, comeupEnd: comeupEnd, peakEnd: peakEnd, offsetEnd: offsetEnd)
    }

    /// The curve's anchors from a profile's phase boundaries and range widths.
    ///
    /// ``ActiveSubstanceState`` stores these, never the raw boundaries, so the
    /// phase word, the milestone marks, the Live Activity countdown and
    /// "effects end" read the instants the curve is drawn through. A come-up
    /// the data leaves out is synthesized here (``effectiveComeupEnd``), and a
    /// phase's spread moves the anchor it bounds:
    ///
    /// - come-up spread delays the full-effect anchor;
    /// - offset spread extends the tail landing;
    /// - peak spread broadens the crest dome instead of moving the plateau's
    ///   end — moving it right compresses the descent into a cliff — so it
    ///   stays on the state for ``EffectCurveParams``;
    /// - onset spread is unused: anchoring the foot at the onset range's early
    ///   bound drew 10–30 % effect through the onset window.
    ///
    /// A synthesized come-up drops the come-up spread, which described a phase
    /// the model replaced. That makes the function idempotent: anchors fed back
    /// in with no spreads come out unchanged, so a state can be rebuilt or
    /// decoded any number of times.
    nonisolated static func curveAnchors(
        onsetEnd: Double, comeupEnd: Double, peakEnd: Double, offsetEnd: Double,
        comeupSpread: Double?, offsetSpread: Double?,
    ) -> CurveAnchors {
        let a = onsetEnd
        let c = max(peakEnd, a + 2)
        let d = max(offsetEnd, c + 1)
        let synthesizes = comeupEnd - a <= 1
        let b = effectiveComeupEnd(onsetEnd: a, comeupEnd: comeupEnd, peakEnd: c)
        let bAnchor = b + (synthesizes ? 0 : (comeupSpread ?? 0) / 2)
        let cAnchor = max(c, bAnchor + 1e-3)
        let dAnchor = max(d + (offsetSpread ?? 0) / 2, cAnchor + 1)
        return CurveAnchors(onsetEnd: a, comeupEnd: bAnchor, peakEnd: cAnchor, offsetEnd: dAnchor)
    }

    /// The come-up boundary the rising shoulder is fit to — synthesizing a
    /// plausible climb when the source data carries **no come-up phase**.
    ///
    /// Many profiles list only onset → peak (kratom oral: onset, peak, offset,
    /// no come-up), so the come-up end collapses onto `onsetEnd`. When the
    /// explicit window is essentially empty we instead borrow a come-up from the
    /// dose's own timing: 60 % of the onset, floored at ``comeupFloorMinutes``,
    /// capped at half the onset→peak gap so a flat peak still remains. Never
    /// floor this at a bare `onsetEnd + 1`: a 1-minute window makes the curve
    /// shoot up as a near-vertical wall, wrong for an absorbed (oral) dose.
    /// Because it scales off `onsetEnd`, a 30-min oral onset yields a broad
    /// ~30-min climb while a 2-min insufflated onset stays quick — route falls
    /// out of the data. A genuine come-up in the data is kept exactly as given.
    ///
    /// The floor is itself capped by the onset — `min(comeupFloorMinutes,
    /// onsetEnd)`. Never use a flat floor like `onsetEnd * 0.6`: that gives
    /// every route at least an 8-minute climb, drawing an insufflated or IV dose
    /// with a 2-minute onset an absorption shoulder it does not have. This keeps
    /// the slow climb for anything genuinely absorbed while letting a fast route
    /// stay as fast as its data.
    nonisolated static func effectiveComeupEnd(onsetEnd: Double, comeupEnd: Double, peakEnd: Double) -> Double {
        let explicit = comeupEnd - onsetEnd
        let gap = peakEnd - onsetEnd
        let floor = min(Self.comeupFloorMinutes, max(onsetEnd, 0))
        let window = explicit > 1
            ? explicit
            : min(max(onsetEnd * 0.6, floor), gap * 0.5)
        return onsetEnd + max(window, 1e-3)
    }

    /// Longest come-up the model will synthesize when the data lists none — and
    /// only for a dose whose onset is at least this long. See
    /// ``effectiveComeupEnd(onsetEnd:comeupEnd:peakEnd:)``.
    nonisolated static let comeupFloorMinutes: Double = 8

    /// Acute-tolerance (tachyphylaxis) multiplier on the descending limb. For
    /// `s.tachyphylaxis == 0` it's identity, so non-tolerant compounds keep the
    /// pure Bateman offset. For releasers (stimulants, empathogens) the felt
    /// effect crashes faster than plasma: across the offset window
    /// `[peakEnd, total]` we fade the curve by up to `tachyphylaxis` via a
    /// smoothstep, so it lands at baseline by `totalMinutes` instead of trailing
    /// off on the slow elimination tail. Onset and peak are untouched.
    ///
    /// A measured course (``ActiveSubstanceState/effectCourse``) already carries
    /// the tolerance that developed while it was measured, so it passes ungated.
    nonisolated static func toleranceGate(at minutes: Double, for s: ActiveSubstanceState) -> Double {
        guard s.effectCourse == nil else { return 1 }
        return toleranceGate(at: minutes, peakEnd: s.peakEndMinutes, total: s.totalMinutes, tachyphylaxis: s.tachyphylaxis)
    }

    nonisolated static func toleranceGate(at minutes: Double, peakEnd: Double, total: Double, tachyphylaxis kappa: Double) -> Double {
        guard kappa > 0 else { return 1 }
        let end = max(total, peakEnd + 1)
        guard minutes > peakEnd else { return 1 }
        let x = min(1, (minutes - peakEnd) / (end - peakEnd))
        let smooth = x * x * (3 - 2 * x)
        return max(0, 1 - kappa * smooth)
    }

    /// Minutes after the dose at which the curve has returned to baseline — the
    /// point past which nothing remains to draw. The phase curve eases to zero by
    /// the end of the offset, so the draw end is simply that point: no long
    /// elimination tail to chase, and no flat near-zero skirt stretching the axis
    /// (an explicit `total` or an afterglow phase can sit beyond it). Capped at
    /// the display window.
    nonisolated static func curveExtent(for s: ActiveSubstanceState) -> Double {
        let consumption = s.consumptionDurationMinutes ?? 0
        // Zero-order substances clear in a dose-scaled time (≈ F·Dose/Vmax), not at a fixed offset.
        if let (kinetics, doseMg) = zeroOrderKinetics(for: s) {
            if consumption > 0 {
                let origin = Date(timeIntervalSinceReferenceDate: 0)
                let course = PKModel.ZeroOrderCourse(
                    doses: [.init(timestamp: origin, amountMg: doseMg, endTime: origin.addingTimeInterval(consumption * 60))],
                    kinetics: kinetics,
                )
                if let clear = course.circulationEnd.map({ $0.timeIntervalSince(origin) / 60 }), clear > 0 {
                    return min(max(clear * 1.04, 1), Self.maxDisplayMinutes)
                }
            } else {
                let clear = PKModel.zeroOrderClearMinutes(doseMg: doseMg, kinetics: kinetics)
                if clear > 0 { return min(max(clear * 1.04, 1), Self.maxDisplayMinutes) }
            }
        }
        if let course = s.effectCourse {
            return min(max(course.fallMinutes(toFraction: 0.015) + consumption, 1), Self.maxDisplayMinutes)
        }
        // The falling limb crosses a threshold θ at μ + σ↓·(−2·ln θ)^(1/q); at
        // 1.5% the curve has just left the tail anchor (3% at offsetEnd) and
        // lands on the axis instead of being clipped. The dome is ignored — it
        // only lowers the value, so this errs long.
        let params = EffectCurveParams(for: s)
        let end = params.mu + params.sigmaDown * pow(-2 * log(0.015), 1 / params.exponentDown) + consumption
        return min(max(end, 1), Self.maxDisplayMinutes)
    }

    /// Minutes after the dose past which this curve is no longer *visible* beside
    /// a curve of magnitude `peerMagnitude` — as opposed to ``curveExtent``, which
    /// asks only when the curve reaches its own baseline.
    ///
    /// The two differ by a lot. `curveExtent` is amplitude-blind: it ends each
    /// curve at ~1–2 % of *its own* peak. A small or heavily-tolerant dose beside
    /// a tall one is drawn against the tall one's scale, so its last hours sit far
    /// below one device pixel while still sizing the axis, and a long-acting
    /// background dose can hold the window open for hours with nothing on it.
    ///
    /// Solved in closed form rather than by sampling: the falling limb's core is
    /// `exp(-½·z^q)` with `z = (t − μ) / σ↓`, so the moment it crosses a
    /// threshold is `μ + σ↓·(−2·ln θ)^(1/q)`. That keeps this cheap enough to
    /// call from a view body — no 240-step scan, no Newton solve — and it never
    /// returns more than ``curveExtent``, so the window can only shrink. The
    /// tolerance gate and the crest dome are deliberately ignored: both only
    /// pull the value down, so skipping them errs toward keeping pixels that
    /// might be visible.
    nonisolated static func visibleExtent(
        for s: ActiveSubstanceState,
        peerMagnitude: Double,
        threshold: Double = 0.02,
    ) -> Double {
        let full = curveExtent(for: s)
        // Zero-order (alcohol) isn't a generalized-Gaussian tail — leave its extent alone.
        if zeroOrderKinetics(for: s) != nil { return full }
        let magnitude = max(s.doseMagnitude, 0)
        let peer = max(peerMagnitude, magnitude)
        guard magnitude > 0, peer > 0, threshold > 0 else { return full }

        // The shape value at which this dose stops registering against `peer`.
        return fallMinutes(for: s, toFraction: threshold * peer / magnitude)
    }

    /// Minutes after the dose at which the falling limb drops to `fraction` of
    /// its own crest, never past ``curveExtent``. A `fraction` of 1 or more
    /// returns the crest instant: the dose never rises above it. Zero-order
    /// substances (alcohol) return ``curveExtent``. Closed form, like
    /// ``visibleExtent(for:peerMagnitude:threshold:)``, which it backs.
    nonisolated static func fallMinutes(for s: ActiveSubstanceState, toFraction fraction: Double) -> Double {
        let full = curveExtent(for: s)
        if zeroOrderKinetics(for: s) != nil { return full }
        guard fraction > 0 else { return full }
        let consumption = s.consumptionDurationMinutes ?? 0
        if let course = s.effectCourse {
            guard fraction < 1 else { return min(max(course.peakMinutes + consumption, 1), full) }
            return min(max(course.fallMinutes(toFraction: fraction) + consumption, 1), full)
        }
        let params = EffectCurveParams(for: s)
        guard fraction < 1 else { return min(max(params.mu + consumption, 1), full) }
        let t = params.mu + params.sigmaDown * pow(-2 * log(fraction), 1 / params.exponentDown) + consumption
        return min(max(t, 1), full)
    }

    // MARK: - Stacked Merge

    /// Groups substance states by lowercased substance name, preserving original order.
    nonisolated static func stackedGroups(of substances: [ActiveSubstanceState]) -> [[ActiveSubstanceState]] {
        // Group by (substance, route) so that e.g. insufflated heroin and smoked
        // heroin draw as separate curves even when "Combine Repeated Entries" is on.
        // Shape-only (unknown/level) doses stay in their own group so they draw
        // dotted at neutral height without altering a measured dose's solid curve.
        var order: [String] = []
        var buckets: [String: [ActiveSubstanceState]] = [:]
        for s in substances {
            let key = if zeroOrderKinetics(for: s) != nil {
                "\(s.canonicalName.lowercased())|zero-order"
            } else if s.isShapeOnly {
                "\(s.substanceName.lowercased())|\(s.route.lowercased())|shape-only"
            } else {
                "\(s.substanceName.lowercased())|\(s.route.lowercased())"
            }
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = [s]
            } else {
                buckets[key]?.append(s)
            }
        }
        return order.compactMap { buckets[$0] }
    }

    /// Combined intensity of a group at a given global time (minutes since
    /// `earliestDose`) — linear dose superposition passed through one saturating
    /// Hill link. Shape-only (unknown/level) groups take the upper envelope so
    /// overlapping unmeasured doses stay at neutral height instead of claiming
    /// additive intensity.
    nonisolated static func stackedIntensity(atGlobalMinutes global: Double, group: [ActiveSubstanceState], earliestDose: Date) -> Double {
        stackedIntensity(atGlobalMinutes: global, group: group, course: zeroOrderCourse(for: group), earliestDose: earliestDose)
    }

    /// ``stackedIntensity(atGlobalMinutes:group:earliestDose:)`` with the
    /// group's ``zeroOrderCourse(for:)``, and each dose's ``IntensityCurve`` in
    /// group order, resolved by the caller once for every sample it takes of
    /// the group.
    nonisolated static func stackedIntensity(
        atGlobalMinutes global: Double,
        group: [ActiveSubstanceState],
        course: PKModel.ZeroOrderCourse?,
        curves: [IntensityCurve]? = nil,
        earliestDose: Date,
    ) -> Double {
        if let course {
            let doseMg = course.doses.reduce(0) { $0 + $1.amountMg }
            let magnitude = group.reduce(0) { $0 + $1.doseMagnitude }
            let content = course.content(at: earliestDose.addingTimeInterval(global * 60)).circulatingMg
            return Self.hill(content * magnitude / doseMg)
        }
        let curves = curves?.count == group.count ? curves : nil
        func intensity(of index: Int, at local: Double) -> Double {
            curves?[index].value(at: local) ?? Self.intensity(at: local, for: group[index])
        }
        if group.allSatisfy(\.isShapeOnly) {
            var peak = 0.0
            for (index, dose) in group.enumerated() {
                let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
                let local = global - offset
                guard local >= 0 else { continue }
                peak = max(peak, dose.doseMagnitude * intensity(of: index, at: local))
            }
            return Self.hill(peak)
        }
        // Linear dose superposition, then ONE saturating Hill link. Each dose
        // contributes `magnitude × bell`; summing the *unclamped* magnitudes
        // means a genuine 4× stack reaches 4× the input, and a single combined
        // dose of the same total lands identically — `4×20 mg ≡ 1×80 mg` falls
        // out for free. Hill then saturates the sum so overlapping crests flatten
        // (no dome) while doses spaced wider than their bells stay distinct humps.
        var sum = 0.0
        for (index, dose) in group.enumerated() {
            let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
            let local = global - offset
            guard local >= 0 else { continue }
            sum += dose.doseMagnitude * intensity(of: index, at: local)
        }
        return Self.hill(sum)
    }

    /// Half-saturation point of the effect link, in dose-magnitude units: a dose
    /// at `amount = hillEC50 × heavy_threshold` sits at half the saturated
    /// height. Pinned *above* a typical single dose so single doses live in
    /// Hill's near-linear region — their come-up stays uncompressed — while
    /// stacks push into saturation and flatten. Tuned with the offline curve
    /// tools (a scorer verifies the `4×20 ≡ 1×80` superposition invariant).
    nonisolated static let hillEC50: Double = 0.78
    /// Hill exponent — saturation sharpness and stacking dynamic range. `1.4`
    /// gives the flattest overlap crest while still separating 2- from 4-dose
    /// stacks; raising it pushes stacks harder toward the ceiling.
    nonisolated static let hillExponent: Double = 1.4

    /// Saturating dose→height link `Cʰ / (EC50ʰ + Cʰ)` (Emax = 1). Applied once
    /// to the superposed dose magnitude, so a single dose and a stack of the
    /// same total render identically and overlapping crests saturate flat.
    nonisolated static func hill(_ magnitude: Double) -> Double {
        guard magnitude > 0 else { return 0 }
        let m = pow(magnitude, hillExponent)
        return m / (pow(hillEC50, hillExponent) + m)
    }

    /// Samples across a stacked group's range when its curve is drawn and
    /// when its peak is found.
    nonisolated static let stackedCurveSteps = 200

    /// The factor a stacked group's sampled curve is scaled by: its peak
    /// compressed the way a lone curve's is (``compressedAmplitude(_:)``), so a
    /// light group lifts off the axis without changing shape.
    nonisolated static func stackedAmplitudeFactor(_ group: [ActiveSubstanceState], earliestDose: Date, yNorm: Double) -> Double {
        stackedAmplitudeFactor(group, course: zeroOrderCourse(for: group), earliestDose: earliestDose, yNorm: yNorm)
    }

    /// ``stackedAmplitudeFactor(_:earliestDose:yNorm:)`` with the group's
    /// ``zeroOrderCourse(for:)``, and its doses' curves, resolved by the caller.
    nonisolated static func stackedAmplitudeFactor(
        _ group: [ActiveSubstanceState],
        course: PKModel.ZeroOrderCourse?,
        curves: [IntensityCurve]? = nil,
        earliestDose: Date,
        yNorm: Double,
    ) -> Double {
        let (start, end) = stackedGroupRange(group, course: course, earliestDose: earliestDose)
        let span = end - start
        guard span > 0 else { return 1 }
        var peak = 0.0
        for i in 0 ... stackedCurveSteps {
            let t = start + Double(i) / Double(stackedCurveSteps) * span
            peak = max(peak, stackedIntensity(atGlobalMinutes: t, group: group, course: course, curves: curves, earliestDose: earliestDose) * yNorm)
        }
        return peak > 0 ? compressedAmplitude(peak) / peak : 1
    }

    nonisolated static func stackedGroupRange(_ group: [ActiveSubstanceState], earliestDose: Date) -> (start: Double, end: Double) {
        stackedGroupRange(group, course: zeroOrderCourse(for: group), earliestDose: earliestDose)
    }

    /// ``stackedGroupRange(_:earliestDose:)`` with the group's
    /// ``zeroOrderCourse(for:)`` resolved by the caller.
    nonisolated static func stackedGroupRange(
        _ group: [ActiveSubstanceState], course: PKModel.ZeroOrderCourse?, earliestDose: Date,
    ) -> (start: Double, end: Double) {
        if let course, let first = course.doses.first,
           let end = course.circulationEnd {
            return (first.timestamp.timeIntervalSince(earliestDose) / 60, end.timeIntervalSince(earliestDose) / 60)
        }
        var start = Double.greatestFiniteMagnitude
        var end = 0.0
        for dose in group {
            let offset = dose.doseTimestamp.timeIntervalSince(earliestDose) / 60
            start = min(start, offset)
            end = max(end, offset + Self.curveExtent(for: dose))
        }
        return (start, end)
    }

    /// The logged amounts share clearance even when their titles or routes differ.
    nonisolated static func zeroOrderCourse(for group: [ActiveSubstanceState]) -> PKModel.ZeroOrderCourse? {
        guard let first = group.first, let (kinetics, _) = zeroOrderKinetics(for: first),
              group.allSatisfy({ $0.canonicalName.lowercased() == first.canonicalName.lowercased() && zeroOrderKinetics(for: $0) != nil })
        else { return nil }
        let doses = group.compactMap { state -> PKModel.ZeroOrderCourse.Dose? in
            guard let (_, mg) = zeroOrderKinetics(for: state) else { return nil }
            let end = state.consumptionDurationMinutes.map { state.doseTimestamp.addingTimeInterval($0 * 60) }
            return PKModel.ZeroOrderCourse.Dose(timestamp: state.doseTimestamp, amountMg: mg, endTime: end)
        }
        return PKModel.ZeroOrderCourse(doses: doses, kinetics: kinetics)
    }

    nonisolated static func zeroOrderDisplayCurve(for group: [ActiveSubstanceState], weights: [Double]) -> ZeroOrderDisplayCurve? {
        // Asked per curve sample: a group with no zero-order dose answers before anything is copied.
        guard group.count == weights.count, let first = group.first, zeroOrderKinetics(for: first) != nil else { return nil }
        let sorted = zip(group, weights).sorted { $0.0.doseTimestamp < $1.0.doseTimestamp }
        guard let course = zeroOrderCourse(for: sorted.map(\.0)) else { return nil }
        return ZeroOrderDisplayCurve(course: course, weights: sorted.map(\.1))
    }

    // MARK: - Lane Layout

    /// One lane per distinct substance, in first-dose order, carrying every dose
    /// of that substance so redoses share a lane.
    nonisolated static func laneGroups(of substances: [ActiveSubstanceState]) -> [LaneGroup] {
        var order: [String] = []
        var doses: [String: [ActiveSubstanceState]] = [:]
        var colorOf: [String: P3Color] = [:]
        for s in substances {
            let key = s.substanceName.lowercased()
            if doses[key] == nil {
                order.append(key)
                colorOf[key] = s.tint
            }
            doses[key, default: []].append(s)
        }
        return order.map { key in
            LaneGroup(name: doses[key]!.first!.substanceName, tint: colorOf[key]!, doses: doses[key]!)
        }
    }

    /// Distinct marker substances with no curve lane, in first-dose order — each
    /// becomes its own labeled lane so a logged dose never floats unattached.
    nonisolated static func markerOnlyLanes(excluding curveLanes: [LaneGroup], markers: [DoseMarker]) -> [MarkerLane] {
        let curveNames = Set(curveLanes.map { $0.name.lowercased() })
        var order: [String] = []
        var byKey: [String: [DoseMarker]] = [:]
        var meta: [String: (name: String, tint: P3Color)] = [:]
        for marker in markers {
            let key = marker.substanceName.lowercased()
            guard !curveNames.contains(key) else { continue }
            if byKey[key] == nil {
                order.append(key)
                meta[key] = (marker.substanceName, marker.tint)
            }
            byKey[key, default: []].append(marker)
        }
        return order.map { MarkerLane(name: meta[$0]!.name, tint: meta[$0]!.tint, markers: byKey[$0]!) }
    }
}
