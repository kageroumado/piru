import Foundation

/// Whether an interaction is relevant at the doses and times logged: how far two doses' effect
/// curves overlap, how present each dose is, and when a heavy alcohol + benzodiazepine pairing
/// escalates. Warn surfaces suppress a pair this grades confidently irrelevant.
enum InteractionRelevanceGate {
    /// Effect-overlap peak below which two doses are treated as not concurrent.
    private static let overlapSuppressThreshold = 0.05

    /// Dose magnitude (`amount / heavy`) at or below which a participant is
    /// treated as confidently sub-threshold — its presence in the pair is
    /// negligible, so the *interaction* (not the drug itself) is irrelevant.
    ///
    /// This equals ``ActiveSubstanceState/minimumIntensity``, the floor
    /// `computeDoseMagnitude` clamps to: a substance *with* dose-range data
    /// whose magnitude bottoms out here is ≤5 % of a heavy dose. Substances
    /// with no dose data resolve to ``ActiveSubstanceState/unknownIntensity``
    /// (0.60) instead, so they are never mistaken for trivial: suppression
    /// needs good data.
    private static let trivialMagnitude = ActiveSubstanceState.minimumIntensity

    /// Magnitude window over which dose presence ramps `0 → 1` (smoothstep). At
    /// or above ``presenceFull`` a dose counts fully; below ``presenceLow`` it
    /// barely registers.
    private static let presenceLow = 0.04
    private static let presenceFull = 0.25

    /// Dose-magnitude thresholds for escalating `alcohol + benzodiazepine`
    /// from its base `.unsafe` (sedation/blackout) tier to `.dangerous`
    /// (respiratory depression / aspiration risk) when concurrent doses are
    /// heavy or stacked (e.g. ≥30 g ethanol or ≥1.5 mg alprazolam with a
    /// non-trivial partner dose).
    private static let heavySingleMagnitude = 0.70
    private static let meaningfulPartnerMagnitude = 0.25
    private static let heavyCombinedMagnitude = 1.15
    private static let escalationMinOverlap = 0.25

    /// One dose's subjective-effect track on the wall clock: when it was taken
    /// and the state whose ``TimelineCurveModel/effectShape(at:for:)`` gives its
    /// strength over time.
    struct EffectTrack {
        let state: ActiveSubstanceState
        let start: Date
        /// `false` when the amount is unknown (a prospective / name-only dose),
        /// so dose presence is treated as neutral rather than confident.
        let amountKnown: Bool

        var magnitude: Double {
            state.doseMagnitude
        }
        /// Magnitude used for escalation: falls back to `unknownIntensity` when
        /// the amount was not entered so a name-only dose neither mimics a
        /// trivial dose nor looks heavy on its own.
        var effectiveMagnitude: Double {
            amountKnown ? magnitude : ActiveSubstanceState.unknownIntensity
        }
        var effectEndMinutes: Double {
            max(state.offsetEndMinutes, state.totalMinutes)
        }
    }

    struct GateResult {
        let overlapFactor: Double
        let doseFactor: Double
        let suppress: Bool
    }

    /// Grade a single pair: its temporal overlap, combined dose presence, and
    /// whether good data makes it confidently irrelevant (and so suppressible
    /// on a warn surface). `persistent` rules skip both the effect-overlap and
    /// dose suppression — they fire whenever co-present in the long window.
    /// `concurrent` is true for doses staged together in one batch, which are
    /// co-administered by construction and skip temporal-overlap suppression.
    static func gatePair(
        prospective: EffectTrack?,
        active: EffectTrack?,
        persistent: Bool,
        concurrent: Bool = false,
    ) -> GateResult {
        let presenceProspective = prospective.map { $0.amountKnown ? presence($0.magnitude) : 1.0 } ?? 1.0
        let presenceActive = active.map { $0.amountKnown ? presence($0.magnitude) : 1.0 } ?? 1.0
        let doseFactor = presenceProspective * presenceActive

        func confidentlyTrivial(_ track: EffectTrack?) -> Bool {
            guard let track, track.amountKnown else { return false }
            return track.magnitude <= trivialMagnitude
        }
        let doseConfidentLow = !persistent && (confidentlyTrivial(active) || confidentlyTrivial(prospective))

        var overlapFactor = 1.0
        var overlapConfidentLow = false
        if !persistent, !concurrent, let p = prospective, let a = active {
            overlapFactor = effectOverlap(p, a)
            overlapConfidentLow = overlapFactor < overlapSuppressThreshold
        }

        return GateResult(
            overlapFactor: overlapFactor,
            doseFactor: doseFactor,
            suppress: overlapConfidentLow || doseConfidentLow,
        )
    }

    /// For multiple logged doses of a zero-order substance (alcohol), given as
    /// `tracked`, combine them along linear ADH clearance into one track of the remaining mass at
    /// `evalTime` so both temporal overlap and escalation reflect the real
    /// stacked clearance window rather than a single drink's solo curve.
    static func stackedZeroOrderTrack(
        _ tracked: [(entry: DoseEntry, track: EffectTrack)],
        at evalTime: Date,
    ) -> EffectTrack? {
        let matching = tracked.filter(\.track.amountKnown)
        guard matching.count > 1,
              let zeroOrder = matching.first?.track.state.zeroOrder,
              zeroOrder.vmaxMgPerMin > 0
        else { return nil }

        let chronological = matching
            .filter { $0.entry.timestamp <= evalTime }
            .sorted { $0.entry.timestamp < $1.entry.timestamp }
        var remainingMg = 0.0
        var lastTime: Date?
        for item in chronological {
            guard let doseMg = item.entry.quantity?.milligrams, doseMg > 0 else { continue }
            if let prev = lastTime {
                let dtMin = max(0, item.entry.timestamp.timeIntervalSince(prev) / 60)
                remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtMin)
            }
            remainingMg += doseMg
            lastTime = item.entry.timestamp
        }
        guard let lastTime else { return nil }
        let dtEnd = max(0, evalTime.timeIntervalSince(lastTime) / 60)
        remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtEnd)
        guard remainingMg > 0 else { return nil }

        let representative = chronological.last!.entry
        let combined = DoseEntry(
            substance: representative.substance,
            amount: remainingMg / 1_000,
            unit: "g",
            route: representative.route,
            timestamp: evalTime,
        )
        guard let state = ActiveSubstanceState.from(entry: combined, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: evalTime, amountKnown: true)
    }

    /// Peak of the product of two doses' effect curves over the window where
    /// they could co-occur. `0` when the curves never overlap in wall-clock
    /// time (a morning dose long faded by an evening one).
    private static func effectOverlap(_ a: EffectTrack, _ b: EffectTrack) -> Double {
        let laterStart = max(a.start, b.start)
        let endA = a.start.addingTimeInterval(a.effectEndMinutes * 60)
        let endB = b.start.addingTimeInterval(b.effectEndMinutes * 60)
        let windowEnd = min(endA, endB)
        guard windowEnd > laterStart else { return 0 }

        let steps = 64
        let span = windowEnd.timeIntervalSince(laterStart)
        var peak = 0.0
        for i in 0 ... steps {
            let t = laterStart.addingTimeInterval(span * Double(i) / Double(steps))
            let shapeA = TimelineCurveModel.effectShape(at: t.timeIntervalSince(a.start) / 60, for: a.state)
            let shapeB = TimelineCurveModel.effectShape(at: t.timeIntervalSince(b.start) / 60, for: b.state)
            peak = max(peak, shapeA * shapeB)
        }
        return peak
    }

    /// Dose-presence weight in `[0, 1]`: ≈1 at a meaningful dose, →0 for a
    /// clearly sub-threshold one. Smoothstep over `[presenceLow, presenceFull]`.
    private static func presence(_ magnitude: Double) -> Double {
        let t = min(1, max(0, (magnitude - presenceLow) / (presenceFull - presenceLow)))
        return t * t * (3 - 2 * t)
    }

    /// Escalate `alcohol + benzodiazepine` from `.unsafe` to `.dangerous` when
    /// overlapping doses reach strong/heavy or stacked levels. Requires at least
    /// one known dose so two unknown/name-only entries stay at base `.unsafe`.
    static func doseEscalatedRule(
        _ rule: InteractionRule,
        prospectiveMag: Double?,
        prospectiveKnown: Bool,
        activeMag: Double?,
        activeKnown: Bool,
        overlapFactor: Double,
    ) -> (severity: InteractionSeverity, description: String) {
        guard rule.key == InteractionRuleCopy.key(.alcohol, .benzodiazepine),
              prospectiveKnown || activeKnown,
              overlapFactor >= escalationMinOverlap,
              let magA = prospectiveMag,
              let magB = activeMag
        else {
            return (rule.severity, rule.description)
        }
        let highSingle = max(magA, magB) >= heavySingleMagnitude && min(magA, magB) >= meaningfulPartnerMagnitude
        let highCombined = (magA + magB) >= heavyCombinedMagnitude && min(magA, magB) >= meaningfulPartnerMagnitude
        if highSingle || highCombined {
            return (.dangerous, String(localized: InteractionRuleCopy.heavyBenzoAlcoholNote))
        }
        return (rule.severity, rule.description)
    }

    /// Peak active magnitude across the logged doses of one substance, given as
    /// `matching`, that overlap `prospective`. Zero-order substances (alcohol) accumulate along
    /// linear ADH clearance so stacked drinks add up accurately instead of each
    /// clearing independently in parallel.
    static func stackedActiveMagnitude(
        _ matching: [(entry: DoseEntry, track: EffectTrack)],
        fallbackTrack: EffectTrack?,
        overlapping prospective: EffectTrack?,
    ) -> (magnitude: Double?, amountKnown: Bool) {
        guard !matching.isEmpty else {
            return (fallbackTrack?.effectiveMagnitude, fallbackTrack?.amountKnown ?? false)
        }
        let anyKnown = matching.contains { $0.track.amountKnown }

        // Zero-order accumulation (ethanol): walk chronologically at vmax so
        // stacked drinks queue behind each other rather than vanishing on solo curves.
        if matching.count > 1,
           let zeroOrder = matching.first?.track.state.zeroOrder,
           let evalTime = prospective?.start,
           zeroOrder.vmaxMgPerMin > 0 {
            let chronological = matching
                .filter { $0.track.amountKnown && $0.entry.timestamp <= evalTime }
                .sorted { $0.entry.timestamp < $1.entry.timestamp }
            var remainingMg = 0.0
            var totalMg = 0.0
            var totalMag = 0.0
            var lastTime: Date?
            for item in chronological {
                guard let doseMg = item.entry.quantity?.milligrams, doseMg > 0 else { continue }
                if let prev = lastTime {
                    let dtMin = max(0, item.entry.timestamp.timeIntervalSince(prev) / 60)
                    remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtMin)
                }
                remainingMg += doseMg
                totalMg += doseMg
                totalMag += item.track.effectiveMagnitude
                lastTime = item.entry.timestamp
            }
            if let lastTime, totalMg > 0 {
                let dtEnd = max(0, evalTime.timeIntervalSince(lastTime) / 60)
                remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtEnd)
                let stackedMag = totalMag * (remainingMg / totalMg)
                if stackedMag > 0 {
                    return (max(stackedMag, fallbackTrack?.effectiveMagnitude ?? 0), true)
                }
            }
        }

        guard let prospective else {
            return (matching.reduce(0) { $0 + $1.track.effectiveMagnitude }, anyKnown)
        }
        let windowStart = prospective.start
        let windowEnd = prospective.start.addingTimeInterval(prospective.effectEndMinutes * 60)
        guard windowEnd > windowStart else {
            return (fallbackTrack?.effectiveMagnitude, anyKnown)
        }

        let steps = 64
        let span = windowEnd.timeIntervalSince(windowStart)
        var peakWeighted = 0.0
        for i in 0 ... steps {
            let t = windowStart.addingTimeInterval(span * Double(i) / Double(steps))
            let pShape = TimelineCurveModel.effectShape(at: t.timeIntervalSince(prospective.start) / 60, for: prospective.state)
            guard pShape >= overlapSuppressThreshold else { continue }
            var activeSum = 0.0
            for item in matching {
                let a = item.track
                let elapsed = t.timeIntervalSince(a.start) / 60
                guard elapsed >= 0, elapsed <= a.effectEndMinutes else { continue }
                let aShape = TimelineCurveModel.effectShape(at: elapsed, for: a.state)
                activeSum += a.effectiveMagnitude * aShape
            }
            peakWeighted = max(peakWeighted, activeSum)
        }
        return (peakWeighted > 0 ? peakWeighted : fallbackTrack?.effectiveMagnitude, anyKnown)
    }

    /// Build the effect track for an already-logged entry.
    static func track(for entry: DoseEntry) -> EffectTrack? {
        guard let state = ActiveSubstanceState.from(entry: entry, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: entry.timestamp, amountKnown: !entry.isUnknownDose && entry.amount > 0)
    }

    /// Build the effect track for a prospective dose, preserving its staged
    /// quantity when known so dose-sensitive rules weigh the actual dose.
    /// Name-only doses pass a placeholder `amount: 1` (never `isUnknownDose: true`,
    /// which makes `ActiveSubstanceState.from` return nil and drops temporal gating)
    /// and mark `amountKnown = false`.
    static func prospectiveTrack(for dose: InteractionChecker.ProspectiveDose, at time: Date) -> EffectTrack? {
        guard let substance = SubstanceLibrary.lookup(dose.substanceName) else { return nil }
        let route = dose.route ?? substance.defaultRoute
        let unit = dose.unit ?? substance.defaultUnit
        let amountKnown = dose.amount != nil
        let entry = DoseEntry(
            substance: dose.substanceName,
            amount: dose.amount ?? 1,
            unit: unit,
            route: route,
            timestamp: time,
        )
        guard let state = ActiveSubstanceState.from(entry: entry, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: entry.timestamp, amountKnown: amountKnown)
    }
}
