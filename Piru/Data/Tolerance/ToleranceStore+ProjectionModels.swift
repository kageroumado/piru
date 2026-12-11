extension ToleranceStore {
    /// One sampled point of a projected curve: minutes from `now`, and the modeled level (percent,
    /// 0–100) at that point with the schedule's future doses included.
    nonisolated struct ProjectionPoint: Sendable, Hashable {
        let minutesFromNow: Double
        let percent: Double
    }

    /// Run the replay dynamics while a past exposure can still drive tolerance, then analytically
    /// decay the final layers once it has cleared. Percent values use the same gauge as the snapshot.
    nonisolated struct RecoveryForecast: Sendable {
        let levels: [Double]
        let stepMinutes: Double
        let terminalLayers: [ToleranceRecovery.Layer]?
        let occupancy: Double
        let occupancyCap: Double?

        var peakPercent: Double { levels.max() ?? 0 }
        var replayMinutes: Double { Double(levels.count - 1) * stepMinutes }

        func percent(afterMinutes minutes: Double) -> Double {
            let time = Swift.max(0, minutes)
            if time >= replayMinutes {
                guard let terminalLayers else { return levels.last ?? 0 }
                let shift = ToleranceRecovery.shiftFactor(layers: terminalLayers, afterMinutes: time - replayMinutes)
                return (1 - PDModel.responseFraction(
                    shiftFactor: shift, representativeOccupancy: occupancy, occupancyCap: occupancyCap,
                )) * 100
            }
            let index = Int(time / stepMinutes)
            let fraction = time / stepMinutes - Double(index)
            return levels[index] + (levels[index + 1] - levels[index]) * fraction
        }

        /// The final downward crossing, not an initial period below target before lingering exposure
        /// drives the curve up again.
        func minutes(toTolerance target: Double) -> Double? {
            let percent = target * 100
            guard let lastAbove = levels.lastIndex(where: { $0 > percent }) else { return 0 }
            if lastAbove + 1 < levels.count {
                let a = levels[lastAbove]
                let b = levels[lastAbove + 1]
                return (Double(lastAbove) + (a - percent) / (a - b)) * stepMinutes
            }
            guard let terminalLayers, let beyond = ToleranceRecovery.minutes(
                toTolerance: target, layers: terminalLayers, occupancy: occupancy, occupancyCap: occupancyCap,
            ) else { return nil }
            return replayMinutes + beyond
        }
    }

    /// A class's forward projection under its My Meds schedule.
    nonisolated struct ToleranceProjection: Sendable {
        /// What the projected curve does by the end of the window.
        enum Outcome: Sendable, Equatable {
            /// It holds steady near `percent` from `atMinutes` on, over several schedule cycles.
            case settles(percent: Double, atMinutes: Double)
            /// It has not settled, and climbs at the end of the window.
            case rising
            /// It has not settled, and comes down at the end of the window.
            case falling
        }

        /// The projected curve from `now` across ``projectionHorizonMinutes``, with the scheduled doses
        /// kept coming. The chart clips it to its own window.
        let points: [ProjectionPoint]
        let outcome: Outcome

        /// The level the curve settles near (percent), when it settles inside the window.
        var settlesPercent: Double? {
            if case let .settles(percent, _) = outcome { percent } else { nil }
        }

        /// Minutes from `now` by which the curve has settled, when it does — the chart span reaches this
        /// so the settling is on screen.
        var settleMinutes: Double? {
            if case let .settles(_, minutes) = outcome { minutes } else { nil }
        }
    }
}
