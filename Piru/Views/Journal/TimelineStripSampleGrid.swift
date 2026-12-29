import SwiftUI

/// The moments one slice's curves are sampled at, with each one's height in
/// the slice: denser where the time map is stretched, ascending by `y`.
struct StripSampleGrid {
    let samples: [(t: Date, y: CGFloat)]

    /// The grid over `[bottomTime, topTime]`, walking the time map's
    /// segments (`mapTimes`, its breakpoints) clipped to the slice. `nil`
    /// when the map has no breakpoints.
    init?(from bottomTime: Date, to topTime: Date, mapTimes: [Date], localY: (Date) -> CGFloat) {
        guard !mapTimes.isEmpty else { return nil }
        var grid: [(t: Date, y: CGFloat)] = []
        var segStart = bottomTime
        while segStart < topTime {
            var lo = 0
            var hi = mapTimes.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if mapTimes[mid] <= segStart { lo = mid } else { hi = mid }
            }
            let segEnd = min(mapTimes[hi], topTime)
            // A slice running past the map's last breakpoint has nothing
            // left to sample, and would otherwise never advance.
            guard segEnd > segStart else { break }
            let h = localY(segStart) - localY(segEnd)
            let steps = max(2, Int(h / 3))
            let span = segEnd.timeIntervalSince(segStart)
            for s in 0 ..< steps {
                let t = segStart.addingTimeInterval(span * Double(s) / Double(steps))
                grid.append((t: t, y: localY(t)))
            }
            segStart = segEnd
        }
        grid.append((t: topTime, y: localY(topTime)))
        grid.sort { $0.y < $1.y }
        samples = grid
    }

    /// A curve's points from its value at each sample (`values`, parallel to
    /// ``samples``, as shares of the lane), clamped to the lane, with each
    /// sample's stroke phase when `phases` is given.
    ///
    /// Leading and trailing zero runs are dropped, one zero point kept at
    /// each end so the curve still lands on the axis. Otherwise a curve's
    /// silent stretch before its dose draws as a colored line down the axis.
    func points(_ values: [Double], phases: [TimelineCurvePhase?]? = nil) -> [TimelineDayLayout.CurvePoint] {
        let points = values.indices.map { i in
            TimelineDayLayout.CurvePoint(y: samples[i].y, v: min(values[i], 1), phase: phases?[i])
        }
        guard let first = points.firstIndex(where: { $0.v > 0 }),
              let last = points.lastIndex(where: { $0.v > 0 }) else { return [] }
        return Array(points[max(first - 1, 0) ... min(last + 1, points.count - 1)])
    }

    /// How far into the lane the widest curve reaches at `y`, `0…1` — what a
    /// mark placed there has to clear. Points bracketing `y` are interpolated,
    /// so a mark between two samples reads the curve at its own height.
    static func curveFraction(at y: CGFloat, series: [TimelineDayLayout.CurveSeries]) -> Double {
        var widest = 0.0
        for curve in series {
            let points = curve.points
            guard let upper = points.firstIndex(where: { $0.y >= y }) else { continue }
            guard upper > 0 else {
                widest = max(widest, points[0].y == y ? points[0].v : 0)
                continue
            }
            let a = points[upper - 1]
            let b = points[upper]
            let span = b.y - a.y
            let f = span > 0 ? Double((y - a.y) / span) : 0
            widest = max(widest, a.v + (b.v - a.v) * f)
        }
        return widest
    }
}
