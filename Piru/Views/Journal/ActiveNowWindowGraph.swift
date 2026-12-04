import SwiftData
import SwiftUI

/// The Active Now card's graph: one window of the **continuous timeline**,
/// spanning every currently-active dose — from shortly before the earliest one
/// to the end of the last curve. Time is continuous here: curves from earlier
/// sessions flow into the window instead of being cut at a session seam.
///
/// Rendered as a single evaluated ``TimelineWindowEvaluator/WindowPlot`` in one
/// `Canvas`, with wall-clock hour gridlines, a heavier midnight boundary,
/// baseline dose ticks, and the accent now-marker. Evaluation and memoization
/// ride ``TimelineWindowModel`` — the same curve math as the session graphs
/// (``TimelineCurveModel``), so the two can never disagree.
struct ActiveNowWindowGraph: View {
    let entries: [DoseEntry]
    let colors: [SubstanceColor]
    /// The live states (from ``ActiveSessionManager``) — they bound the window.
    let states: [ActiveSubstanceState]
    /// The minute tick from the host's `TimelineView` — drives the now-marker
    /// and (via hour rounding) the window's slow forward growth.
    let now: Date
    var height: CGFloat = 150

    @State private var model = TimelineWindowModel()

    /// Snapshot input window: no curve outlives 48 h,
    /// so 72 h of doses provably covers everything that can reach the window.
    private static let inputWindow: TimeInterval = 72 * 3_600
    private static let labelBand: CGFloat = 16

    /// Re-request identity for the window's evaluation: the window
    /// plus the model's snapshot revision, so a newly logged dose re-fires the
    /// request (which then no-ops on a memo hit).
    private struct PlotID: Hashable {
        let start: Date
        let end: Date
        let revision: Int
    }

    /// Content fingerprint of the snapshot inputs — drives the rebuild task on
    /// edits, not just adds/removes (mirrors the Journal's signatures).
    private var signature: Int {
        var hasher = Hasher()
        let cutoff = Date.now.addingTimeInterval(-Self.inputWindow)
        for entry in entries {
            guard entry.timestamp >= cutoff else { break }
            hasher.combine(entry.timestamp)
            hasher.combine(entry.substance)
            hasher.combine(entry.amount)
            hasher.combine(entry.unit)
            hasher.combine(entry.route)
            hasher.combine(entry.isBackgroundMed)
            hasher.combine(entry.mealRaw)
        }
        for color in colors {
            hasher.combine(color.substance)
            hasher.combine(color.tint)
        }
        return hasher.finalize()
    }

    var body: some View {
        let (start, end) = window
        // A dose add/edit re-keys the window, so the memo misses until the
        // async rebuild + re-evaluation land. Fall back to the last published
        // plot — drawn time-remapped under the new chrome — so the graph never
        // blanks to bare axes while regenerating.
        let plot = model.plot(for: model.key(start: start, end: end)) ?? model.lastPlot
        Canvas { context, size in
            drawChrome(context: context, size: size, start: start, end: end)
            if let plot {
                drawCurves(plot: plot, context: context, size: size, start: start, end: end)
            }
            drawNowMarker(context: context, size: size, start: start, end: end)
        }
        .frame(height: height)
        .task(id: signature) {
            let cutoff = Date.now.addingTimeInterval(-Self.inputWindow)
            let recent = Array(entries.prefix { $0.timestamp >= cutoff })
            await model.rebuild(entries: recent, colors: colors)
        }
        .task(id: PlotID(start: start, end: end, revision: model.revision)) {
            await model.requestPlot(start: start, end: end, sampleCount: sampleCount(start: start, end: end))
        }
        // The hosting card's phase bar / header speak the graph's story; inside
        // the card button the canvas would only double-read.
        .accessibilityHidden(true)
    }

    // MARK: - Window

    /// The drawn window: the earliest active dose (with a little lead-in)
    /// through the end of the last *visible* curve, always covering at least an
    /// hour each side of now. Bounds are **hour-aligned** so the window — and
    /// with it the plot's memo key — is stable across the minute ticks, moving
    /// only when the clock crosses an hour or the dose set changes.
    ///
    /// The end comes from ``TimelineWindowEvaluator/visibleInterval(of:among:)``
    /// rather than the raw activity interval. Sizing on the raw one asks "when
    /// does this curve reach its own baseline", which for a small or long-acting
    /// dose beside a taller one is hours after it stopped being drawable — every
    /// curve flat on the axis by 9 PM while the axis ran to 6 AM. Both are pure
    /// functions of the dose set, so the hour-aligned bounds stay stable and the
    /// plot memo still keys the same way.
    private var window: (start: Date, end: Date) {
        let earliest = states.map(\.doseTimestamp).min() ?? now
        let latestEnd = states.map { TimelineWindowEvaluator.visibleInterval(of: $0, among: states).end }.max() ?? now
        let rawStart = min(earliest.addingTimeInterval(-30 * 60), now.addingTimeInterval(-3_600))
        let rawEnd = max(latestEnd, now.addingTimeInterval(3_600))
        return (hourFloor(rawStart), hourCeil(rawEnd))
    }

    /// One sample per ~3 minutes, bounded
    /// so a multi-day window can't balloon the evaluation.
    private func sampleCount(start: Date, end: Date) -> Int {
        let minutes = end.timeIntervalSince(start) / 60
        return min(361, max(121, Int(minutes / 3) + 1))
    }

    private func hourFloor(_ date: Date) -> Date {
        Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
    }

    private func hourCeil(_ date: Date) -> Date {
        let floor = hourFloor(date)
        return floor == date ? date : floor.addingTimeInterval(3_600)
    }

    /// Wall-clock hours between axis labels, a fixed step per span so the band
    /// holds ~4–6 evenly spaced labels at card width.
    static func labelStepHours(spanHours: Double) -> Int {
        switch spanHours {
        case ..<7: 1
        case ..<13: 2
        case ..<25: 4
        default: 6
        }
    }

    // MARK: - Axis chrome

    private func drawChrome(context: GraphicsContext, size: CGSize, start: Date, end: Date) {
        let baselineY = size.height - Self.labelBand
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return }

        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: baselineY))
        baseline.addLine(to: CGPoint(x: size.width, y: baselineY))
        context.stroke(baseline, with: .color(Theme.secondaryLabel.opacity(0.12)), lineWidth: 1)

        let calendar = Calendar.current
        let step = Self.labelStepHours(spanHours: span / 3_600)
        var mark = hourCeil(start)
        while mark <= end {
            defer { mark = mark.addingTimeInterval(3_600) }
            let hour = calendar.component(.hour, from: mark)
            guard hour % step == 0 else { continue }
            let x = size.width * CGFloat(mark.timeIntervalSince(start) / span)
            let isMidnight = hour == 0

            var line = Path()
            line.move(to: CGPoint(x: x, y: 2))
            line.addLine(to: CGPoint(x: x, y: baselineY))
            context.stroke(
                line,
                with: .color(Theme.secondaryLabel.opacity(isMidnight ? 0.4 : 0.14)),
                lineWidth: 1,
            )

            // The date at midnight (day boundary), the hour otherwise.
            let label = if isMidnight {
                Text(mark, format: .dateTime.day().month(.abbreviated))
                    .font(.caption2.weight(.semibold))
            } else {
                Text(mark, format: JournalClockFormat.hourStyle)
                    .font(.caption2)
            }
            let resolved = context.resolve(label.foregroundStyle(Theme.secondaryLabel))
            let textSize = resolved.measure(in: CGSize(width: 100, height: Self.labelBand))
            // A label that would not fit centered under its gridline is left off:
            // pushed inward it would sit off its hour and crowd its neighbor.
            guard x - textSize.width / 2 >= 0, x + textSize.width / 2 <= size.width else { continue }
            context.draw(
                resolved,
                at: CGPoint(x: x, y: baselineY + Self.labelBand / 2 + 1),
                anchor: .center,
            )
        }
    }

    // MARK: - Curves

    /// Draws `plot` mapped into the *drawn* window's time coordinates, not the
    /// plot's own: samples are evenly spaced across `plot.start…plot.end`, so
    /// each maps to `x = width × (sampleTime − start) / (end − start)`. For a
    /// fresh plot the two windows coincide and this is the identity mapping;
    /// for the stale fallback the curves land at their true wall-clock
    /// positions under the new chrome (clipped to the canvas, since `Canvas`
    /// itself doesn't clip drawing to its bounds).
    private func drawCurves(
        plot: TimelineWindowEvaluator.WindowPlot,
        context: GraphicsContext,
        size: CGSize,
        start: Date,
        end: Date,
    ) {
        var context = context
        context.clip(to: Path(CGRect(origin: .zero, size: size)))
        let baselineY = size.height - Self.labelBand
        let graphHeight = (baselineY - 4) * 0.92
        // Self-normalized: fill the height with the window's own tallest curve
        // (the session graphs' policy), never amplifying silence more than 20×.
        let yNorm = plot.peakValue > 0 ? min(1 / plot.peakValue, 20) : 1
        let sampleCount = plot.sampleCount
        let span = end.timeIntervalSince(start)
        let plotSpan = plot.end.timeIntervalSince(plot.start)
        guard sampleCount > 1, graphHeight > 0, span > 0, plotSpan > 0 else { return }

        func x(at time: Date) -> CGFloat {
            size.width * CGFloat(time.timeIntervalSince(start) / span)
        }

        for series in plot.series {
            let color = series.tint.color

            var points: [CGPoint] = []
            points.reserveCapacity(sampleCount)
            for (index, value) in series.values.enumerated() {
                let sampleTime = plot.start.addingTimeInterval(plotSpan * Double(index) / Double(sampleCount - 1))
                let y = baselineY - CGFloat(min(1, max(0, value * yNorm))) * graphHeight
                points.append(CGPoint(x: x(at: sampleTime), y: y))
            }

            var fill = Path()
            fill.move(to: CGPoint(x: points[0].x, y: baselineY))
            for point in points {
                fill.addLine(to: point)
            }
            fill.addLine(to: CGPoint(x: points[points.count - 1].x, y: baselineY))
            fill.closeSubpath()
            context.fill(fill, with: .color(color.opacity(0.16)))

            var stroke = Path()
            stroke.move(to: points[0])
            for point in points.dropFirst() {
                stroke.addLine(to: point)
            }
            context.stroke(stroke, with: .color(color.opacity(0.9)), lineWidth: 2)

            // Baseline ticks at each dose time — where the curve was fed.
            for doseTime in series.doseTimes {
                let tickX = x(at: doseTime)
                var tick = Path()
                tick.move(to: CGPoint(x: tickX, y: baselineY))
                tick.addLine(to: CGPoint(x: tickX, y: baselineY - 5))
                context.stroke(tick, with: .color(color.opacity(0.75)), lineWidth: 1.5)
            }
        }
    }

    // MARK: - Now marker

    private func drawNowMarker(context: GraphicsContext, size: CGSize, start: Date, end: Date) {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return }
        let x = size.width * CGFloat(min(max(now.timeIntervalSince(start) / span, 0), 1))
        let baselineY = size.height - Self.labelBand

        var line = Path()
        line.move(to: CGPoint(x: x, y: 7))
        line.addLine(to: CGPoint(x: x, y: baselineY))
        context.stroke(line, with: .color(Theme.accent.opacity(0.85)), lineWidth: 2)
        context.fill(
            Path(ellipseIn: CGRect(x: x - 2.5, y: 2, width: 5, height: 5)),
            with: .color(Theme.accent),
        )
    }
}
