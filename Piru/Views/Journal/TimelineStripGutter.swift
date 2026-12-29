import SwiftUI

/// What one slice's gutter and axis carry besides its bubbles: the hour
/// ruler, the row the live edge's word takes, and the axis-break marks.
enum StripGutter {
    /// A gridline for every hour of `[bottomTime, topTime]` that fits (≥8 pt
    /// apart; in a compressed gap they bunch). Labels go only on hours at the
    /// strip's scale, never inside one of `compressedRuns`, and thin out
    /// around the day tag (`reservedTop`), dose capsules, the "Now" tag at
    /// `nowY`, each other, and any label a displaced card has pushed out of
    /// time order.
    static func hourTicks(
        from bottomTime: Date,
        to topTime: Date,
        localY: (Date) -> CGFloat,
        mapHeight: CGFloat,
        reservedTop: CGFloat,
        groups: [TimelineDayLayout.CardGroup],
        nowY: CGFloat?,
        compressedRuns: ArraySlice<DateInterval>,
    ) -> [TimelineDayLayout.HourTick] {
        let calendar = Calendar.current
        guard var t = calendar.dateInterval(of: .hour, for: bottomTime)?.end else { return [] }

        let labels = groups.map { (time: $0.representativeTime, y: $0.timeY) }
        let visibleDoseYs = groups.filter(\.showsTimeLabel).map(\.labelY)
        let labelHalf = TimelineGutterLabels.hourLabelHeight / 2
        let labelSpacing = TimelineGutterLabels.hourLabelHeight + TimelineGutterLabels.gap
        var ticks: [TimelineDayLayout.HourTick] = []
        var lastTickY: CGFloat = .infinity
        var lastLabelY: CGFloat = .infinity
        while t <= topTime {
            let y = localY(t)
            defer { t = t.addingTimeInterval(3_600) }
            guard y >= 6, y <= mapHeight - 6, lastTickY - y >= 8 else { continue }
            lastTickY = y
            let ordered = labels.allSatisfy { label in
                label.time < t ? label.y > y - 4 : label.y < y + 4
            }
            // Inside a squeezed stretch the hours are not at the strip's scale:
            // they keep their gridlines, and the axis break says why.
            let squeezed = compressedRuns.contains { $0.start < t && t < $0.end }
            let labelFits = y >= labelHalf && y <= mapHeight - labelHalf
                && !squeezed
                && ordered
                && TimelineGutterLabels.hourLabelFits(y: y, doseYs: visibleDoseYs, nowY: nowY, reservedTop: reservedTop)
                && lastLabelY - y >= labelSpacing
            if labelFits {
                ticks.append(TimelineDayLayout.HourTick(id: t, y: y, label: TimelineHourMark.label(for: t)))
                lastLabelY = y
            } else {
                ticks.append(TimelineDayLayout.HourTick(id: t, y: y, label: nil))
            }
        }
        return ticks
    }

    /// The row under the "Now" tag at `nowY` where the gutter names the one
    /// dose running, or `nil` when it would fall off the slice's
    /// `mapHeight` or onto a row an hour label or a dose capsule already
    /// holds. The word is a courtesy on a crowded strip, so it yields rather
    /// than overprints.
    static func wordStateY(
        nowY: CGFloat,
        hourTicks: [TimelineDayLayout.HourTick],
        groups: [TimelineDayLayout.CardGroup],
        mapHeight: CGFloat,
    ) -> CGFloat? {
        let height = TimelineGutterLabels.hourLabelHeight
        let y = nowY + (TimelineGutterLabels.nowLabelHeight + height) / 2 + TimelineGutterLabels.gap
        guard y <= mapHeight - height / 2 else { return nil }
        let frame = TimelineGutterLabels.Frame(center: y, height: height)
        let occupied = hourTicks.filter { $0.label != nil }.map(\.y)
            + groups.filter(\.showsTimeLabel).map(\.labelY)
        guard occupied.allSatisfy({
            !frame.collides(with: TimelineGutterLabels.Frame(center: $0, height: height))
        }) else { return nil }
        return y
    }

    /// The axis-break marks for one slice: each compressed run's middle, in
    /// slice coordinates, where it lies between `top` (below the day tag) and
    /// `bottom`.
    static func compressionMarks(
        runs: some Sequence<DateInterval>, localY: (Date) -> CGFloat, from top: CGFloat, to bottom: CGFloat,
    ) -> [CGFloat] {
        runs.compactMap { run in
            let y = (localY(run.start) + localY(run.end)) / 2
            return y > top && y < bottom ? y : nil
        }
    }
}
