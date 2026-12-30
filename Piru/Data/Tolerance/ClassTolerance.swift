import Foundation

/// A snapshot of tolerance state for one **mechanism class**, derived by replaying the dose log and
/// aggregating every engaged target in that class (DAT+NET → Stimulants, all NMDA sites →
/// Dissociatives, …). The value type the UI reads; the SwiftData ``ToleranceState`` row is
/// its cached persistence. One card per class.
nonisolated struct ClassTolerance: Hashable, Identifiable, Sendable {
    let receptorClass: ReceptorClasses.ReceptorClass
    /// Acute ln-shift `sAcute ≥ 0` — within-session tachyphylaxis (the redose loop).
    let sAcute: Double
    /// Adaptive ln-shift `sAdaptive ≥ 0` — the days–weeks baseline shift people mean by "tolerance".
    let sAdaptive: Double
    /// Deep ln-shift `sDeep ≥ 0` — entrenched, months-scale neuroadaptation (gated off for
    /// therapeutic users).
    let sDeep: Double
    /// Synthesis ln-shift `sSynthesis ≥ 0` — the slow serotonin-synthesis pool (τ ≈ weeks) that only
    /// the synthesis-suppressing SERT releasers (MDMA-type entactogens) drive. `0` for every
    /// other class and for the cathinone releasers, which spare synthesis and reset on the fast pool.
    let sSynthesis: Double
    /// Chronicity duty-cycle accumulator `∈ [0, 1]` — the leaky time-averaged occupancy (τ≈21 d)
    /// that, with the escalation magnitude, gates the deep layer. Integrated over the year-long replay
    /// window (see ``defaultLookbackDays``) so it reflects months of dosing pattern.
    let chronicExposure: Double
    /// Representative peak occupancy at the user's usual dose for this class (the median of the
    /// contributors' single-dose peaks) — the gauge's reference point for ``responseFraction``.
    let representativeOccupancy: Double
    /// Combined fractional occupancy across this class's active contributors **right now** (competitive
    /// Gaddum summation, metabolite tails included) — how loaded the receptor actually is at this moment,
    /// distinct from ``representativeOccupancy`` (a per-dose *peak*). `0` when nothing is on board, which
    /// says a recent but cleared drug has left the body even though it may still carry residual
    /// tolerance. Placeholder `0` on a cache reload; recomputed on the next replay.
    var occupancyNow: Double = 0
    /// Weakest-link confidence across the contributing substances' occupancy inputs and the class
    /// kinetics — the house "predicted (model, confidence)" tier.
    let confidence: ConfidenceTier
    /// Canonical sub-targets in this class that some logged dose engaged (for the card's breakdown).
    let subTargets: [String]
    /// Logged substances driving this class (those that passed the mechanism + occupancy gates), for
    /// the card's "driven by" line. Same set the engine integrated, so the chips never disagree with
    /// the number.
    let contributors: [String]
    /// Right-shift `S = exp(sAcuteSafety + sAdaptiveSafety) ≥ 1` of this class's **differential safety
    /// endpoint** (opioid respiratory, stimulant cardiovascular), or `nil` for the classes without one.
    /// It tolerizes on its own kinetics — shallower and faster-recovering for opioid respiratory, and
    /// `1` always for the stimulant cardiovascular pressor (which does not tolerize) — so the gap to
    /// ``shiftFactor`` is the safety story. Defaults `nil`: the cache reload carries no
    /// safety state, and it's `nil` for endpoint-less classes.
    let safetyShiftFactor: Double?
    /// Which harm axis ``safetyShiftFactor`` measures, or `nil` when the class has no endpoint.
    let safetyEndpointKind: ReceptorClasses.SafetyEndpoint.Kind?
    /// Per-effect right-shift `S = exp(...) ≥ 1` for the classes whose tolerance is effect-selective
    /// (GABA, α2δ) — the ladder's non-primary rows (sedation/sleep is the primary ``shiftFactor``). `1`
    /// means that effect has not tolerized. Empty for classes with one undifferentiated gauge and on a
    /// cache reload (recomputed on the next replay).
    var effectShifts: [ReceptorClasses.EffectAxis: Double] = [:]

    var id: ReceptorClasses.ReceptorClass {
        receptorClass
    }

    /// The total dose-response right-shift `S = exp(sAcute + sAdaptive + sDeep + sSynthesis) ≥ 1` —
    /// `1` is naïve, larger means the curve has shifted further right (the same dose does less). The
    /// synthesis layer keeps an MDMA-type entactogen toleranced for weeks after the fast pool relaxes.
    var shiftFactor: Double {
        Foundation.exp(sAcute + sAdaptive + sDeep + sSynthesis)
    }

    /// The gauge: fraction of the naïve effect you'd feel at your usual dose under the current
    /// right-shift (`1` = full, → small as `S` grows). See
    /// ``PDModel/responseFraction(shiftFactor:representativeOccupancy:)``.
    var responseFraction: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactor, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// One unified "how affected" axis ∈ [0, 1] for ranking and the state word — `1 − responseFraction`,
    /// so a bigger right-shift (less response at the usual dose) ranks higher.
    var severity: Double {
        1 - responseFraction
    }

    /// The **danger ratio** between the desired effect and the safety endpoint, or `nil` for a class
    /// without one. `> 1` means the desired effect is more toleranced than the safety endpoint — the
    /// gap that makes a reset dose dangerous (opioid analgesia outruns respiratory protection) or a
    /// redose toxic (the stimulant high outruns the un-toleranced pressor, where `safetyShiftFactor ≈ 1`
    /// so this collapses to ``shiftFactor`` — how far the high has pulled ahead).
    var safetyGap: Double? {
        guard let safetyShiftFactor else { return nil }
        return shiftFactor / max(1, safetyShiftFactor)
    }

    /// Fraction of naïve effect left at the usual dose for one **ladder effect** — the primary axis
    /// (sedation / sleep) reads the class ``shiftFactor``; every other effect reads ``effectShifts``.
    /// `nil` when the effect isn't modeled for this class. `1` = untouched (the flat endpoints), small =
    /// mostly faded (sedation under heavy use). This is the per-row gauge the effect ladder renders.
    func responseFraction(forEffect axis: ReceptorClasses.EffectAxis) -> Double? {
        let shift: Double
        if ReceptorClasses.parameters(for: receptorClass).primaryEffectAxis == axis {
            shift = shiftFactor
        } else if let modeled = effectShifts[axis] {
            shift = modeled
        } else {
            return nil
        }
        return PDModel.responseFraction(
            shiftFactor: shift, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// This per-substance **"alone" snapshot rescaled onto its class's shared gauge**: the class's
    /// representative occupancy, and each ln-shift layer capped at the class's own. A substance's own
    /// contribution to a shared mechanism is a *part* of what the whole class reached, so it must read at
    /// or below the class — the By-substance invariant. Putting the alone shift on the class's reference
    /// occupancy makes the two numbers comparable (both answer "less effect from the *class's* usual
    /// dose"); the layer cap closes the residual inversions the schedule-regularity and efficacy weights
    /// can open, so the part never exceeds the whole at `now` or anywhere along the recovery curve.
    func rescaledToClass(_ cls: ClassTolerance) -> ClassTolerance {
        ClassTolerance(
            receptorClass: receptorClass,
            sAcute: Swift.min(sAcute, cls.sAcute),
            sAdaptive: Swift.min(sAdaptive, cls.sAdaptive),
            sDeep: Swift.min(sDeep, cls.sDeep),
            sSynthesis: Swift.min(sSynthesis, cls.sSynthesis),
            chronicExposure: chronicExposure,
            representativeOccupancy: cls.representativeOccupancy,
            occupancyNow: occupancyNow,
            confidence: confidence,
            subTargets: subTargets,
            contributors: contributors,
            safetyShiftFactor: safetyShiftFactor,
            safetyEndpointKind: safetyEndpointKind,
            effectShifts: effectShifts,
        )
    }

    /// Confidence-derived half-width of the shift uncertainty band ∈ [0, 1). The band is
    /// `shiftFactor ÷ (1+u) ... shiftFactor × (1+u)` — wider for lower confidence, reflecting
    /// that the class kinetics are population averages with varying evidence quality.
    var uncertaintyFraction: Double {
        switch confidence {
        case .high: 0.15
        case .medium: 0.25
        case .low: 0.40
        case .unverified: 0.60
        }
    }

    /// Optimistic bound of the shift factor (less tolerance than nominal).
    var shiftFactorLow: Double {
        shiftFactor / (1 + uncertaintyFraction)
    }
    /// Pessimistic bound of the shift factor (more tolerance than nominal).
    var shiftFactorHigh: Double {
        shiftFactor * (1 + uncertaintyFraction)
    }

    /// Response fraction at the pessimistic (higher) shift — the lower bound of response.
    var responseFractionLow: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactorHigh, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }

    /// Response fraction at the optimistic (lower) shift — the upper bound of response.
    var responseFractionHigh: Double {
        PDModel.responseFraction(
            shiftFactor: shiftFactorLow, representativeOccupancy: representativeOccupancy,
            occupancyCap: receptorClass.gaugeOccupancyCap,
        )
    }
}
