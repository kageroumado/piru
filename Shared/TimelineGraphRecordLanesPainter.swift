import SwiftUI

/// Draws the lanes of what was recorded under the effect curves: the Shulgin
/// ratings the notes carry, then heart rate and blood pressure. Both share the
/// curves' time axis, so they pan, zoom and scrub with them.
struct TimelineGraphRecordLanesPainter {
    let plot: TimelineGraphPlot
    /// The whole canvas, which labels are measured in.
    let size: CGSize
    let earliestDose: Date
    let noteMarkers: [NoteMarker]
    let vitals: SessionVitals?
    /// Height of the vitals lane's drawable strip.
    let vitalsBandHeight: CGFloat
    /// Vertical space the Shulgin lane takes above the vitals lane, or 0.
    let shulginLaneTotal: CGFloat
    let currentTime: Date
    let showNowIndicator: Bool
    /// Set while scrubbing: the heart-rate dot then follows the scrub rule.
    let scrubX: CGFloat?

    /// Lane colors (shared with the entry-row chips via ``VitalsPalette``).
    private static let hrColor = VitalsPalette.heart
    private static let bpColor = VitalsPalette.bloodPressure
    /// bpm guide spacings, finest first; ``bpmGuides(axis:plotHeight:)`` takes the
    /// finest whose lines sit at least ``bpmGuideMinSpacing`` apart.
    nonisolated static let bpmGuideSteps: [Double] = [10, 20, 25, 50, 100]
    nonisolated static let bpmGuideMinSpacing: CGFloat = 12
    /// Clear space kept on each side of a drawn blood-pressure label.
    private static let bpLabelGap: CGFloat = 6

    /// The bpm values the heart-rate lane labels: every multiple of the finest step
    /// in ``bpmGuideSteps`` that keeps neighbors ``bpmGuideMinSpacing`` apart on a
    /// plot `plotHeight` tall, from the axis floor to its top. Round values on one
    /// ladder, so sessions with similar rates carry the same ticks.
    nonisolated static func bpmGuides(axis: ClosedRange<Double>, plotHeight: CGFloat) -> [Double] {
        let span = axis.upperBound - axis.lowerBound
        guard span > 0, plotHeight > 0 else { return [] }
        let step = bpmGuideSteps.first { CGFloat($0 / span) * plotHeight >= bpmGuideMinSpacing }
            ?? bpmGuideSteps[bpmGuideSteps.count - 1]
        var guides: [Double] = []
        var value = (axis.lowerBound / step).rounded(.up) * step
        while value <= axis.upperBound {
            guides.append(value)
            value += step
        }
        return guides
    }

    /// A lane's caption, in the row above the lane: lowercased, since it reads
    /// as an axis caption rather than a title.
    private static let laneCaptionFont = Font.system(size: 11, weight: .semibold, design: .rounded)
    /// The intensity lane's two end labels.
    private static let shulginScaleFont = Font.system(size: 12, weight: .medium, design: .rounded)

    /// The y of a lane's caption row center, for a lane whose band starts at `bandTop`.
    nonisolated static func laneCaptionCenterY(bandTop: CGFloat) -> CGFloat {
        bandTop - GraphMetrics.laneCaption / 2
    }

    /// The Shulgin lane: each rated note's level (± … ++++) as a faint step line
    /// held until the next rated note, with a dot at every rating. A record of
    /// what was felt when — it shares the time axis, so it pans and zooms with
    /// the curves. Captioned "intensity" in the row above it; its two end labels
    /// sit at the leading edge, and the line breaks around them.
    func drawShulginLane(in context: GraphicsContext) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphInset = plot.inset
        let graphWidth = plot.width
        let graphTop = plot.top
        let graphHeight = plot.height
        let rated = noteMarkers
            .compactMap { marker -> (minute: Double, level: Int)? in
                guard let level = marker.shulgin else { return nil }
                return (marker.timestamp.timeIntervalSince(earliestDose) / 60, level)
            }
            .sorted { $0.minute < $1.minute }
        guard !rated.isEmpty, visibleSpan > 0 else { return }
        let bandTop = graphTop + graphHeight + GraphMetrics.shulginLaneGap + GraphMetrics.laneCaption
        let laneHeight = GraphMetrics.shulginLane
        let rect = CGRect(x: graphInset, y: bandTop, width: graphWidth, height: laneHeight)
        context.fill(Path(roundedRect: rect, cornerRadius: 7), with: .color(Color.accentColor.opacity(0.06)))

        let caption = context.resolve(
            Text(verbatim: String(localized: "Intensity").lowercased())
                .font(Self.laneCaptionFont).foregroundStyle(.secondary),
        )
        context.draw(caption, at: CGPoint(x: graphInset + 2, y: Self.laneCaptionCenterY(bandTop: bandTop)), anchor: .leading)

        let top = context.resolve(Text(verbatim: "++++").font(Self.shulginScaleFont).foregroundStyle(.secondary))
        let bottom = context.resolve(Text(verbatim: "±").font(Self.shulginScaleFont).foregroundStyle(.secondary))
        let topSize = top.measure(in: size), bottomSize = bottom.measure(in: size)
        let topFrame = CGRect(x: graphInset + 4, y: bandTop + 1, width: topSize.width, height: topSize.height)
        let bottomFrame = CGRect(
            x: graphInset + 4, y: bandTop + laneHeight - 1 - bottomSize.height,
            width: bottomSize.width, height: bottomSize.height,
        )
        context.draw(top, in: topFrame)
        context.draw(bottom, in: bottomFrame)

        let plotTop = bandTop + 7
        let plotHeight = laneHeight - 14
        func x(_ minute: Double) -> CGFloat {
            graphInset + CGFloat((minute - visibleStart) / visibleSpan) * graphWidth
        }
        func y(_ level: Int) -> CGFloat {
            plotTop + (1 - CGFloat(level) / 4) * plotHeight
        }
        var lineContext = context
        for frame in [topFrame, bottomFrame] {
            lineContext.clip(to: Path(frame.insetBy(dx: -3, dy: -1)), options: .inverse)
        }
        let right = graphInset + graphWidth
        var step = Path()
        for (index, point) in rated.enumerated() {
            let startX = min(max(x(point.minute), graphInset), right)
            let endMinute = index + 1 < rated.count ? rated[index + 1].minute : visibleStart + visibleSpan
            let endX = min(max(x(endMinute), graphInset), right)
            guard endX > startX else { continue }
            step.move(to: CGPoint(x: startX, y: y(point.level)))
            step.addLine(to: CGPoint(x: endX, y: y(point.level)))
            if index + 1 < rated.count {
                step.addLine(to: CGPoint(x: endX, y: y(rated[index + 1].level)))
            }
        }
        lineContext.stroke(step, with: .color(Color.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        for point in rated {
            let px = x(point.minute)
            guard px >= graphInset - 3, px <= right + 3 else { continue }
            let dot = Path(ellipseIn: CGRect(x: px - 3, y: y(point.level) - 3, width: 6, height: 6))
            lineContext.fill(dot, with: .color(Color.accentColor))
            lineContext.stroke(dot, with: .color(.white.opacity(0.85)), lineWidth: 1)
        }
    }

    /// The top of the vitals lane's tinted band.
    private var vitalsBandTop: CGFloat {
        plot.top + plot.height + shulginLaneTotal + GraphMetrics.vitalsBandGap + GraphMetrics.laneCaption
    }

    /// The faint framed strip the vitals trace sits in. Drawn before the now-line
    /// so both the rule and the HR trace layer on top of it.
    func drawVitalsBackdrop(in context: GraphicsContext) {
        let rect = CGRect(x: plot.inset, y: vitalsBandTop, width: plot.width, height: vitalsBandHeight)
        context.fill(Path(roundedRect: rect, cornerRadius: 9), with: .color(Self.hrColor.opacity(0.06)))
        if vitals?.hasBloodPressure == true {
            let row = Self.bloodPressureRowRect(band: rect)
            context.fill(Path(roundedRect: row, cornerRadius: 6), with: .color(Self.bpColor.opacity(0.06)))
        }
    }

    /// The blood-pressure row under the heart-rate band `band`.
    nonisolated static func bloodPressureRowRect(band: CGRect) -> CGRect {
        CGRect(
            x: band.minX, y: band.maxY + GraphMetrics.bloodPressureRowGap,
            width: band.width, height: GraphMetrics.bloodPressureRow,
        )
    }

    /// Where a blood-pressure reading's label goes in its row: right of its marker,
    /// else left of it. The first side that stays inside `row` and clear of
    /// everything in `taken` wins; nil when neither is, and the marker stands
    /// unlabeled.
    nonisolated static func bloodPressureLabelFrame(
        markerX: CGFloat, labelSize: CGSize, row: CGRect, taken: [CGRect],
    ) -> CGRect? {
        let originY = row.midY - labelSize.height / 2
        for originX in [markerX + 5, markerX - 5 - labelSize.width] {
            let frame = CGRect(x: originX, y: originY, width: labelSize.width, height: labelSize.height)
            guard row.contains(frame), !taken.contains(where: { $0.intersects(frame) }) else { continue }
            return frame
        }
        return nil
    }

    /// The companion cardio lane: HR as a min–max envelope + mean line on a
    /// labeled bpm scale, and under it a row of blood-pressure readings as labeled
    /// markers at their times, on no vertical scale. Shares the effect graph's time
    /// axis, so it pans / zooms / scrubs in lockstep; the bpm scale spans the whole
    /// session.
    func drawVitalsLane(in context: GraphicsContext, vitals: SessionVitals) {
        let visibleStart = plot.visibleStart
        let visibleSpan = plot.visibleSpan
        let graphInset = plot.inset
        let graphWidth = plot.width
        let earliest = earliestDose
        let visEnd = visibleStart + visibleSpan
        let bandTop = vitalsBandTop
        let band = CGRect(x: graphInset, y: bandTop, width: graphWidth, height: vitalsBandHeight)
        let plotTop = bandTop + 6
        let plotH = vitalsBandHeight - 10
        func x(_ minute: Double) -> CGFloat {
            graphInset + CGFloat((minute - visibleStart) / visibleSpan) * graphWidth
        }

        // The heart-rate caption in the row above the band, in the color of the line.
        let captionY = Self.laneCaptionCenterY(bandTop: bandTop)
        let hrCaption = context.resolve(
            Text(verbatim: String(localized: "Heart rate").lowercased()).font(Self.laneCaptionFont).foregroundStyle(Self.hrColor),
        )
        context.draw(hrCaption, at: CGPoint(x: graphInset + 2, y: captionY), anchor: .leading)
        if vitals.hasBloodPressure {
            drawBloodPressureRow(
                context: context, readings: vitals.bloodPressure,
                row: Self.bloodPressureRowRect(band: band), x: { x($0.timeIntervalSince(earliest) / 60) },
            )
        }

        // Heart rate comes pre-bucketed in absolute time (see ``HeartRateTrace``):
        // panning only moves the same points sideways, and the axis spans the whole
        // series, so nothing here changes shape while the graph moves.
        let trace = vitals.heartRateTrace
        guard let axis = trace.axis, let level = trace.level(forVisibleSpan: visibleSpan * 60) else { return }
        let lo = axis.lowerBound, hi = axis.upperBound
        let earliestTime = earliest.timeIntervalSinceReferenceDate
        func xTime(_ time: TimeInterval) -> CGFloat {
            x((time - earliestTime) / 60)
        }
        // Unclamped: every point lies inside the axis by construction, and a Bézier
        // control point outside it must stay where it is or the stroke would leave
        // the curve the dot reads.
        func yH(_ bpm: Double) -> CGFloat {
            plotTop + (1 - CGFloat((bpm - lo) / (hi - lo))) * plotH
        }

        // bpm guide lines on round values, each labeled at the left inset and
        // centered on its line; the top one carries the unit. The heart-rate line
        // breaks around the labels, so no number is struck through.
        let guideFont = Font.system(size: 8, weight: .medium, design: .rounded).monospacedDigit()
        let guides = Self.bpmGuides(axis: axis, plotHeight: plotH)
        var guideLabelFrames: [CGRect] = []
        for guide in guides {
            let gy = yH(guide)
            let text = guide == guides.last ? String(localized: "\(Int(guide)) bpm") : "\(Int(guide))"
            let tick = context.resolve(
                Text(verbatim: text).font(guideFont).foregroundStyle(Self.hrColor.legibleOpacity(0.8)),
            )
            let tickSize = tick.measure(in: size)
            let tickY = min(max(gy - tickSize.height / 2, bandTop + 1), band.maxY - 1 - tickSize.height)
            let tickFrame = CGRect(x: graphInset + 3, y: tickY, width: tickSize.width, height: tickSize.height)
            var line = Path()
            line.move(to: CGPoint(x: tickFrame.maxX + 3, y: gy))
            line.addLine(to: CGPoint(x: graphInset + graphWidth, y: gy))
            context.stroke(line, with: .color(.secondary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.5, dash: [1, 4]))
            context.draw(tick, in: tickFrame)
            guideLabelFrames.append(tickFrame)
        }
        var traceContext = context
        for frame in guideLabelFrames {
            let clear = CGRect(x: graphInset - 2, y: frame.minY - 1, width: frame.maxX + 2 - (graphInset - 2), height: frame.height + 2)
            traceContext.clip(to: Path(clear), options: .inverse)
        }

        // Each run: the min–max envelope, then the mean as the monotone cubic the
        // trace's tangents describe. Only the stretch overlapping the visible window
        // is built (plus one point either side, so the stroke enters and leaves the
        // plot column rather than stopping short of its edge).
        let visibleStartTime = earliestTime + visibleStart * 60
        let visibleEndTime = earliestTime + visEnd * 60
        for run in level.runs {
            guard let first = run.first, let last = run.last,
                  last.time >= visibleStartTime - level.bucket,
                  first.time <= visibleEndTime + level.bucket
            else { continue }
            if run.count == 1 {
                let p = CGPoint(x: xTime(first.time), y: yH(first.mean))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(Self.hrColor))
                continue
            }
            let lower = run.lastIndex(where: { $0.time <= visibleStartTime }) ?? 0
            let upper = run.firstIndex(where: { $0.time >= visibleEndTime }) ?? run.count - 1
            guard upper > lower else { continue }
            let slice = run[lower ... upper]

            var envelope = Path()
            envelope.move(to: CGPoint(x: xTime(run[lower].time), y: yH(run[lower].high)))
            for point in slice.dropFirst() {
                envelope.addLine(to: CGPoint(x: xTime(point.time), y: yH(point.high)))
            }
            for point in slice.reversed() {
                envelope.addLine(to: CGPoint(x: xTime(point.time), y: yH(point.low)))
            }
            envelope.closeSubpath()
            traceContext.fill(envelope, with: .color(Self.hrColor.opacity(0.16)))

            var mean = Path()
            mean.move(to: CGPoint(x: xTime(run[lower].time), y: yH(run[lower].mean)))
            for i in lower ..< upper {
                let a = run[i], b = run[i + 1]
                let third = (b.time - a.time) / 3
                mean.addCurve(
                    to: CGPoint(x: xTime(b.time), y: yH(b.mean)),
                    control1: CGPoint(x: xTime(a.time + third), y: yH(a.mean + a.slope * third)),
                    control2: CGPoint(x: xTime(b.time - third), y: yH(b.mean - b.slope * third)),
                )
            }
            traceContext.stroke(mean, with: .color(Self.hrColor), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }

        // The HR dot. While scrubbing it sits on the stroked curve under the rule
        // (its bpm rides in the SwiftUI callout above, read from the same curve),
        // and disappears where there is no reading to sit on. At rest it marks the
        // newest reading, at that reading's own time, while that reading is recent.
        let marker: (time: TimeInterval, bpm: Double)?
        if let sx = scrubX {
            let minute = visibleStart + Double((min(max(sx, graphInset), graphInset + graphWidth) - graphInset) / graphWidth) * visibleSpan
            let time = earliestTime + minute * 60
            marker = HeartRateTrace.bpm(at: time, in: level).map { (time, $0) }
        } else if showNowIndicator {
            marker = trace.latestPoint(asOf: currentTime, visibleSpan: visibleSpan * 60).map { ($0.time, $0.mean) }
        } else {
            marker = nil
        }
        if let marker, marker.time >= visibleStartTime, marker.time <= visibleEndTime {
            let cx = xTime(marker.time), cy = yH(marker.bpm)
            let dot = CGRect(x: cx - 3, y: cy - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: dot), with: .color(Self.hrColor))
            context.stroke(Path(ellipseIn: dot), with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
    }

    /// The blood-pressure row: each reading as a marker at its time with its
    /// "129/83 mmHg" label beside it, and the row's caption at the trailing edge
    /// where no marker sits (else the leading edge, else none: the labels carry the
    /// unit). Every marker is drawn; a label that would overlap the caption, another
    /// marker or a placed label is left off, the newest reading placed first.
    private func drawBloodPressureRow(
        context: GraphicsContext, readings: [BloodPressureReading],
        row: CGRect, x: (Date) -> CGFloat,
    ) {
        let markers = readings
            .map { (reading: $0, x: x($0.date)) }
            .filter { $0.x >= row.minX - 3 && $0.x <= row.maxX + 3 }
        let markerFrames = markers.map { CGRect(x: $0.x - 3, y: row.midY - 3, width: 6, height: 6) }
        var taken = markerFrames

        let caption = context.resolve(
            Text(verbatim: String(localized: "Blood pressure").lowercased()).font(Self.laneCaptionFont).foregroundStyle(Self.bpColor),
        )
        let captionSize = caption.measure(in: size)
        let captionY = row.midY - captionSize.height / 2
        let captionFrame = [row.maxX - 4 - captionSize.width, row.minX + 4]
            .map { CGRect(x: $0, y: captionY, width: captionSize.width, height: captionSize.height) }
            .first { frame in !markerFrames.contains { $0.insetBy(dx: -Self.bpLabelGap, dy: 0).intersects(frame) } }
        if let captionFrame {
            context.draw(caption, in: captionFrame)
            taken.append(captionFrame.insetBy(dx: -Self.bpLabelGap, dy: 0))
        }

        for frame in markerFrames {
            context.fill(Path(ellipseIn: frame), with: .color(Self.bpColor))
        }
        for index in markers.indices.reversed() {
            let marker = markers[index]
            let resolved = context.resolve(
                Text(verbatim: "\(Int(marker.reading.systolic))/\(Int(marker.reading.diastolic)) mmHg")
                    .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Self.bpColor),
            )
            guard let frame = Self.bloodPressureLabelFrame(
                markerX: marker.x, labelSize: resolved.measure(in: size), row: row,
                taken: taken.filter { $0 != markerFrames[index] },
            ) else { continue }
            context.draw(resolved, in: frame)
            taken.append(frame.insetBy(dx: -Self.bpLabelGap, dy: 0))
        }
    }
}
