import SwiftUI

/// Every effect state on the strip by dose time, with the longest effect
/// window among them: what a slice's milestones and the live edge's word
/// read, through the few states near them found by binary search, never the
/// whole log per slice.
struct StripEffectWindows {
    /// Ascending by dose time.
    private let statesByTime: [ActiveSubstanceState]
    /// The longest effect window (``window(of:)``) among ``statesByTime``, in
    /// seconds: a state ending inside a range started at most this long
    /// before it.
    private let longestWindowSeconds: TimeInterval

    init(states: [ActiveSubstanceState]) {
        statesByTime = states.sorted { $0.doseTimestamp < $1.doseTimestamp }
        longestWindowSeconds = states.map { Self.window(of: $0).duration }.max() ?? 0
    }

    /// The phase boundaries of a dose that is running alone, marked in the
    /// lane beside its own curve, for the slice `[bottomTime, topTime)`.
    /// `cardSpans` are the vertical extents of the slice's bubbles and
    /// envelopes, which a milestone label stays clear of.
    ///
    /// Single-substance by construction: with two curves in the lane a lone
    /// `↗` says nothing about which of them turned. A dose earns marks only
    /// while no other dose's effect window overlaps its own — stricter than
    /// "one dose in the slice", and looser in the case that matters: a morning
    /// dose whose curve has run out before the afternoon one lands still earns
    /// its own set, and so does the afternoon one.
    func milestones(
        from bottomTime: Date,
        to topTime: Date,
        localY: (Date) -> CGFloat,
        series: [TimelineDayLayout.CurveSeries],
        cardSpans: [(top: CGFloat, bottom: CGFloat)],
    ) -> [TimelineDayLayout.Milestone] {
        var wakePromoting: [String: Bool] = [:]
        func affectsSleep(_ name: String) -> Bool {
            let key = name.lowercased()
            if let cached = wakePromoting[key] { return cached }
            let category = SubstanceLibrary.lookup(name)?.category
            let resolved = category.map { SubstanceCategory.wakePromoting.contains($0) } ?? false
            wakePromoting[key] = resolved
            return resolved
        }

        var result: [TimelineDayLayout.Milestone] = []
        for state in states(endingAfter: bottomTime, startingBy: topTime) {
            let own = Self.window(of: state)
            guard own.end >= bottomTime, own.start <= topTime else { continue }
            let alone = !states(endingAfter: own.start, startingBy: own.end).contains { other in
                guard other.doseTimestamp != state.doseTimestamp || other.substanceName != state.substanceName else { return false }
                return Self.window(of: other).intersects(own)
            }
            guard alone else { continue }

            let doseKey = "\(state.substanceName)|\(Int(state.doseTimestamp.timeIntervalSince1970))"
            let sleep = affectsSleep(state.canonicalName)
            let moments: [(TimelineDayLayout.Milestone.Kind, Double)] = [
                (.comeup, state.onsetEndMinutes),
                (.peak, state.comeupEndMinutes),
                (.offset, state.peakEndMinutes),
                (.end, state.totalMinutes),
            ]
            for (kind, minutes) in moments {
                guard minutes > 0 else { continue }
                let t = state.doseTimestamp.addingTimeInterval(minutes * 60)
                guard t >= bottomTime, t < topTime else { continue }
                let y = localY(t)
                result.append(TimelineDayLayout.Milestone(
                    doseKey: doseKey,
                    kind: kind,
                    time: t,
                    y: y,
                    curveFraction: StripSampleGrid.curveFraction(at: y, series: series),
                    affectsSleep: sleep,
                    clearOfCards: TimelineMilestoneLane.clearOfCards(y: y, spans: cardSpans),
                ))
            }
        }
        return TimelineMilestoneLane.thinned(result)
    }

    /// The one dose whose effects are running at `now`, or `nil` while none
    /// or several are.
    func soleRunning(at now: Date) -> ActiveSubstanceState? {
        let running = states(endingAfter: now, startingBy: now).filter { state in
            let elapsed = now.timeIntervalSince(state.doseTimestamp) / 60
            return elapsed >= 0 && elapsed <= state.totalMinutes
        }
        guard running.count == 1 else { return nil }
        return running.first
    }

    /// Where these states first differ from `previous`'s: `from`, the
    /// earliest dose time past the run of states both share in order
    /// (`.distantFuture` when neither has more), and `window`, the longer of
    /// the two longest windows. A slice whose newest moment is earlier than
    /// `from` by more than `window` reads the same states in both.
    func change(since previous: StripEffectWindows) -> (from: Date, window: TimeInterval) {
        var same = 0
        let shared = min(statesByTime.count, previous.statesByTime.count)
        while same < shared, statesByTime[same] == previous.statesByTime[same] {
            same += 1
        }
        var changedFrom = Date.distantFuture
        if same < statesByTime.count {
            changedFrom = min(changedFrom, statesByTime[same].doseTimestamp)
        }
        if same < previous.statesByTime.count {
            changedFrom = min(changedFrom, previous.statesByTime[same].doseTimestamp)
        }
        return (changedFrom, max(longestWindowSeconds, previous.longestWindowSeconds))
    }

    /// A state's effect window, as the milestones read it: from the dose to
    /// the end of its effects, a minute at the least.
    private static func window(of state: ActiveSubstanceState) -> DateInterval {
        DateInterval(start: state.doseTimestamp, duration: max(state.totalMinutes, 1) * 60)
    }

    /// The states that can overlap `[start, end]`: dosed by `end`, and no
    /// earlier than the longest window before `start`. A superset; callers
    /// test each one's own window.
    private func states(endingAfter start: Date, startingBy end: Date) -> ArraySlice<ActiveSubstanceState> {
        let from = start.addingTimeInterval(-longestWindowSeconds)
        let lower = statesByTime.partitioningIndex { $0.doseTimestamp >= from }
        let upper = statesByTime.partitioningIndex { $0.doseTimestamp > end }
        return lower < upper ? statesByTime[lower ..< upper] : []
    }
}
