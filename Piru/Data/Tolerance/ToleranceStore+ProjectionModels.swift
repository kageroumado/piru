extension ToleranceStore {
    /// One result per class, computed from the same journal snapshot. Only the
    /// scheduled comparison is optional. Cleared exposure still has a recovery curve.
    nonisolated struct Forecast: Sendable, Identifiable {
        let snapshot: ClassTolerance
        let recovery: RecoveryForecast
        let scheduled: ToleranceProjection?

        var id: ReceptorClasses.ReceptorClass { snapshot.receptorClass }
    }

    typealias Forecasts = [ReceptorClasses.ReceptorClass: Forecast]

    /// One sampled point of a projected curve: minutes from `now`, and the modeled level (percent,
    /// 0–100) at that point with the schedule's future doses included.
    nonisolated struct ProjectionPoint: Sendable, Hashable {
        let minutesFromNow: Double
        let percent: Double
    }

    /// Run the replay dynamics while a past exposure can still drive tolerance, then analytically
    /// decay the final layers once it has cleared. Percent values use the same gauge as the snapshot.
    nonisolated struct RecoveryForecast: Sendable {
        /// Once both curves are decaying, the lower of their two analytic tails bounds
        /// the contribution. A trail still driven at the horizon has no known tail.
        struct Decay: Sendable {
            let startMinutes: Double
            let layers: [ToleranceRecovery.Layer]
        }

        let levels: [Double]
        let stepMinutes: Double
        let tails: [Decay]
        let occupancy: Double
        let occupancyCap: Double?

        var peakPercent: Double { levels.max() ?? 0 }
        var replayMinutes: Double { Double(levels.count - 1) * stepMinutes }

        /// The class contains all the substance's contributors. Resample the shorter
        /// curve on the class grid, including any time it has already spent decaying.
        func capped(by whole: Self) -> Self {
            let bounded = whole.levels.enumerated().map { index, limit in
                Swift.min(percent(afterMinutes: Double(index) * stepMinutes), limit)
            }
            return Self(
                levels: bounded, stepMinutes: stepMinutes,
                tails: whole.tails.isEmpty ? [] : tails + whole.tails,
                occupancy: occupancy, occupancyCap: occupancyCap,
            )
        }

        func percent(afterMinutes minutes: Double) -> Double {
            let time = Swift.max(0, minutes)
            if time >= replayMinutes {
                guard let shift = tails.map({
                    ToleranceRecovery.shiftFactor(layers: $0.layers, afterMinutes: time - $0.startMinutes)
                }).min() else { return levels.last ?? 0 }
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
            // Each tail decreases monotonically, so the first to cross limits the pair.
            return tails.compactMap { tail in
                ToleranceRecovery.minutes(
                    toTolerance: target, layers: tail.layers, occupancy: occupancy, occupancyCap: occupancyCap,
                ).map { tail.startMinutes + $0 }
            }.min()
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
