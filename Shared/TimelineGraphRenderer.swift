import SwiftUI

/// The Canvas drawing engine behind ``TimelineGraphView``: a value snapshot of
/// everything drawing reads, rebuilt per body evaluation and never cached in
/// `@State`, so it always reflects the state being rendered. The view owns
/// state (zoom/pan/scrub, the derived-model cache plumbing, gestures) and
/// windowing math. One draw pass runs top to bottom through ``draw(in:size:geom:viewport:)``,
/// handing each layer to the painter that owns it: ``TimelineGraphAxisPainter``,
/// ``TimelineGraphCurvePainter``, ``TimelineGraphLanePainter``,
/// ``TimelineGraphRecordLanesPainter`` and ``TimelineGraphAnnotations``.
struct TimelineGraphRenderer {
    let substances: [ActiveSubstanceState]
    let markers: [DoseMarker]
    /// Session notes placed on the time axis; the rated ones also draw the
    /// Shulgin step lane. The tappable glyphs are SwiftUI overlays in the view.
    let noteMarkers: [NoteMarker]
    let derived: TimelineCurveModel.Derived
    let currentTime: Date
    let compact: Bool
    let stackRedoses: Bool
    let showNowIndicator: Bool
    let highlighted: String?
    let chartFrame: Bool
    let vitals: SessionVitals?
    let vitalsBandEnlarged: Bool
    /// Lane-mode gate, resolved by the view (it owns the AppStorage prefs).
    let laneMode: Bool
    /// Compact baseline + dose-dot gate, resolved by the view.
    let showCompactMarkers: Bool
    /// X position (canvas points) of the active scrub rule, or nil at rest —
    /// the one piece of view `@State` drawing reads (it suppresses the resting
    /// now-dots and draws the scrub rule).
    let scrubX: CGFloat?
    /// Whether the view draws phase milestones over the curves, resolved by the
    /// view (``TimelineGraphView/showsMilestones``). The relative-hour row
    /// yields wherever a milestone reaches up into it.
    var showsMilestones = false
    /// Whether each dose's dot drops a hairline to the curves' baseline
    /// (``TimelineGraphView/doseStems``).
    var doseStems = false

    /// The visible-window snapshot, computed by the view's windowing math.
    struct Viewport {
        let visibleStart: Double
        let visibleSpan: Double
        let totalSpan: Double
        let maxPanOffset: Double
    }

    var earliestDose: Date {
        derived.earliestDose
    }

    /// The curves' heights and what a scrub reads off them.
    private var curves: TimelineGraphCurves {
        TimelineGraphCurves(substances: substances, derived: derived, stackRedoses: stackRedoses)
    }

    /// Height reserved for time labels below the graph
    private var labelAreaHeight: CGFloat {
        compact ? 0 : GraphMetrics.axisLabels
    }

    /// Height reserved for relative time labels above the graph
    private var topLabelAreaHeight: CGFloat {
        compact ? 0 : GraphMetrics.topLabels
    }

    /// Whether the companion vitals lane is drawn — the full graph only, and only
    /// when the session actually has heart-rate samples (BP alone never draws it).
    var vitalsBandActive: Bool {
        guard !compact, let vitals, vitals.hasHeartRate else { return false }
        return true
    }

    /// Height of the vitals lane's drawable strip (grows when enlarged).
    private var vitalsBandHeight: CGFloat {
        GraphMetrics.vitalsBand(enlarged: vitalsBandEnlarged)
    }

    /// Vertical space the vitals lane consumes below the effect curves, or 0.
    var vitalsBandTotal: CGFloat {
        vitalsBandActive
            ? GraphMetrics.vitalsBandTotal(enlarged: vitalsBandEnlarged, bloodPressure: vitals?.hasBloodPressure == true)
            : 0
    }

    /// Whether the Shulgin-rating lane is drawn — the full graph only, and only
    /// when at least one note carries a rating.
    var shulginLaneActive: Bool {
        !compact && noteMarkers.contains { $0.shulgin != nil }
    }

    /// Vertical space the Shulgin lane consumes below the effect curves, or 0.
    var shulginLaneTotal: CGFloat {
        shulginLaneActive ? GraphMetrics.shulginLaneTotal : 0
    }

    /// Everything stacked under the effect curves: the Shulgin lane, then the
    /// vitals lane. The now-rule and scrub rule extend through all of it.
    var belowCurvesTotal: CGFloat {
        shulginLaneTotal + vitalsBandTotal
    }

    /// True when `currentTime` falls inside at least one curve's active window —
    /// i.e. the session is live *right now*. Worn-off fading only makes sense
    /// then: a fully historical day has no "now" on the axis to contrast
    /// against, so fading every curve would just wash the whole graph out.
    var hasActiveNow: Bool {
        guard showNowIndicator else { return false }
        return substances.contains { s in
            let elapsed = currentTime.timeIntervalSince(s.doseTimestamp) / 60
            return elapsed >= 0 && elapsed <= s.totalMinutes
        }
    }

    // MARK: - Geometry

    /// The drawable rectangle of the canvas, derived once from the view size so
    /// the `Canvas` closure, the pan/scrub gestures, and the callout overlay all
    /// map points ⇄ minutes through identical math.
    nonisolated struct GraphGeometry {
        let inset: CGFloat
        let top: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    func geometry(for size: CGSize) -> GraphGeometry {
        // The bordered chart runs flush to its side frame horizontally (no rounded
        // card corner to clear) but keeps a small vertical gap; every other host
        // uses a uniform inset.
        let hInset: CGFloat = compact ? GraphMetrics.compactInset : (chartFrame ? 0 : GraphMetrics.canvasInset)
        let vInset: CGFloat = compact ? GraphMetrics.compactInset : (chartFrame ? GraphMetrics.chartFrameVInset : GraphMetrics.canvasInset)
        return GraphGeometry(
            inset: hInset,
            top: vInset + topLabelAreaHeight,
            width: size.width - hInset * 2,
            // The effect-curve region excludes the companion vitals lane, which
            // sits in the extra height the host reserves below it (via
            // GraphMetrics.vitalsBandTotal), so the curves keep their normal size.
            height: size.height - labelAreaHeight - topLabelAreaHeight - vInset * 2 - belowCurvesTotal,
        )
    }

    // MARK: - Scrub inspection

    /// Every curve present at `global` minutes (since `earliestDose`), sorted
    /// strongest-first, as the canvas drew it.
    func scrubSamples(atMinute global: Double) -> [TimelineGraphCurves.ScrubSample] {
        curves.scrubSamples(atMinute: global)
    }

    /// "+2:15": hours and minutes since the first dose drawn.
    nonisolated static func scrubElapsed(atMinute global: Double) -> String {
        let minutes = max(0, Int(global.rounded(.down)))
        return "+\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    func scrubClockTime(atMinute global: Double) -> String {
        curves.clockTime(atMinute: global)
    }

    /// Heart rate (bpm) at a scrubbed minute-since-`earliestDose`, for the scrub
    /// callout: the value of the curve the vitals lane draws at this zoom, the same
    /// one its tracking dot reads. Nil in a gap between readings and outside them.
    func scrubHeartRate(atMinute minute: Double, visibleSpan: Double) -> Int? {
        guard vitalsBandActive, let trace = vitals?.heartRateTrace else { return nil }
        let date = earliestDose.addingTimeInterval(minute * 60)
        return trace.bpm(at: date, visibleSpan: visibleSpan * 60).map { Int($0.rounded()) }
    }

    /// Normalized height of the heavy-dose bound on this graph, memoized inputs
    /// only — see ``TimelineCurveModel/heavyThresholdHeight(substances:stackedGroups:stackRedoses:yNormalization:)``
    /// for when it is `nil` (which is most of the time, by design).
    var heavyThresholdHeight: Double? {
        guard !compact else { return nil }
        return TimelineCurveModel.heavyThresholdHeight(
            substances: substances,
            stackedGroups: derived.stackedGroups,
            stackRedoses: stackRedoses,
            yNormalization: derived.yNormalization,
        )
    }

    // MARK: - Milestones

    /// Font sizes and stack metrics shared by the view, which draws the
    /// milestones, and the relative-hour row, which steps around them.
    nonisolated enum MilestoneMetrics {
        static let glyphSize: CGFloat = 9
        static let labelSize: CGFloat = 9
        static let spacing: CGFloat = 1
        /// Glyph line plus label line plus the spacing between them.
        static let stackHeight: CGFloat = 23
        /// How far above its curve the stack's center sits.
        static let liftAboveCurve: CGFloat = 16
        /// Lowest center y, so the glyph never clips at the canvas top.
        static let minimumCenterY: CGFloat = 14
        /// A label's width per character at ``labelSize``, for placement
        /// before anything is drawn ("~10:10 PM" measures 49 pt).
        static let labelAdvance: CGFloat = 5.4
        /// The same for a Chinese, Japanese or Korean character ("下午", "오후"),
        /// which fills the full em.
        static let wideLabelAdvance: CGFloat = labelSize
        /// Clear space kept around a note glyph.
        static let noteClearance: CGFloat = 2
        /// Clear space kept between a milestone's time and its curve.
        static let labelClearance: CGFloat = 3
        /// Clear space kept between two milestones' times.
        static let timeGap: CGFloat = 3

        /// A clock time's estimated width, before anything is drawn.
        static func labelWidth(_ label: String) -> CGFloat {
            label.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x1100 && !$1.properties.isWhitespace ? wideLabelAdvance : labelAdvance) }
        }

        static func labelFont() -> Font {
            .system(size: labelSize, weight: .medium, design: .rounded).monospacedDigit()
        }
    }

    /// The note glyphs in the band above the curves.
    nonisolated enum NoteGlyphMetrics {
        static let size: CGFloat = 16

        static func centerY(geom: GraphGeometry) -> CGFloat {
            max(size / 2, geom.top - size / 2 - 1)
        }
    }

    /// Where a milestone's clock time is centered: under its glyph, slid
    /// sideways just enough to stay inside the plot when centering it there
    /// would run past either edge. The glyph keeps its moment.
    nonisolated static func milestoneLabelCenterX(_ x: CGFloat, labelWidth: CGFloat, geom: GraphGeometry) -> CGFloat {
        let lowest = geom.inset + labelWidth / 2
        let highest = geom.inset + geom.width - labelWidth / 2
        guard lowest <= highest else { return geom.inset + geom.width / 2 }
        return min(max(x, lowest), highest)
    }

    /// Every visible milestone, placed: the glyph at the height its own curve
    /// has there, the clock time under it. Empty unless ``showsMilestones``.
    func milestonePlacements(geom: GraphGeometry, visibleStart: Double, visibleSpan: Double) -> [TimelineGraphAnnotations.Placement] {
        milestonePlacements(in: annotations(geom: geom, visibleStart: visibleStart, visibleSpan: visibleSpan))
    }

    private func milestonePlacements(in annotations: TimelineGraphAnnotations) -> [TimelineGraphAnnotations.Placement] {
        showsMilestones ? annotations.milestonePlacements() : []
    }

    private func annotations(geom: GraphGeometry, visibleStart: Double, visibleSpan: Double) -> TimelineGraphAnnotations {
        TimelineGraphAnnotations(
            curves: curves, noteMarkers: noteMarkers, geom: geom,
            visibleStart: visibleStart, visibleSpan: visibleSpan,
        )
    }

    // MARK: - Canvas draw pass

    /// One dose marker's head on the full graph: where it hangs from the top
    /// of the plot, stepped down under near-simultaneous doses.
    private struct MarkerSlot {
        let marker: DoseMarker
        let x: CGFloat
        let cy: CGFloat
    }

    private enum MarkerMetrics {
        static let headRadius: CGFloat = 4
    }

    /// Paints every layer back to front: the axis and bands, the rules behind
    /// the curves, the curves, the marks on top of them, the lanes under them,
    /// then the labels.
    func draw(in context: GraphicsContext, size: CGSize, geom: GraphGeometry, viewport: Viewport) {
        var context = context
        // Clip every draw to the inset plot column. A curve is drawn out to
        // `curveExtent` (its ~1.5 % taper), which can run a hair past the
        // at-rest visible span (a 1 %-height threshold) — so its elimination
        // tail would otherwise bleed into the right inset and clip at the bare
        // canvas edge, leaving the curve flush-right but inset-left (the
        // asymmetric-padding bug). Clipping to `[graphInset, width-graphInset]`
        // makes both margins exactly `graphInset`. Labels anchor inside this
        // band, so they're unaffected; the full height is kept for the
        // top/bottom label rows.
        context.clip(to: Path(CGRect(
            x: geom.inset, y: 0,
            width: max(0, size.width - geom.inset * 2), height: size.height,
        )))
        guard viewport.visibleSpan > 0, geom.height > 0 else { return }

        let plot = TimelineGraphPlot(
            inset: geom.inset, top: geom.top, width: geom.width, height: geom.height,
            visibleStart: viewport.visibleStart, visibleSpan: viewport.visibleSpan,
        )
        let curves = self.curves
        let axis = TimelineGraphAxisPainter(plot: plot, size: size, earliestDose: earliestDose, compact: compact, chartFrame: chartFrame)
        let records = TimelineGraphRecordLanesPainter(
            plot: plot, size: size, earliestDose: earliestDose, noteMarkers: noteMarkers,
            vitals: vitals, vitalsBandHeight: vitalsBandHeight, shulginLaneTotal: shulginLaneTotal,
            currentTime: currentTime, showNowIndicator: showNowIndicator, scrubX: scrubX,
        )
        let annotations = self.annotations(geom: geom, visibleStart: viewport.visibleStart, visibleSpan: viewport.visibleSpan)
        let markerSlots = self.markerSlots(plot: plot, size: size)

        // Phase bands (bottom layer — onset/come-up/peak/offset regions for a
        // lone substance, like the curve tuner). Self-guards on count == 1.
        axis.drawPhaseBands(in: context, substances: substances)

        // The heavy-dose tier's stretch of axis, over the phase bands but
        // still behind the gridlines and the curve.
        if let heavyHeight = heavyThresholdHeight {
            HeavyThresholdBand.draw(
                in: context, height: heavyHeight, size: size,
                graphTop: plot.top, graphHeight: plot.height, graphInset: plot.inset,
                squareCorners: chartFrame,
            )
        }

        // Tick marks & gridlines (behind everything)
        if !compact {
            axis.drawTickMarks(in: context)
        }

        drawMarkerStems(markerSlots, in: context, plot: plot)

        // Vitals lane backdrop (the faint framed strip), drawn first so the
        // now-line/scrub rule and the HR trace layer on top of it.
        if vitalsBandActive {
            records.drawVitalsBackdrop(in: context)
        }

        drawChartFrame(in: context, size: size, plot: plot)

        if !compact {
            annotations.drawNoteRules(in: context)
        }

        let milestoneStacks = annotations.frames(of: milestonePlacements(in: annotations), context: context, size: size)
        drawNowRule(in: context, plot: plot, breakingAround: milestoneStacks)
        drawPanTrack(in: context, size: size, plot: plot, viewport: viewport)
        drawCompactBaseline(in: context, plot: plot)
        drawCurves(in: context, curves: curves, plot: plot)
        drawMarkerHeads(markerSlots, in: context)
        drawScrubRule(in: context, curves: curves, plot: plot)
        drawCompactMarkers(in: context, plot: plot)

        // Companion lanes (Shulgin ratings, then heart rate + blood pressure),
        // drawn on top of the extended now-line/scrub rule so the traces and
        // dots read clearly.
        if shulginLaneActive {
            records.drawShulginLane(in: context)
        }
        if vitalsBandActive, let vitals {
            records.drawVitalsLane(in: context, vitals: vitals)
        }

        if !compact {
            // Inflate the height handed to the label placer so the clock
            // labels land below the lanes under the curves, not inside them.
            axis.drawTimeLabels(in: context, belowCurves: belowCurvesTotal, labelAreaHeight: labelAreaHeight)
            let noteAvoidanceFrames = annotations.noteGlyphFrames().map { $0.insetBy(dx: -4, dy: -3) }
            axis.drawRelativeTimeLabels(
                in: context,
                dataSpan: viewport.totalSpan,
                avoiding: markerSlots.map(\.x),
                milestoneFrames: milestoneStacks + noteAvoidanceFrames,
            )
        }
    }

    /// Where each dose marker's head sits, for two-pass rendering (stems
    /// behind, heads on top). Full graph only — compact thumbnails render
    /// markers as dots on the shared baseline instead
    /// (``drawCompactMarkers(in:plot:)``).
    private func markerSlots(plot: TimelineGraphPlot, size: CGSize) -> [MarkerSlot] {
        guard !compact, !laneMode, !markers.isEmpty else { return [] }
        let diamondSize = MarkerMetrics.headRadius
        var slots: [(marker: DoseMarker, slot: Int)] = []
        var groups: [[Int]] = []
        for (i, marker) in markers.enumerated() {
            let matched = groups.firstIndex { group in
                group.contains { j in
                    abs(markers[j].timestamp.timeIntervalSince(marker.timestamp)) < 120
                }
            }
            if let gi = matched {
                let slotIndex = groups[gi].count
                groups[gi].append(i)
                slots.append((marker: marker, slot: slotIndex))
            } else {
                groups.append([i])
                slots.append((marker: marker, slot: 0))
            }
        }

        return slots.compactMap { item in
            let markerOffset = item.marker.timestamp.timeIntervalSince(earliestDose) / 60
            let rawX = plot.inset + CGFloat((markerOffset - plot.visibleStart) / plot.visibleSpan) * plot.width
            guard rawX >= -5, rawX <= size.width + 5 else { return nil }
            let x = max(plot.inset + diamondSize + 1, rawX)

            // Dots hang from the top of the graph area (matching the
            // mechanistic chart's dose ticks); near-simultaneous doses
            // stack downward so their heads don't overlap.
            let usableTop = plot.top + diamondSize + 2
            let usableBottom = plot.top + plot.height - diamondSize - 2
            let spacing = diamondSize * 2 + 4
            let cy = min(usableBottom, usableTop + CGFloat(item.slot) * spacing)
            return MarkerSlot(marker: item.marker, x: x, cy: cy)
        }
    }

    /// Marker stems — a full-height rule in the dose's own color dropping
    /// from the head to the baseline, matching the mechanistic chart's dose
    /// ticks so "when was it taken" reads at a glance even when the substance
    /// draws no curve.
    private func drawMarkerStems(_ slots: [MarkerSlot], in context: GraphicsContext, plot: TimelineGraphPlot) {
        for item in slots {
            let color = item.marker.tint.color
            var linePath = Path()
            linePath.move(to: CGPoint(x: item.x, y: item.cy))
            linePath.addLine(to: CGPoint(x: item.x, y: plot.top + plot.height))
            context.stroke(linePath, with: .color(color.opacity(0.55)), lineWidth: 2)
        }
    }

    /// Marker heads, drawn on top of the substance curves.
    private func drawMarkerHeads(_ slots: [MarkerSlot], in context: GraphicsContext) {
        let diamondSize = MarkerMetrics.headRadius
        for item in slots {
            let color = item.marker.tint.color
            let circle = Path(ellipseIn: CGRect(
                x: item.x - diamondSize,
                y: item.cy - diamondSize,
                width: diamondSize * 2,
                height: diamondSize * 2,
            ))
            context.fill(circle, with: .color(color))
        }
    }

    /// Bordered-chart frame — drawn on top of the bands so the lines read
    /// crisply (not tinted through the fills), but under the now-line. Left +
    /// right verticals down to a bottom origin line (the effect-curve
    /// baseline); square corners, top-left open. The verticals sit a hair
    /// inside the canvas so a 1pt stroke isn't halved by the edge.
    private func drawChartFrame(in context: GraphicsContext, size: CGSize, plot: TimelineGraphPlot) {
        guard chartFrame, !compact, plot.height > 0 else { return }
        let left = max(plot.inset, 0.5), right = min(plot.inset + plot.width, size.width - 0.5)
        let baseline = plot.top + plot.height
        var verticals = Path()
        verticals.move(to: CGPoint(x: left, y: plot.top))
        verticals.addLine(to: CGPoint(x: left, y: baseline))
        verticals.move(to: CGPoint(x: right, y: plot.top))
        verticals.addLine(to: CGPoint(x: right, y: baseline))
        context.stroke(verticals, with: .color(.primary.opacity(0.20)), lineWidth: 1)
        var origin = Path()
        origin.move(to: CGPoint(x: left, y: baseline))
        origin.addLine(to: CGPoint(x: right, y: baseline))
        context.stroke(origin, with: .color(.primary.opacity(0.28)), lineWidth: 1)
    }

    /// "Now" indicator — a full-height vertical line at the current moment.
    /// The per-curve dot alone reads poorly against the filled area, so the
    /// line answers "where are we now" at a glance. Drawn behind the curves
    /// (Health-style) so the dose dots still sit on top of it.
    ///
    /// Only while the session is live. Once every dose's effect window has
    /// ended, a bar pinned at "now" is a stray rule in dead space, and the
    /// axis doesn't stretch to reach it (see `spanIncludingMarkers`). Skipped
    /// on compact graphs: a thumbnail is not redrawn as time passes, and the
    /// Live Activity draws its own line that the system moves
    /// (`TimelineGraphView.timeDrivenNow`).
    private func drawNowRule(in context: GraphicsContext, plot: TimelineGraphPlot, breakingAround milestoneStacks: [CGRect]) {
        let nowMinutes = currentTime.timeIntervalSince(earliestDose) / 60
        let nowX = plot.inset + CGFloat((nowMinutes - plot.visibleStart) / plot.visibleSpan) * plot.width
        guard !compact, hasActiveNow, scrubX == nil, nowMinutes >= 0,
              nowX >= plot.inset, nowX <= plot.inset + plot.width
        else { return }
        let indicatorBottom = plot.top + plot.height + belowCurvesTotal
        // The rule breaks around each milestone stack, so it never
        // strikes through a clock time it passes.
        var ruleContext = context
        for frame in milestoneStacks {
            ruleContext.clip(to: Path(frame.insetBy(dx: -2, dy: -1)), options: .inverse)
        }
        var nowLine = Path()
        nowLine.move(to: CGPoint(x: nowX, y: plot.top))
        // Extend through the companion vitals lane so the "you are here"
        // rule is one continuous line across both curves and the HR band.
        nowLine.addLine(to: CGPoint(x: nowX, y: indicatorBottom))
        ruleContext.stroke(nowLine, with: .color(.primary.opacity(0.7)), lineWidth: 2.5)
        // A small dot centered on the baseline (the origin line), anchoring
        // the rule to "now" on the time axis rather than floating at the top.
        let capRadius: CGFloat = 3
        context.fill(
            Path(ellipseIn: CGRect(x: nowX - capRadius, y: plot.top + plot.height - capRadius, width: capRadius * 2, height: capRadius * 2)),
            with: .color(.primary.opacity(0.7)),
        )
    }

    /// Pan-extent indicator — a 2pt track at the very bottom showing the
    /// visible window's position within the full scrollable extent.
    /// Non-interactive, only when there's overflow to pan.
    private func drawPanTrack(in context: GraphicsContext, size: CGSize, plot: TimelineGraphPlot, viewport: Viewport) {
        guard !compact, viewport.maxPanOffset > 1, viewport.totalSpan > 0 else { return }
        let trackY = size.height - 1.5
        var track = Path()
        track.move(to: CGPoint(x: plot.inset, y: trackY))
        track.addLine(to: CGPoint(x: plot.inset + plot.width, y: trackY))
        context.stroke(track, with: .color(.secondary.opacity(0.18)), lineWidth: 2)
        let segStart = plot.inset + CGFloat(plot.visibleStart / viewport.totalSpan) * plot.width
        let segEnd = plot.inset + CGFloat((plot.visibleStart + plot.visibleSpan) / viewport.totalSpan) * plot.width
        var seg = Path()
        seg.move(to: CGPoint(x: segStart, y: trackY))
        seg.addLine(to: CGPoint(x: segEnd, y: trackY))
        context.stroke(seg, with: .color(.secondary.opacity(0.55)), lineWidth: 2)
    }

    /// Compact baseline — the single axis that grounds both the curves and
    /// the dose dots that rest on it. Drawn only when there are dots to carry
    /// (or no curves at all), so the live session accessory (curves only, no
    /// markers) stays unadorned.
    private func drawCompactBaseline(in context: GraphicsContext, plot: TimelineGraphPlot) {
        guard showCompactMarkers else { return }
        let baselineY = plot.top + plot.height
        var base = Path()
        base.move(to: CGPoint(x: plot.inset, y: baselineY))
        base.addLine(to: CGPoint(x: plot.inset + plot.width, y: baselineY))
        context.stroke(base, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
    }

    /// The substance curves — per-substance lanes, summed redose stacks, or
    /// every dose on its own — then, off lane mode, the intake bars of
    /// over-time doses along the baseline.
    private func drawCurves(in context: GraphicsContext, curves: TimelineGraphCurves, plot: TimelineGraphPlot) {
        if laneMode {
            TimelineGraphLanePainter(
                curves: curves, markers: markers, plot: plot, compact: compact, stackRedoses: stackRedoses,
                currentTime: currentTime, showNowIndicator: showNowIndicator, scrubX: scrubX,
            ).draw(in: context)
            return
        }
        var painter = TimelineGraphCurvePainter(
            curves: curves, plot: plot, compact: compact, currentTime: currentTime,
            showNowIndicator: showNowIndicator, scrubX: scrubX,
            emphasis: TimelineGraphCurvePainter.Emphasis(compact: compact, highlighted: highlighted, hasActiveNow: hasActiveNow),
        )
        if doseStems {
            painter.stemBottom = plot.top + plot.height
        }
        if stackRedoses {
            painter.drawStacked(in: context)
        } else {
            painter.drawOverlapping(in: context)
        }
        painter.drawConsumptionBars(in: context)
    }

    /// Scrub readout — a vertical rule the user drags, with a dot on every
    /// curve present at that instant. Supersedes the resting now-dot while
    /// active; the SwiftUI callout renders the labels on top.
    private func drawScrubRule(in context: GraphicsContext, curves: TimelineGraphCurves, plot: TimelineGraphPlot) {
        guard !compact, let sx = scrubX else { return }
        let clampedX = min(max(sx, plot.inset), plot.inset + plot.width)
        var rule = Path()
        rule.move(to: CGPoint(x: clampedX, y: plot.top))
        rule.addLine(to: CGPoint(x: clampedX, y: plot.top + plot.height + belowCurvesTotal))
        context.stroke(rule, with: .color(.primary.opacity(0.55)), lineWidth: 1)

        let minute = plot.visibleStart + Double((clampedX - plot.inset) / plot.width) * plot.visibleSpan
        for sample in curves.scrubSamples(atMinute: minute) where !laneMode {
            let y = plot.top + plot.height - CGFloat(sample.value) * plot.height * 0.93
            let dotSize: CGFloat = 7
            let dot = Path(ellipseIn: CGRect(
                x: clampedX - dotSize / 2,
                y: y - dotSize / 2,
                width: dotSize,
                height: dotSize,
            ))
            context.fill(dot, with: .color(sample.color))
            context.stroke(dot, with: .color(.white.opacity(0.85)), lineWidth: 1)
        }
    }

    /// Compact: duration-less doses rest as small color-coded dots on the
    /// shared baseline, placed by time. Replaces the stacked floating circles,
    /// which read as scattered noise at thumbnail size.
    private func drawCompactMarkers(in context: GraphicsContext, plot: TimelineGraphPlot) {
        guard showCompactMarkers else { return }
        let baselineY = plot.top + plot.height
        let r: CGFloat = 2.5
        for marker in markers {
            let offset = marker.timestamp.timeIntervalSince(earliestDose) / 60
            let rawX = plot.inset + CGFloat((offset - plot.visibleStart) / plot.visibleSpan) * plot.width
            guard rawX >= plot.inset - 1, rawX <= plot.inset + plot.width + 1 else { continue }
            let x = min(max(plot.inset + r, rawX), plot.inset + plot.width - r)
            let dot = Path(ellipseIn: CGRect(
                x: x - r,
                y: baselineY - r * 2,
                width: r * 2,
                height: r * 2,
            ))
            context.fill(dot, with: .color(marker.tint.color))
            context.stroke(dot, with: .color(.white.opacity(0.5)), lineWidth: 0.5)
        }
    }
}
