import Foundation

/// Borbély Two-Process Sleep Model coupled to `EffectEngine` v3's autonomic wakefulness drive,
/// Caffeine A2A Process-S attenuation, Melatonin MT1/MT2 sleep-onset shift, and sustained
/// sleep-consolidation onset (handles delayed-release evening dosing like Jornay PM cleanly while
/// still blocking unabsorbed late-night IR stimulants).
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
        var gammaAdenS = 0.30
        var gammaMel = 0.14
        var minConsolidatedHours = 3.0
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
        let searchStart = max(0.0, habitualSessionHour - 1.0)

        let count = timeline.t.count
        let hasA2A = timeline.oA2A.count == count
        let hasMel = timeline.oMelatonin.count == count
        var propensity = [Double](repeating: 0.0, count: count)
        for i in 0 ..< count {
            let tSess = timeline.t[i]
            let clockH = profile.sessionStartClockHour + tSess
            let hoursAwake = initialHoursAwake + tSess
            let a2a = hasA2A ? timeline.oA2A[i] : 0.0
            let mel = hasMel ? timeline.oMelatonin[i] : 0.0
            let sVal = processS(hoursAwake: hoursAwake, params: P) * (1.0 - P.gammaAdenS * a2a)
            let cVal = processC(clockHour: clockH, params: P)
            let wakeDrug = P.gammaWake * timeline.autonomic[i] - P.gammaSed * timeline.sedation[i] - P.gammaMel * mel
            propensity[i] = sVal - cVal - wakeDrug - thetaSleep
        }

        // First hour >= searchStart where sleep propensity is permissive (>= 0) AND stays
        // permissive (>= -0.02) across a sustained consolidation window. Allows evening
        // delayed-release doses (Jornay PM releasing 10 h later) to fall asleep on time while
        // preventing unabsorbed late-night IR stimulants from registering onset at t = 0.
        var onsetSessionHour: Double?
        let tEnd = timeline.t[count - 1]
        for i in 0 ..< count {
            let tSess = timeline.t[i]
            guard tSess >= searchStart, propensity[i] >= 0 else { continue }
            let reqEnd = min(tEnd, tSess + P.minConsolidatedHours)
            let autStart = timeline.autonomic[i]
            var staysPermissive = true
            var j = i + 1
            while j < count, timeline.t[j] <= reqEnd {
                if propensity[j] < -0.02
                    || (timeline.autonomic[j] > P.autonomicClearThreshold && timeline.autonomic[j] > autStart + 0.005) {
                    staysPermissive = false
                    break
                }
                j += 1
            }
            if staysPermissive {
                if i > 0, propensity[i - 1] < 0 {
                    let frac = -propensity[i - 1] / max(propensity[i] - propensity[i - 1], 1e-12)
                    onsetSessionHour = timeline.t[i - 1] + frac * (tSess - timeline.t[i - 1])
                } else {
                    onsetSessionHour = tSess
                }
                break
            }
        }

        let censored = onsetSessionHour == nil
        let resolvedOnset = onsetSessionHour ?? tEnd
        let onsetClockContinuous = profile.sessionStartClockHour + resolvedOnset
        let delay = max(-1.0, resolvedOnset - habitualSessionHour)

        let feelingPeak = max(0.0, timeline.eu.max() ?? 0.0)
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
