import SwiftUI

// Metrics, stored preferences, and the model cache behind the timeline graph.
// None of this is the view itself, and every one of these types is read from
// outside it (Settings, the host cards, the export image, the widget).

/// Shared spacing scale for the timeline graph and its host views. One source of
/// truth so the canvas inset, card insets, and label bands stay in proportion
/// instead of drifting across five unrelated magic numbers.
enum GraphMetrics {
    /// Inset between the card edge and the drawn curves on the full graph.
    /// Sized so strokes and axis labels stay clear of the hosting card's
    /// rounded-corner arc — content drawn into that zone gets sliced.
    static let canvasInset: CGFloat = 14
    /// Inset on compact thumbnails — kept tight so small cards aren't eaten by padding.
    static let compactInset: CGFloat = 2
    /// Vertical breathing for the bordered chart host — the curves run flush to the
    /// side frame horizontally, but keep a small gap above/below so the peak and
    /// baseline don't jam the top label band and the origin line.
    static let chartFrameVInset: CGFloat = 8
    /// Height of the clock-time label band below the full graph.
    static let axisLabels: CGFloat = 16
    /// Height of the relative-hour label band above the full graph.
    static let topLabels: CGFloat = 12
    /// Resting height of the embedded full graph in day/entry detail.
    static let embedded: CGFloat = 168
    /// Enlarged (tapped-open) height for overlapping-curve days.
    static let enlarged: CGFloat = 320
    /// Height of the companion vitals (heart-rate) lane drawn below the effect
    /// curves, plus the gap separating it from them. Added to the canvas height
    /// only on the full graph when the session has heart-rate data, so the
    /// effect region keeps its normal size and the lane sits in the extra space.
    /// Grows with the enlarged graph so the trace gets more room too.
    static func vitalsBand(enlarged: Bool) -> CGFloat {
        enlarged ? 74 : 54
    }
    static let vitalsBandGap: CGFloat = 8
    /// The blood-pressure row under the heart-rate band: its readings as labeled
    /// markers at their times, on no vertical scale, plus the gap above it.
    nonisolated static let bloodPressureRow: CGFloat = 16
    nonisolated static let bloodPressureRowGap: CGFloat = 3
    static func vitalsBandTotal(enlarged: Bool, bloodPressure: Bool = false) -> CGFloat {
        vitalsBandGap + laneCaption + vitalsBand(enlarged: enlarged)
            + (bloodPressure ? bloodPressureRowGap + bloodPressureRow : 0)
    }
    /// Height of the caption row above each lane under the curves ("intensity",
    /// "heart rate", "blood pressure"), so no caption prints over a lane's marks.
    nonisolated static let laneCaption: CGFloat = 16
    /// Height of the Shulgin-rating step lane drawn under the effect curves
    /// (above the vitals lane when both are present), plus its gap and caption
    /// row. Added to the canvas only when a session note carries a rating.
    static let shulginLane: CGFloat = 40
    static let shulginLaneGap: CGFloat = 6
    static var shulginLaneTotal: CGFloat {
        shulginLaneGap + laneCaption + shulginLane
    }

    /// Timeline height. Overlapping-curve days use the fixed embedded/enlarged
    /// heights; lane-mode days grow with the lane count so each horizon strip
    /// keeps a readable minimum. Single source of truth for the day-detail
    /// section, the export image, and anywhere else that sizes the graph.
    static func graphHeight(
        enlarged: Bool, curveLaneCount: Int, markerLaneCount: Int,
        laneModeEnabled: Bool, laneModeThreshold: Int,
    ) -> CGFloat {
        let base = enlarged ? Self.enlarged : embedded
        let laneCount = curveLaneCount + markerLaneCount
        guard laneModeEnabled, laneCount >= laneModeThreshold else { return base }
        let axisOverhead: CGFloat = 40
        let ideal = CGFloat(curveLaneCount) * curveLaneHeight(enlarged: enlarged)
            + CGFloat(markerLaneCount) * markerLaneHeight + axisOverhead
        return max(base, min(ideal, enlarged ? 560 : 380))
    }

    /// Room a curve lane wants: enough for a Bateman hump to have a shape.
    static func curveLaneHeight(enlarged: Bool) -> CGFloat {
        enlarged ? 46 : 32
    }

    /// Room a pin-only lane wants — a name and a row of lollipops, neither of
    /// which needs vertical space to be read. Duration-less substances get their
    /// own labeled lane (better than an unlabelled cluster of dots at the graph's
    /// foot), but at a curve's share of the height a session with four of them
    /// spent most of the canvas on rows carrying two dots each.
    static let markerLaneHeight: CGFloat = 22
}

/// The defaults and bounds of the lane-mode ("small multiples") preference,
/// stored under `DefaultsKey.stackedLanesEnabled` and `.laneModeThreshold`. One
/// source of truth so the Settings UI, the host views that size the graph card,
/// and the graph's own gate all agree.
nonisolated enum LaneModeDefaults {
    static let enabledDefault = true
    static let thresholdDefault = 4
    /// Allowed stepper range — needs ≥2 distinct substances before lanes mean
    /// anything, and beyond ~8 the day is busy by any measure.
    static let thresholdRange = 2 ... 8
}

/// The defaults of the session graph's preferences. Expand Graph
/// (`DefaultsKey.sessionGraphEnlarged`) persists, so a user who prefers the
/// taller inline timeline keeps it across every session and launch; the session
/// toolbar toggle and the Journal settings toggle both write it.
nonisolated enum SessionGraphDefaults {
    static let enlargedDefault = false
    /// Session menu ▸ Show Everyone on Graph (`DefaultsKey.sessionGraphEveryone`):
    /// a shared session's graph draws the other people's curves beside the
    /// owner's. On until turned off: the graph is what marking someone in a
    /// session is for.
    static let everyoneDefault = true
}

/// How ``TimelineGraphView`` draws its time-driven now line
/// (``TimelineGraphView/timeDrivenNow``).
nonisolated struct NowLineStyle: Equatable {
    /// The line's color. White is the Live Activity's, on its black card.
    var color: Color = .white
    /// How tall the line is drawn, in points; the plot trims it to its own
    /// height. A plot taller than this is left with a line that stops short
    /// of its caps.
    var reach: CGFloat = 100
}

/// A session note placed on the graph's time axis. `shulgin` (0…4) feeds the
/// Shulgin step lane; `kind` picks the glyph.
struct NoteMarker: Hashable, Identifiable {
    let id: UUID
    let timestamp: Date
    let kind: SessionNote.Kind
    let shulgin: Int?
}

/// Process-wide cache of computed timeline geometry, keyed by curve inputs.
///
/// The PK-curve geometry is expensive to derive but identical for the same
/// doses, so we compute each once (off the main thread) and reuse it. This is
/// what makes re-scrolling the journal and returning from a day detail instant:
/// the value-typed ``TimelineGraphView/DerivedKey`` matches even though the
/// `ActiveSubstanceState` instances were rebuilt, so the lookup hits. Bounded
/// LRU so a long history doesn't grow it without limit.
@MainActor
final class TimelineModelCache {
    typealias Key = TimelineGraphView.DerivedKey
    typealias Derived = TimelineCurveModel.Derived

    static let shared = TimelineModelCache()

    private var store: [Key: Derived] = [:]
    private var order: [Key] = []
    private let limit = 120

    /// The compute running for each key not yet in ``store``. The journal's
    /// batch prewarm and each visible card's own load race for the same keys;
    /// the first to ask starts the one compute, and everyone else awaits it.
    /// Each task inserts its own result, so no waiter depends on the caller
    /// that started it.
    private var inFlight: [Key: Task<Derived, Never>] = [:]

    func cached(_ key: Key) -> Derived? {
        guard let hit = store[key] else { return nil }
        touch(key)
        return hit
    }

    /// Move a hit key to the most-recently-used end of `order`, so eviction
    /// drops the least recently read model.
    private func touch(_ key: Key) {
        guard order.last != key, let index = order.lastIndex(of: key) else { return }
        order.remove(at: index)
        order.append(key)
    }

    /// The model for `key`: the cached one, the one a running compute is making,
    /// or a new compute of `make` off the main actor at `priority`.
    func model(for key: Key, priority: TaskPriority, make: @escaping @Sendable () -> Derived) async -> Derived {
        if let hit = cached(key) { return hit }
        let task = inFlight[key] ?? start(key, priority: priority, after: nil, make: make)
        return await task.value
    }

    /// Off-main prewarm: compute and cache the ``TimelineCurveModel/Derived``
    /// geometry for a batch of dose sets, so the matching ``TimelineGraphView``
    /// cards later render as synchronous cache hits — `init` seeds its model from
    /// the cache, so there's no placeholder→graph flip and no per-card compute
    /// while scrolling. The journal calls this right after it (re)builds its
    /// day groups; sets already cached or computing are skipped, so a re-scroll
    /// costs nothing.
    ///
    /// The batch computes one set at a time in the order given: `inputs` arrive
    /// in display order, so the visible cards resolve first while later days
    /// are still computing.
    func prewarm(
        _ inputs: [(substances: [ActiveSubstanceState], markers: [DoseMarker])],
        stackRedoses: Bool,
        dayBounded: Bool,
    ) {
        let now = Date.now
        var previous: Task<Derived, Never>?
        for input in inputs where !input.substances.isEmpty || !input.markers.isEmpty {
            let key = Key(
                substances: input.substances, markers: input.markers,
                stackRedoses: stackRedoses, dayBounded: dayBounded,
            )
            guard store[key] == nil, inFlight[key] == nil else { continue }
            let substances = input.substances
            let markers = input.markers
            previous = start(key, priority: .utility, after: previous) {
                TimelineCurveModel.computeDerived(
                    substances: substances, markers: markers,
                    stackRedoses: stackRedoses, dayBounded: dayBounded, currentTime: now,
                )
            }
        }
    }

    func insert(_ value: Derived, for key: Key) {
        inFlight[key] = nil
        if store[key] == nil { order.append(key) } else { touch(key) }
        store[key] = value
        while order.count > limit {
            let evicted = order.removeFirst()
            store[evicted] = nil
        }
    }

    /// Starts the compute for `key` once `previous` has finished, and records it
    /// as the key's running compute.
    private func start(
        _ key: Key,
        priority: TaskPriority,
        after previous: Task<Derived, Never>?,
        make: @escaping @Sendable () -> Derived,
    ) -> Task<Derived, Never> {
        let task = Task(name: "Compute timeline model", priority: priority) {
            _ = await previous?.value
            let model = await Self.compute(make)
            insert(model, for: key)
            return model
        }
        inFlight[key] = task
        return task
    }

    @concurrent
    private nonisolated static func compute(_ make: @Sendable () -> Derived) async -> Derived {
        make()
    }
}
