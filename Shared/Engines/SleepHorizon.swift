import Foundation

/// Borbély Two-Process Sleep Model coupled to `EffectEngine`'s autonomic wakefulness drive.
/// Computes the earliest likely sleep onset (clock time + 80% uncertainty range), delay vs habitual
/// bedtime, and the hedonic–autonomic dissociation window (how long wakefulness outlasts Feeling).
///
/// Reference: Borbély 1982; Daan, Beersma & Borbély 1984 (Am J Physiol 246:R161).
nonisolated enum SleepHorizon {
    struct Params: Equatable, Sendable {
        var tauRiseHours = 18.2
        var s0AtWake = 0.18
        var circAmp = 0.16
        var circPeakClockHour = 16.5
        var gammaWake = 0.95
        var gammaSed = 0.25
        var autonomicClearThreshold = 0.12
    }

    struct Profile: Equatable, Hashable, Sendable {
        /// Habitual wake clock hour in local 24h time (default 07:00).
        var wakeClockHour: Double = 7.0
        /// Habitual drug-free bedtime in local 24h time (default 23:00).
        var habitualBedClockHour: Double = 23.0
        /// Session origin (`t = 0`) in local 24h time.
        var sessionStartClockHour: Double = 8.0

        init(wakeClockHour: Double = 7.0, habitualBedClockHour: Double = 23.0, sessionStartClockHour: Double = 8.0) {
            self.wakeClockHour = wakeClockHour
            self.habitualBedClockHour = habitualBedClockHour
            self.sessionStartClockHour = sessionStartClockHour
        }

        /// Build a sleep profile anchored to a concrete session start `Date` in the given calendar.
        init(sessionStart: Date, wakeClockHour: Double = 7.0, habitualBedClockHour: Double = 23.0, calendar: Calendar = .current) {
            let comps = calendar.dateComponents([.hour, .minute], from: sessionStart)
            let startHour = Double(comps.hour ?? 8) + Double(comps.minute ?? 0) / 60.0
            self.wakeClockHour = wakeClockHour
            self.habitualBedClockHour = habitualBedClockHour
            self.sessionStartClockHour = startHour
        }
    }

    struct Estimate: Equatable, Sendable {
        let onsetSessionHour: Double
        /// Continuous clock hours from midnight of the session's start day (e.g., 25.5 = 01:30 next day).
        let onsetClockContinuousHour: Double
        let habitualBedClockHour: Double
        let delayHours: Double
        /// True when autonomic wakefulness still blocks sleep past the simulation cutoff.
        let censored: Bool
        /// Last session hour Feeling remains meaningfully above baseline.
        let feelingClearHour: Double
        /// Last session hour autonomic wakefulness remains above the sleep-initiation threshold.
        let autonomicClearHour: Double
        /// Hours autonomic wakefulness outlasts Feeling.
        var dissociationTailHours: Double {
            max(0, autonomicClearHour - feelingClearHour)
        }
    }

    struct BandedEstimate: Equatable, Sendable {
        let median: Estimate
        let onsetP10ContinuousHour: Double
        let onsetP50ContinuousHour: Double
        let onsetP90ContinuousHour: Double
        let delayP10Hours: Double
        let delayP50Hours: Double
        let delayP90Hours: Double

        var bandWidthHours: Double {
            max(0, onsetP90ContinuousHour - onsetP10ContinuousHour)
        }
    }

    @inline(__always)
    private static func processS(hoursAwake: Double, params P: Params) -> Double {
        let h = max(0, hoursAwake)
        return 1.0 - (1.0 - P.s0AtWake) * exp(-h / P.tauRiseHours)
    }

    @inline(__always)
    private static func processC(clockHour: Double, params P: Params) -> Double {
        P.circAmp * cos((2.0 * .pi * (clockHour - P.circPeakClockHour)) / 24.0)
    }

    /// Compute Sleep Horizon for a single simulated timeline.
    static func compute(
        timeline: EffectTimeline,
        profile: Profile = .init(),
        params P: Params = .init(),
    ) -> Estimate {
        guard !timeline.t.isEmpty else {
            return Estimate(
                onsetSessionHour: 0,
                onsetClockContinuousHour: profile.habitualBedClockHour,
                habitualBedClockHour: profile.habitualBedClockHour,
                delayHours: 0,
                censored: false,
                feelingClearHour: 0,
                autonomicClearHour: 0,
            )
        }

        let habitualAwake = profile.habitualBedClockHour >= profile.wakeClockHour
            ? profile.habitualBedClockHour - profile.wakeClockHour
            : profile.habitualBedClockHour + 24.0 - profile.wakeClockHour
        let thetaSleep = processS(hoursAwake: habitualAwake, params: P)
            - processC(clockHour: profile.habitualBedClockHour, params: P)

        let initialHoursAwake = profile.sessionStartClockHour >= profile.wakeClockHour
            ? profile.sessionStartClockHour - profile.wakeClockHour
            : profile.sessionStartClockHour + 24.0 - profile.wakeClockHour
        let habitualSessionHour = habitualAwake - initialHoursAwake

        // Sleep cannot begin before an ingested stimulant's autonomic surge peaks (prevents a
        // post-midnight dose from registering onset at t = 0 while the capsule is still unabsorbed).
        var lastAutonomicPeakHour = 0.0
        let count = timeline.t.count
        for i in 0 ..< count {
            let v = timeline.autonomic[i]
            guard v > P.autonomicClearThreshold else { continue }
            let prev = i > 0 ? timeline.autonomic[i - 1] : 0
            let next = i + 1 < count ? timeline.autonomic[i + 1] : 0
            if v >= prev, v >= next {
                lastAutonomicPeakHour = timeline.t[i]
            }
        }
        let searchStart = max(habitualSessionHour - 1.0, lastAutonomicPeakHour)

        var prevProp = 0.0
        var onsetSessionHour: Double?
        for i in 0 ..< count {
            let tSess = timeline.t[i]
            let clockH = profile.sessionStartClockHour + tSess
            let hoursAwake = initialHoursAwake + tSess
            let sVal = processS(hoursAwake: hoursAwake, params: P)
            let cVal = processC(clockHour: clockH, params: P)
            let wakeDrug = P.gammaWake * timeline.autonomic[i] - P.gammaSed * timeline.sedation[i]
            let netProp = sVal - cVal - wakeDrug - thetaSleep

            if onsetSessionHour == nil, tSess >= searchStart, netProp >= 0 {
                if i > 0, prevProp < 0 {
                    let frac = -prevProp / max(netProp - prevProp, 1e-12)
                    onsetSessionHour = timeline.t[i - 1] + frac * (tSess - timeline.t[i - 1])
                } else {
                    onsetSessionHour = tSess
                }
            }
            prevProp = netProp
        }

        let censored = onsetSessionHour == nil
        let resolvedOnset = onsetSessionHour ?? (timeline.t.last ?? habitualSessionHour)
        let onsetClockContinuous = profile.sessionStartClockHour + resolvedOnset
        let delay = max(-1.0, resolvedOnset - habitualSessionHour)

        let feelingPeak = timeline.eu.max() ?? 0
        let feelFloor = max(0.06, 0.10 * feelingPeak)
        var feelingClear = 0.0
        for i in stride(from: count - 1, through: 0, by: -1) where timeline.eu[i] > feelFloor {
            feelingClear = timeline.t[i]
            break
        }
        var autonomicClear = 0.0
        for i in stride(from: count - 1, through: 0, by: -1) where timeline.autonomic[i] > P.autonomicClearThreshold {
            autonomicClear = timeline.t[i]
            break
        }

        return Estimate(
            onsetSessionHour: resolvedOnset,
            onsetClockContinuousHour: onsetClockContinuous,
            habitualBedClockHour: profile.habitualBedClockHour,
            delayHours: delay,
            censored: censored,
            feelingClearHour: feelingClear,
            autonomicClearHour: autonomicClear,
        )
    }

    /// Compute Sleep Horizon with 80% uncertainty band from a precomputed 27-point `EffectBandedTimeline`.
    static func computeBanded(
        banded: EffectBandedTimeline,
        profile: Profile = .init(),
        params P: Params = .init(),
    ) -> BandedEstimate {
        let median = compute(timeline: banded.median, profile: profile, params: P)
        let runEstimates = banded.weightedRuns.map { (compute(timeline: $0.timeline, profile: profile, params: P), $0.weight) }

        let onsetPairs = runEstimates.map { ($0.0.onsetClockContinuousHour, $0.1) }.sorted { $0.0 < $1.0 }
        let delayPairs = runEstimates.map { ($0.0.delayHours, $0.1) }.sorted { $0.0 < $1.0 }

        return BandedEstimate(
            median: median,
            onsetP10ContinuousHour: EffectEngine.weightedQuantile(sorted: onsetPairs, q: 0.10),
            onsetP50ContinuousHour: median.onsetClockContinuousHour,
            onsetP90ContinuousHour: EffectEngine.weightedQuantile(sorted: onsetPairs, q: 0.90),
            delayP10Hours: EffectEngine.weightedQuantile(sorted: delayPairs, q: 0.10),
            delayP50Hours: median.delayHours,
            delayP90Hours: EffectEngine.weightedQuantile(sorted: delayPairs, q: 0.90),
        )
    }
}
