import Foundation

/// Borbély Two-Process Sleep Model coupled to `EffectEngine` v3.2's peripheral autonomic wakefulness
/// and lower-EC50 central LC-NE wakefulness, Caffeine A2A Process-S attenuation, wakefulness-attenuated
/// Melatonin MT1/MT2 shift, dynamic circadian alignment to habitual wake time, and sustained
/// sleep-consolidation onset with post-bedtime rising-wake guard.
///
/// Reference: Borbély 1982; Daan, Beersma & Borbély 1984 (Am J Physiol 246:R161);
/// `piru-effect-model/v3/sleep.js` (commit `2b75434`).
nonisolated enum SleepHorizon {
    struct Params: Equatable, Sendable {
        var tauRiseHours = 18.2
        var s0AtWake = 0.18
        var circAmp = 0.16
        /// Offset from habitual wake time to circadian alertness peak (default 9.5 h → 16:30 for 07:00 wake).
        var circPeakOffsetFromWakeHours = 9.5
        /// Optional explicit circadian peak clock hour; `nil` anchors dynamically to `wakeClockHour + circPeakOffsetFromWakeHours`.
        var circPeakClockHour: Double?
        var gammaWake = 0.95
        var gammaCentralWake = 0.13
        var gammaSed = 0.34
        var gammaAdenS = 0.30
        var gammaMel = 0.14
        var melWakeAtten = 9.0
        var minConsolidatedHours = 3.0
        var autonomicClearThreshold = 0.12
        var risingWakeThreshold = 0.05
        var risingWakeDelta = 0.020
    }

    struct Profile: Equatable, Hashable, Sendable {
        /// Habitual wake clock hour in local 24h time (default 07:00).
        var wakeClockHour: Double = 7.0
        /// Habitual drug-free bedtime in local 24h time (default 23:00).
        var habitualBedClockHour: Double = 23.0
        /// Session origin (`t = 0`) in local 24h time.
        var sessionStartClockHour: Double = 8.0
        /// Optional override for the earliest session hour to search for sleep onset.
        var minBedSessionHour: Double?

        init(
            wakeClockHour: Double = 7.0,
            habitualBedClockHour: Double = 23.0,
            sessionStartClockHour: Double = 8.0,
            minBedSessionHour: Double? = nil,
        ) {
            self.wakeClockHour = wakeClockHour
            self.habitualBedClockHour = habitualBedClockHour
            self.sessionStartClockHour = sessionStartClockHour
            self.minBedSessionHour = minBedSessionHour
        }

        /// Build a sleep profile anchored to a concrete session start `Date` in the given calendar.
        init(sessionStart: Date, wakeClockHour: Double = 7.0, habitualBedClockHour: Double = 23.0, calendar: Calendar = .current) {
            let comps = calendar.dateComponents([.hour, .minute], from: sessionStart)
            let startHour = Double(comps.hour ?? 8) + Double(comps.minute ?? 0) / 60.0
            self.wakeClockHour = wakeClockHour
            self.habitualBedClockHour = habitualBedClockHour
            self.sessionStartClockHour = startHour
            minBedSessionHour = nil
        }
    }

    struct Estimate: Equatable, Sendable {
        let onsetSessionHour: Double
        /// Continuous clock hours from midnight of the session's start day (e.g., 25.5 = 01:30 next day).
        let onsetClockContinuousHour: Double
        let habitualBedClockHour: Double
        let delayHours: Double
        /// True when autonomic/central wakefulness still blocks sleep past the simulation cutoff.
        let censored: Bool
        /// True when modeled pre-Bötzinger respiratory depression reaches hazardous overlap (`>= 1.25`).
        let depressantSafetyFlag: Bool
        /// Maximum modeled respiratory load (`0..3` scale) over the timeline.
        let maxDangerResp: Double
        /// Last session hour Mood remains meaningfully above baseline.
        let feelingClearHour: Double
        /// Last session hour autonomic wakefulness remains above the sleep-initiation threshold.
        let autonomicClearHour: Double
        /// Hours autonomic wakefulness outlasts Mood.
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
    private static func processC(clockHour: Double, circPeakClockHour: Double, params P: Params) -> Double {
        P.circAmp * cos((2.0 * .pi * (clockHour - circPeakClockHour)) / 24.0)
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
                depressantSafetyFlag: false,
                maxDangerResp: 0,
                feelingClearHour: 0,
                autonomicClearHour: 0,
            )
        }

        // Anchor circadian phase dynamically to the user's habitual wake/bed cycle
        // (for 07:00 wake, 7.0 + 9.5 == 16.5; night-shift schedules stay aligned).
        let circPeakClockHour = P.circPeakClockHour
            ?? (profile.wakeClockHour + P.circPeakOffsetFromWakeHours).truncatingRemainder(dividingBy: 24.0)

        let habitualAwake = profile.habitualBedClockHour >= profile.wakeClockHour
            ? profile.habitualBedClockHour - profile.wakeClockHour
            : profile.habitualBedClockHour + 24.0 - profile.wakeClockHour
        let thetaSleep = processS(hoursAwake: habitualAwake, params: P)
            - processC(clockHour: profile.habitualBedClockHour, circPeakClockHour: circPeakClockHour, params: P)

        let rawSinceWake = profile.sessionStartClockHour >= profile.wakeClockHour
            ? profile.sessionStartClockHour - profile.wakeClockHour
            : profile.sessionStartClockHour + 24.0 - profile.wakeClockHour
        // Waking up to 2.5 h before habitual wake time (05:30–06:59 for a 07:00 sleeper)
        // is an early morning start (0 h awake), while 23:30–04:00 remains late-night carryover.
        let isEarlyWake = rawSinceWake >= 21.5
        let initialHoursAwake = isEarlyWake ? 0.0 : rawSinceWake
        let habitualSessionHour = isEarlyWake
            ? (habitualAwake + (24.0 - rawSinceWake))
            : (habitualAwake - initialHoursAwake)
        let searchStart = max(0.0, profile.minBedSessionHour ?? (habitualSessionHour - 1.0))

        let count = timeline.t.count
        let hasA2A = timeline.oA2A.count == count
        let hasMel = timeline.oMelatonin.count == count
        let hasCentralWake = timeline.centralWake.count == count
        let hasSed = timeline.sedation.count == count
        var propensity = [Double](repeating: 0.0, count: count)
        var wakeLoad = [Double](repeating: 0.0, count: count)
        let centralScale = P.gammaCentralWake / max(P.gammaWake, 1e-6)

        for i in 0 ..< count {
            let tSess = timeline.t[i]
            let clockH = profile.sessionStartClockHour + tSess
            let hoursAwake = initialHoursAwake + tSess
            let a2a = hasA2A ? timeline.oA2A[i] : 0.0
            let mel = hasMel ? timeline.oMelatonin[i] : 0.0
            let aut = timeline.autonomic[i]
            let cw = hasCentralWake ? timeline.centralWake[i] : 0.0
            let sed = hasSed ? timeline.sedation[i] : 0.0
            // Lower-EC50 central arousal lifts low-autWake therapeutic tails (Vyvanse/MPH) and tapers
            // exponentially as peripheral autWake takes over to prevent double-counting at high load.
            let wComb = aut + centralScale * cw * exp(-5.5 * aut)
            wakeLoad[i] = wComb
            let sVal = processS(hoursAwake: hoursAwake, params: P) * (1.0 - P.gammaAdenS * a2a)
            let cVal = processC(clockHour: clockH, circPeakClockHour: circPeakClockHour, params: P)
            let melEff = (P.gammaMel * mel) / (1.0 + P.melWakeAtten * wComb)
            let wakeDrug = P.gammaWake * wComb - P.gammaSed * sed - melEff
            propensity[i] = sVal - cVal - wakeDrug - thetaSleep
        }

        // First hour >= searchStart where sleep propensity is permissive (>= 0) AND stays
        // permissive across a sustained consolidation window without rising wakefulness.
        var onsetSessionHour: Double?
        let tEnd = timeline.t[count - 1]
        for i in 0 ..< count {
            let tSess = timeline.t[i]
            guard tSess >= searchStart, propensity[i] >= 0 else { continue }
            let hasFullWindow = (tSess + P.minConsolidatedHours <= tEnd + 1e-6)
            let reqEnd = min(tEnd, tSess + P.minConsolidatedHours)
            let wakeStart = wakeLoad[i]
            var staysPermissive = hasFullWindow || (
                tEnd - tSess >= 1.5
                    && wakeLoad[count - 1] <= P.autonomicClearThreshold
                    && wakeStart <= P.autonomicClearThreshold
            )
            if staysPermissive {
                var j = i + 1
                while j < count, timeline.t[j] <= reqEnd {
                    let wj = wakeLoad[j]
                    if propensity[j] < -0.02
                        || (wj > P.autonomicClearThreshold && wj > wakeStart + 0.005)
                        || (wj > P.risingWakeThreshold && wj > wakeStart + P.risingWakeDelta) {
                        staysPermissive = false
                        break
                    }
                    j += 1
                }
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
        for i in stride(from: min(count, timeline.eu.count) - 1, through: 0, by: -1) where timeline.eu[i] > feelFloor {
            feelingClear = timeline.t[i]
            break
        }
        var autonomicClear = 0.0
        for i in stride(from: count - 1, through: 0, by: -1) where timeline.autonomic[i] > P.autonomicClearThreshold {
            autonomicClear = timeline.t[i]
            break
        }

        let maxDangerResp = timeline.dangerResp.max() ?? 0.0
        let depressantSafetyFlag = maxDangerResp >= 1.25

        return Estimate(
            onsetSessionHour: resolvedOnset,
            onsetClockContinuousHour: onsetClockContinuous,
            habitualBedClockHour: profile.habitualBedClockHour,
            delayHours: delay,
            censored: censored,
            depressantSafetyFlag: depressantSafetyFlag,
            maxDangerResp: maxDangerResp,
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

        let onsetP10 = min(median.onsetClockContinuousHour, EffectEngine.weightedQuantile(sorted: onsetPairs, q: 0.10))
        let onsetP90 = max(median.onsetClockContinuousHour, EffectEngine.weightedQuantile(sorted: onsetPairs, q: 0.90))
        let delayP10 = min(median.delayHours, EffectEngine.weightedQuantile(sorted: delayPairs, q: 0.10))
        let delayP90 = max(median.delayHours, EffectEngine.weightedQuantile(sorted: delayPairs, q: 0.90))

        return BandedEstimate(
            median: median,
            onsetP10ContinuousHour: onsetP10,
            onsetP50ContinuousHour: median.onsetClockContinuousHour,
            onsetP90ContinuousHour: onsetP90,
            delayP10Hours: delayP10,
            delayP50Hours: median.delayHours,
            delayP90Hours: delayP90,
        )
    }
}
