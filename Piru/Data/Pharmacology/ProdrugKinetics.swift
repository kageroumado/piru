import Foundation

/// Sequential first-order parent → active-metabolite kinetics for a prodrug
/// (`P --(k_p)--> M --(k_m)--> cleared`), parameterized entirely from the
/// bundled substance database's `half_lives`, `pk_routes`, `substance_flags`,
/// and `metabolism` tables.
nonisolated struct ProdrugKinetics: Equatable, Hashable, Sendable {
    /// One sampled point on the dual parent/metabolite conversion timeline.
    struct SamplePoint: Equatable, Sendable {
        /// Elapsed minutes after the dose.
        let minutes: Double
        /// Normalized parent prodrug fraction remaining: `exp(-k_p * t)` in `0...1`.
        let parentFraction: Double
        /// Active metabolite Bateman curve normalized to its own peak (`1.0`) in `0...1`.
        let metaboliteNormalized: Double
        /// Cumulative converted share of the parent prodrug: `1 - exp(-k_p * t)` in `0...1`.
        let convertedFraction: Double
    }

    /// Canonical name of the parent prodrug (e.g. `"Lisdexamfetamine"`).
    let parentName: String
    /// Raw metabolite name from the `metabolism` row (e.g. `"d-amphetamine"`, `"morphine"`).
    let metaboliteName: String
    /// Linked library substance name for the metabolite when present (e.g. `"Morphine"`).
    let metaboliteSubstanceName: String?
    /// Converting enzyme or pathway from `metabolism.enzyme`.
    let enzyme: String
    /// Parent prodrug elimination/conversion half-life `t½_p`, in minutes.
    let parentHalfLifeMinutes: Double
    /// Active metabolite elimination half-life `t½_m`, in minutes.
    let metaboliteHalfLifeMinutes: Double
    /// Optional literature metabolite `Tmax` from `metabolism.metabolite_tmax_min`.
    let reportedMetaboliteTmaxMinutes: Double?
    /// Optional mass or molar formation fraction from `metabolism.formation_fraction_pct`.
    let formationFractionPct: Double?

    /// Display name for the active metabolite. Preserves stereochemical names like
    /// `"d-amphetamine"` when the linked catalog entry is the racemic parent,
    /// otherwise prefers the capitalized library substance name.
    var metaboliteDisplayName: String {
        if let linked = metaboliteSubstanceName {
            let lower = metaboliteName.lowercased()
            let hasStereoPrefix = lower.hasPrefix("d-") || lower.hasPrefix("l-")
                || lower.hasPrefix("r-") || lower.hasPrefix("s-")
            if !hasStereoPrefix {
                return linked
            }
        }
        return metaboliteName
    }

    /// First-order parent disappearance rate constant `k_p = ln(2) / t½_p` (per minute).
    var parentRateConstant: Double {
        guard parentHalfLifeMinutes > 0 else { return 0 }
        return log(2) / parentHalfLifeMinutes
    }

    /// First-order active metabolite elimination rate constant `k_m = ln(2) / t½_m` (per minute).
    var metaboliteRateConstant: Double {
        guard metaboliteHalfLifeMinutes > 0 else { return 0 }
        return log(2) / metaboliteHalfLifeMinutes
    }

    /// Normalized parent prodrug fraction remaining at `minutes`: `P(t) = exp(-k_p * t)`.
    func parentFraction(at minutes: Double) -> Double {
        guard minutes >= 0 else { return 0 }
        let kp = parentRateConstant
        guard kp > 0 else { return 0 }
        return min(1, max(0, exp(-kp * minutes)))
    }

    /// Cumulative fraction of the parent prodrug converted at `minutes`: `1 - exp(-k_p * t)`.
    func convertedFraction(at minutes: Double) -> Double {
        guard minutes >= 0 else { return 0 }
        let kp = parentRateConstant
        guard kp > 0 else { return 0 }
        return min(1, max(0, 1 - exp(-kp * minutes)))
    }

    /// Modeled time to peak active metabolite level (minutes) for the sequential
    /// Bateman model, handling the degenerate `k_p ≈ k_m` limit `1 / k_p`.
    var metabolitePeakMinutes: Double {
        let kp = parentRateConstant
        let km = metaboliteRateConstant
        guard kp > 0, km > 0 else { return 0 }
        if abs(kp - km) < 1e-9 {
            return 1.0 / kp
        }
        return log(kp / km) / (kp - km)
    }

    /// Unnormalized active metabolite Bateman level at `minutes`.
    /// Uses the L'Hôpital limit `k_p * t * exp(-k_p * t)` when `|k_p - k_m| < 1e-9`.
    func rawMetaboliteLevel(at minutes: Double) -> Double {
        guard minutes >= 0 else { return 0 }
        let kp = parentRateConstant
        let km = metaboliteRateConstant
        guard kp > 0, km > 0 else { return 0 }
        if abs(kp - km) < 1e-9 {
            return max(0, kp * minutes * exp(-kp * minutes))
        }
        return max(0, (kp / (kp - km)) * (exp(-km * minutes) - exp(-kp * minutes)))
    }

    /// Active metabolite level at `minutes`, normalized so the peak equals `1.0`.
    func metaboliteNormalized(at minutes: Double) -> Double {
        guard minutes >= 0 else { return 0 }
        let peak = rawMetaboliteLevel(at: metabolitePeakMinutes)
        guard peak > 0 else { return 0 }
        return min(1, max(0, rawMetaboliteLevel(at: minutes) / peak))
    }

    /// Default plot span covering parent conversion and ~5 metabolite half-lives past peak.
    var chartHorizonMinutes: Double {
        let metaboliteSpan = metabolitePeakMinutes + metaboliteHalfLifeMinutes * 5
        let parentSpan = parentHalfLifeMinutes * 5
        return max(60, max(metaboliteSpan, parentSpan))
    }

    /// Sample the parent, active metabolite, and cumulative converted curves across `0...horizon`.
    func sample(steps: Int = 120, horizonMinutes: Double? = nil) -> [SamplePoint] {
        guard steps > 0 else { return [] }
        let horizon = max(1, horizonMinutes ?? chartHorizonMinutes)
        var out: [SamplePoint] = []
        out.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            let t = Double(i) / Double(steps) * horizon
            out.append(SamplePoint(
                minutes: t,
                parentFraction: parentFraction(at: t),
                metaboliteNormalized: metaboliteNormalized(at: t),
                convertedFraction: convertedFraction(at: t),
            ))
        }
        return out
    }
}
