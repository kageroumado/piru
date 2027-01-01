import SwiftUI

struct TimelineGraphView: View, Equatable {
    let substances: [ActiveSubstanceState]
    let currentTime: Date
    let compact: Bool
    var markers: [DoseMarker] = []
    /// Session notes on the time axis (full graph only): a tappable glyph per
    /// note in the top label band, plus the Shulgin step lane for rated ones.
    var noteMarkers: [NoteMarker] = []
    /// Tap on a note glyph, by note id. Nil leaves the glyphs inert.
    var onNoteTap: ((UUID) -> Void)?
    var stackRedoses: Bool = false
    /// How tall each curve is drawn: by dose strength across the graph, or
    /// each substance to its own peak.
    var curveHeight: TimelineCurveHeight = .doseStrength
    /// Draws the per-curve "now" dot at `currentTime`. Meaningful on the live
    /// session accessory and the full detail graph; off for the historical
    /// journal thumbnails, where it's an axis-less artifact.
    var showNowIndicator: Bool = true
    /// Marks "now" with a vertical line across the plot that the system moves
    /// with the clock, in place of the canvas now-dots (compact graphs only;
    /// see ``nowLine``).
    ///
    /// For the Live Activity and the Live Timeline widget. A Live Activity is
    /// drawn only when the app pushes new content or the content goes stale,
    /// and a widget only as each timeline entry comes due, so anything the
    /// canvas derives from `currentTime` stays at the instant of the last
    /// render. `ProgressView(timerInterval:)` is advanced by the system's
    /// renderer between renders, so a line cut from it keeps moving without the app.
    var timeDrivenNow: Bool = false
    /// The ``timeDrivenNow`` line's color and height.
    var nowLineStyle = NowLineStyle()
    /// When set (case-insensitive substance name), that curve renders at full
    /// strength and every other curve is dimmed — drives the fullscreen legend's
    /// tap-to-isolate. Nil means the normal active/worn-off emphasis applies.
    var highlighted: String?
    /// Desired visible window in minutes, set by the fullscreen detail view's
    /// window presets (4h/8h/12h/24h). `nil` means "fit everything" (the All
    /// preset / the embedded default). Applied to `zoom` on appear and whenever
    /// it changes; the user can still pinch/pan afterwards. Ignored when
    /// `compact`.
    var presetSpanMinutes: Double?
    /// Bounds the axis to a single 24h day. When set, the scrollable extent and
    /// every span computation are capped at 1440 min so a late-night long-acting
    /// dose can't stretch the axis past midnight (an entry stays on its own day
    /// instead of bleeding a 30h tail into the next). The Live Activity and
    /// now-pill leave this off — they frame a rolling session, not a calendar
    /// day. Curves past the cap are simply clipped at the right edge.
    var dayBounded: Bool = false
    /// Optional Apple Health vitals (heart rate + blood pressure) for this
    /// session's window. When present and non-empty on the full graph, a
    /// companion "cardio lane" is drawn below the effect curves, sharing the
    /// same time axis (so it pans/zooms/scrubs in lockstep). `nil` — the
    /// default — leaves the graph exactly as before, so the fullscreen detail,
    /// export image, and widgets are unaffected.
    var vitals: SessionVitals?
    /// Whether the host graph is in its enlarged (tapped-open) state — grows the
    /// vitals lane along with the effect region so the trace gets more room.
    var vitalsBandEnlarged: Bool = false
    /// When set (the live/current session), the graph opens zoomed to a window
    /// framed around `currentTime` instead of the full extent, so the action
    /// happening *now* is front and center. Past sessions leave it `false` and
    /// open full-extent. Ignored when `compact` or a `presetSpanMinutes` is set.
    var focusAroundNow: Bool = false
    /// Draws the graph as a bordered chart rather than inside a filled card: side
    /// verticals + a bottom origin line (square corners, top-left open), with a
    /// tighter horizontal inset since there's no rounded card corner to clear. Set
    /// only by the session-detail host; every compact/thumbnail/widget context
    /// leaves it off.
    var chartFrame: Bool = false
    /// Annotate each curve with its phase boundaries — a glyph at the height the
    /// curve has there, over the clock time it lands at.
    ///
    /// The **caller** decides, and only the app ever asks: the rule turns on drug
    /// class, this file also compiles into the widget and Live Activity targets,
    /// and neither of those shows milestones at all. So the class lookup stays in
    /// the app (`CurveMilestonePolicy`) and this view is handed the verdict.
    var showsMilestones: Bool = false
    /// When set, the visible window and the inspected moment live here instead
    /// of in the graph's own state, so a host's sliders and dose lane drive
    /// them (the full-screen session timeline). A drag then reads the graph at
    /// the finger rather than panning it, the reading stays when the finger
    /// lifts, and it goes to ``TimelineGraphViewport/readout`` instead of a
    /// callout over the curves.
    var viewport: TimelineGraphViewport?
    /// Drops a hairline from each dose's dot to the bottom of the graph, where
    /// a host's lane of dose labels picks it up.
    var doseStems: Bool = false

    // Zoom & pan state (only active when !compact)
    @State private var zoom: CGFloat = 1.0
    @State private var panOffset: Double = 0
    @State private var gestureStartZoom: CGFloat = 1.0
    @State private var gestureStartPan: Double = 0
    /// X position (canvas points) of the active scrub rule, or nil at rest.
    /// Drives the inspection lollipop: a vertical rule + per-curve dots + the
    /// SwiftUI callout. Only set on the full graph (`!compact`).
    @State private var scrubX: CGFloat? = nil
    /// Latest touch point (canvas points), captured by a simultaneous min-distance-0
    /// tracker. The scrub long-press carries no location, and its sequenced drag
    /// stays nil until the finger *moves* — so a stationary hold had nothing to
    /// position the rule with. This lets a motionless hold inspect at the touch.
    @State private var lastTouch: CGPoint = .zero
    /// Where the finger is while scrubbing: the callout sits above it, beside
    /// the rule, so moving the finger up or down moves the readout off what it
    /// would cover.
    @State private var scrubTouchY: CGFloat = 0
    /// The scrub callout's measured height, which places it above the finger.
    @State private var calloutHeight: CGFloat = 0
    /// Whether a pan or pinch is under way, so each one starts from the window
    /// as it is now — a host's slider may have moved it since the last one.
    @State private var panInProgress = false
    @State private var pinchInProgress = false

    // MARK: - Memoized geometry

    /// Identity for the model cache: everything `computeDerived` actually
    /// consumes. Deliberately excludes `currentTime` (used only as the
    /// empty-input fallback) so a live view whose `.now` ticks each frame still
    /// hits the cache, and excludes `compact`/`showNowIndicator`/`highlighted`
    /// (presentation-only, not part of the curve geometry).
    struct DerivedKey: Hashable {
        let substances: [ActiveSubstanceState]
        let markers: [DoseMarker]
        let stackRedoses: Bool
        let dayBounded: Bool
        /// The journal's prewarmed cards draw by dose, the default.
        var curveHeight: TimelineCurveHeight = .doseStrength
    }

    /// The memoized geometry, computed **off the main thread** and delivered
    /// asynchronously. `nil` until the background pass finishes (the graph shows
    /// an empty placeholder and pops in) — except on a cache hit, where `init`
    /// seeds it synchronously so a re-scrolled or revisited card renders with no
    /// flicker. See ``TimelineModelCache``.
    @State private var derivedBox: TimelineCurveModel.Derived?

    /// The ``DerivedKey`` that ``derivedBox`` was computed for. Lets ``loadModel``
    /// tell "already showing the model for *this* key" (skip — the common
    /// re-appear/scroll case) from "showing a *stale* model for a previous key"
    /// (adopt the new one). A guard on a non-nil box alone is wrong: after a
    /// dose is deleted and the smaller set is already cached, the `.task` hits
    /// the cache but refuses to overwrite, so the old curves stay drawn.
    @State private var loadedKey: DerivedKey?

    /// Benign zero model so the rendering accessors stay total even if a layout
    /// pass touches them before `derivedBox` is populated (the body shows the
    /// placeholder, not the graph, in that window).
    private static let emptyDerived = TimelineCurveModel.Derived(
        earliestDose: .distantPast,
        maxDoseBySubstance: [:],
        stackedGroups: [],
        stackedCourses: [],
        stackedAmplitudeFactors: [],
        drawnPeaks: [],
        peakCurveValue: 0.0001,
        yNormalization: 20,
        rawDataTail: 1,
        rawActivityTail: 1,
    )

    /// The model computed in `init` on the `synchronous:` path, held as a plain
    /// stored property rather than `@State`.
    ///
    /// Never move this into `@State`: `State(initialValue:)` is honored only on
    /// the first construction of a view identity, and a Live Activity keeps its
    /// identity across content-state updates. The curves would stay pinned to
    /// the first render's dose set, and since ``DerivedKey`` excludes
    /// `currentTime`, so would `earliestDose`, the x-axis anchor. A plain `let`
    /// is recomputed by `init` on every evaluation.
    private let synchronousDerived: TimelineCurveModel.Derived?

    private var derived: TimelineCurveModel.Derived {
        synchronousDerived ?? derivedBox ?? Self.emptyDerived
    }

    /// Equatable so call sites can wrap the graph in `.equatable()` and let
    /// SwiftUI skip re-evaluating its `body` — and therefore re-running the
    /// `Canvas`, which rebuilds every 240-step curve path — when a parent
    /// re-render (a journal `rebuildAll`, a scroll, a sibling's 60 s tick)
    /// leaves the graph's actual inputs unchanged. Internal `@State` (zoom /
    /// pan / scrub / the derived box) is preserved and still drives its own
    /// updates; this only gates *parent-driven* redraws.
    ///
    /// `currentTime` is compared only when the now-indicator is on — there it
    /// moves the now-dot and flips active/worn-off emphasis, so compare at
    /// minute granularity so a per-frame `.now` doesn't thrash the Canvas.
    /// Historical thumbnails (`showNowIndicator == false`) ignore it entirely;
    /// their curves are all in the past and don't move.
    static func == (lhs: TimelineGraphView, rhs: TimelineGraphView) -> Bool {
        guard lhs.compact == rhs.compact,
              lhs.stackRedoses == rhs.stackRedoses,
              lhs.curveHeight == rhs.curveHeight,
              lhs.dayBounded == rhs.dayBounded,
              lhs.showNowIndicator == rhs.showNowIndicator,
              lhs.timeDrivenNow == rhs.timeDrivenNow,
              lhs.nowLineStyle == rhs.nowLineStyle,
              lhs.highlighted == rhs.highlighted,
              lhs.presetSpanMinutes == rhs.presetSpanMinutes,
              lhs.markers == rhs.markers,
              lhs.noteMarkers == rhs.noteMarkers,
              lhs.vitals == rhs.vitals,
              lhs.vitalsBandEnlarged == rhs.vitalsBandEnlarged,
              lhs.focusAroundNow == rhs.focusAroundNow,
              lhs.showsMilestones == rhs.showsMilestones,
              lhs.viewport === rhs.viewport,
              lhs.doseStems == rhs.doseStems,
              lhs.substances == rhs.substances
        else { return false }
        guard lhs.showNowIndicator else { return true }
        return Int(lhs.currentTime.timeIntervalSinceReferenceDate / 60)
            == Int(rhs.currentTime.timeIntervalSinceReferenceDate / 60)
    }

    private var derivedKey: DerivedKey {
        DerivedKey(substances: substances, markers: markers, stackRedoses: stackRedoses, dayBounded: dayBounded, curveHeight: curveHeight)
    }

    init(
        substances: [ActiveSubstanceState],
        currentTime: Date,
        compact: Bool,
        markers: [DoseMarker] = [],
        noteMarkers: [NoteMarker] = [],
        onNoteTap: ((UUID) -> Void)? = nil,
        stackRedoses: Bool = false,
        curveHeight: TimelineCurveHeight = .doseStrength,
        showNowIndicator: Bool = true,
        timeDrivenNow: Bool = false,
        nowLineStyle: NowLineStyle = NowLineStyle(),
        highlighted: String? = nil,
        presetSpanMinutes: Double? = nil,
        dayBounded: Bool = false,
        vitals: SessionVitals? = nil,
        vitalsBandEnlarged: Bool = false,
        focusAroundNow: Bool = false,
        chartFrame: Bool = false,
        showsMilestones: Bool = false,
        viewport: TimelineGraphViewport? = nil,
        doseStems: Bool = false,
        synchronous: Bool = false,
    ) {
        self.substances = substances
        self.currentTime = currentTime
        self.compact = compact
        self.markers = markers
        self.noteMarkers = noteMarkers
        self.onNoteTap = onNoteTap
        self.stackRedoses = stackRedoses
        self.curveHeight = curveHeight
        self.showNowIndicator = showNowIndicator
        self.timeDrivenNow = timeDrivenNow
        self.nowLineStyle = nowLineStyle
        self.highlighted = highlighted
        self.presetSpanMinutes = presetSpanMinutes
        self.dayBounded = dayBounded
        self.vitals = vitals
        self.vitalsBandEnlarged = vitalsBandEnlarged
        self.focusAroundNow = focusAroundNow
        self.chartFrame = chartFrame
        self.showsMilestones = showsMilestones
        self.viewport = viewport
        self.doseStems = doseStems
        let key = DerivedKey(substances: substances, markers: markers, stackRedoses: stackRedoses, dayBounded: dayBounded, curveHeight: curveHeight)
        if synchronous {
            // Live Activity / widget snapshots render in one synchronous pass —
            // `.task` never fires before the snapshot is taken — so compute (or
            // reuse) the model inline. The cost is fine off the scroll hot path.
            let model: TimelineCurveModel.Derived
            if let cached = TimelineModelCache.shared.cached(key) {
                model = cached
            } else {
                model = TimelineCurveModel.computeDerived(
                    substances: substances, markers: markers,
                    stackRedoses: stackRedoses, dayBounded: dayBounded, currentTime: currentTime,
                    curveHeight: curveHeight,
                )
                TimelineModelCache.shared.insert(model, for: key)
            }
            // Held in a plain `let`, not `@State` — see `synchronousDerived`.
            synchronousDerived = model
            _derivedBox = State(initialValue: model)
            _loadedKey = State(initialValue: key)
        } else {
            synchronousDerived = nil
            // Synchronous cache read only — never compute here. A hit renders
            // immediately (no placeholder frame); a miss leaves `nil` and the
            // `.task` computes off-main, popping the curves in when ready.
            let cached = TimelineModelCache.shared.cached(key)
            _derivedBox = State(initialValue: cached)
            _loadedKey = State(initialValue: cached != nil ? key : nil)
        }
    }

    /// Resolve the model: a cache hit, the compute another path (the journal's
    /// batch prewarm, or this card's superseded predecessor) already started for
    /// this key, or a new compute off the main actor. Runs from `.task(id:)`, so
    /// it re-fires only when the inputs actually change.
    private func loadModel() async {
        let key = derivedKey
        // Already displaying the model for this exact key (re-appear / scroll /
        // a live `.now` tick) — nothing to recompute or re-assign.
        if loadedKey == key, derivedBox != nil { return }
        let subs = substances
        let mks = markers
        let sr = stackRedoses
        let db = dayBounded
        let ct = currentTime
        let height = curveHeight
        let model = await TimelineModelCache.shared.model(for: key, priority: .userInitiated) {
            TimelineCurveModel.computeDerived(substances: subs, markers: mks, stackRedoses: sr, dayBounded: db, currentTime: ct, curveHeight: height)
        }
        // Inputs changed mid-compute: `.task(id:)` cancelled this task, and the
        // compute runs on to fill the cache; publishing its model would land a
        // stale one after the replacement task already finished.
        guard !Task.isCancelled else { return }
        derivedBox = model
        loadedKey = key
    }

    private var earliestDose: Date {
        derived.earliestDose
    }

    /// The drawing engine — a value snapshot of everything the Canvas pass
    /// reads, rebuilt on every body evaluation so it always reflects the state
    /// being rendered. Never cached in `@State` (that would re-freeze the Live
    /// Activity the way `synchronousDerived`'s doc describes).
    /// The renderer for every read but the canvas's own draw, without the
    /// inspection rule: placing the rule (``ruleX``) needs the window, and the
    /// window's span reads this renderer.
    private var renderer: TimelineGraphRenderer {
        renderer(ruleX: nil)
    }

    private func renderer(ruleX: CGFloat?) -> TimelineGraphRenderer {
        TimelineGraphRenderer(
            substances: substances,
            markers: markers,
            noteMarkers: noteMarkers,
            derived: derived,
            currentTime: currentTime,
            compact: compact,
            stackRedoses: stackRedoses,
            // The rail stands in for every canvas mark read off `currentTime`.
            showNowIndicator: showNowIndicator && !timeDrivenNow,
            highlighted: highlighted,
            chartFrame: chartFrame,
            vitals: vitals,
            vitalsBandEnlarged: vitalsBandEnlarged,
            laneMode: laneMode,
            showCompactMarkers: showCompactMarkers,
            scrubX: ruleX,
            showsMilestones: showsMilestones,
            doseStems: doseStems,
        )
    }

    /// Where the inspection rule stands, in canvas points: the scrubbing finger,
    /// or with a ``viewport``, its ``TimelineGraphViewport/inspectedMinute``
    /// while that is in view.
    private var ruleX: CGFloat? {
        guard let viewport else { return scrubX }
        guard let minute = viewport.inspectedMinute, plotColumn.width > 0, visibleSpan > 0 else { return nil }
        let fraction = (minute - visibleStart) / visibleSpan
        guard fraction >= 0, fraction <= 1 else { return nil }
        return plotColumn.inset + CGFloat(fraction) * plotColumn.width
    }

    /// The plot column's left edge and width, as the last layout measured them;
    /// the rule's position needs them before the canvas runs.
    @State private var plotColumn = PlotColumn(inset: 0, width: 0)

    /// The current zoom and pan, from the ``viewport`` when there is one.
    private var zoomValue: CGFloat {
        viewport?.zoom ?? zoom
    }

    private var panValue: Double {
        viewport?.panOffset ?? panOffset
    }

    /// Moves the window, in the ``viewport`` when there is one.
    private func setWindow(zoom newZoom: CGFloat? = nil, pan newPan: Double? = nil) {
        if let viewport {
            if let newZoom, viewport.zoom != newZoom { viewport.zoom = newZoom }
            if let newPan, viewport.panOffset != newPan { viewport.panOffset = newPan }
        } else {
            if let newZoom { zoom = newZoom }
            if let newPan { panOffset = newPan }
        }
    }

    /// What this graph can show, for the ``viewport``.
    private var viewportExtent: TimelineGraphViewport.Extent {
        TimelineGraphViewport.Extent(earliestDose: earliestDose, totalSpan: totalSpan, restSpan: autoFitSpan, minZoom: minZoom)
    }

    /// Reads the graph at the ``viewport``'s inspected minute into its readout.
    private func publishReadout() {
        guard let viewport else { return }
        guard let minute = viewport.inspectedMinute else {
            viewport.update(readout: nil)
            return
        }
        let r = renderer
        viewport.update(readout: TimelineGraphViewport.Readout(
            minute: minute,
            clockTime: r.scrubClockTime(atMinute: minute),
            elapsed: TimelineGraphRenderer.scrubElapsed(atMinute: minute),
            samples: r.scrubSamples(atMinute: minute),
            heartRate: r.scrubHeartRate(atMinute: minute, visibleSpan: visibleSpan),
        ))
    }

    /// The visible-window snapshot handed to the renderer, computed from the
    /// zoom/pan state by the windowing math below.
    private var window: TimelineGraphRenderer.Viewport {
        TimelineGraphRenderer.Viewport(
            visibleStart: visibleStart,
            visibleSpan: visibleSpan,
            totalSpan: totalSpan,
            maxPanOffset: maxPanOffset,
        )
    }

    /// Full scrollable extent — the latest minute the tallest *rendered* curve
    /// is still above ~1 % of full graph height, so the last curve lands on the
    /// baseline. Found by sampling the actual drawn envelope rather than each
    /// dose's own-peak %, so a flat near-zero tail is cut regardless of stacking
    /// or height scaling. Capped at the
    /// display window so a multi-day half-life can't stretch the axis to weeks.
    private var dataSpan: Double {
        spanIncludingMarkers(derived.rawDataTail)
    }

    /// Add marker (duration-less dose) positions to a computed span so they
    /// still land on the visible axis.
    private func spanIncludingMarkers(_ base: Double) -> Double {
        var maxEnd = base
        for marker in markers {
            let offset = marker.timestamp.timeIntervalSince(earliestDose) / 60
            maxEnd = max(maxEnd, offset + 60)
        }
        // Live/today view: keep the "now" indicator on-axis when it sits just
        // past the last curve (a dose still within its window, but its own curve
        // has peaked and fallen). Gated on `hasActiveNow` so a session where
        // *everything* has worn off doesn't balloon the axis out to a now-line
        // that isn't drawn. Historical days pass a `currentTime` days later,
        // excluded by the 3 h margin anyway. Skipped for compact thumbnails.
        if !compact, renderer.hasActiveNow {
            let nowMin = currentTime.timeIntervalSince(earliestDose) / 60
            if nowMin >= 0, nowMin <= maxEnd + 180 {
                maxEnd = max(maxEnd, nowMin)
            }
        }
        return min(max(maxEnd, 1), displayCapMinutes)
    }

    /// Effective ceiling for the axis window
    /// (``TimelineCurveModel/displayCap(substances:markers:earliestDose:dayBounded:)``).
    private var displayCapMinutes: Double {
        TimelineCurveModel.displayCap(
            substances: substances, markers: markers, earliestDose: earliestDose, dayBounded: dayBounded,
        )
    }

    /// Above this many duration-less doses, the compact baseline dots stop
    /// adding information and collapse into a noisy smear — so on a curve-rich
    /// day we drop them entirely (the curves already read as "busy"). A
    /// curve-less day always shows them: they're the card's only content.
    private static let maxCompactMarkers: Int = 5

    /// Whether to render the compact baseline + its dose dots. Skipped on busy
    /// curve days where the dots are redundant clutter; always on when there
    /// are no curves to carry the card.
    private var showCompactMarkers: Bool {
        guard compact, !markers.isEmpty else { return false }
        return substances.isEmpty || markers.count <= Self.maxCompactMarkers
    }

    /// Whether stacked lanes are used at all (user-toggleable). When off, busy
    /// days always overlay every curve on one graph regardless of substance count.
    @AppStorage(.stackedLanesEnabled) private var laneModeEnabled

    /// Distinct-substance count at or above which overlapping translucent fills
    /// collapse into curve soup, so the day renders as stacked per-substance
    /// lanes (small multiples) instead. User-configurable.
    @AppStorage(.laneModeThreshold) private var laneModeThreshold

    /// Distinct substances drawn on the graph (by lowercased name).
    private var distinctSubstanceCount: Int {
        Set(substances.map { $0.substanceName.lowercased() }).count
    }

    /// Switch a busy day from overlapping curves to stacked lanes. Gated to the
    /// roomy day surfaces (`dayBounded`, non-compact) — thumbnails stay a glance
    /// of texture, and the live accessory keeps its single-baseline look — and to
    /// the user's lane-mode preference.
    private var laneMode: Bool {
        laneModeEnabled && !compact && dayBounded && distinctSubstanceCount >= laneModeThreshold
    }

    /// Full scrollable extent — ends exactly where the last curve does, so a
    /// panned-out view has no empty axis past the data. (No rounding up to a
    /// tick boundary; ticks land wherever they fall inside the window.)
    private var totalSpan: Double {
        compact ? autoFitSpan : dataSpan
    }

    /// The labeled-active window: earliest dose to the latest *subjective* end
    /// (`totalMinutes`), ignoring the long elimination tails. A long-acting
    /// compound's days-long tail therefore doesn't crush the acute action into
    /// the left edge — the tail stays reachable by panning past this window.
    private var activitySpan: Double {
        spanIncludingMarkers(derived.rawActivityTail)
    }

    /// Span shown at rest (`zoom == 1`). Normally the full extent — but when a
    /// long elimination tail makes that more than 1.6× the labeled-active
    /// window, we frame just the activity window instead (the tail stays
    /// reachable by panning). This keeps simple days showing everything with no
    /// scrollbar, and keeps long-acting compounds from crushing the acute action.
    private var autoFitSpan: Double {
        let activityInterval = TimelineCurveModel.intervalForSpan(activitySpan)
        let activity = max(ceil(activitySpan / activityInterval) * activityInterval, 1)
        let full = max(dataSpan, 1)
        // Reframe when the low tail adds real dead axis (> 2.5 h past the
        // clearly-active window). Short curves with a small tail show whole.
        return full - activity > 150 ? activity : full
    }

    /// Lowest zoom that still has meaning: the value at which the visible window
    /// equals the full extent. At rest (`zoom == 1`) we frame `autoFitSpan`; a
    /// long elimination tail makes `autoFitSpan < totalSpan`, so zooming *out*
    /// to reveal that tail needs a sub-1 zoom. The embedded graph never sets
    /// `zoom` below 1, so this only loosens the floor for the fullscreen view's
    /// "All" preset and pinch-out. Capped at 1 so simple days can't zoom past
    /// their own data.
    private var minZoom: CGFloat {
        guard !compact, totalSpan > 0, autoFitSpan > 0 else { return 1 }
        return min(1, CGFloat(autoFitSpan / totalSpan))
    }

    private var effectiveZoom: CGFloat {
        compact ? 1 : min(max(minZoom, zoomValue), TimelineGraphViewport.maxZoom)
    }

    /// Visible window. At rest this is `autoFitSpan` (the activity window);
    /// pinch-zoom shrinks it further. Capped at the full extent so it can never
    /// exceed what there is to show.
    private var visibleSpan: Double {
        TimelineGraphWindow.visibleSpan(restSpan: autoFitSpan, totalSpan: totalSpan, zoom: effectiveZoom)
    }

    private var visibleStart: Double {
        guard !compact else { return 0 }
        return TimelineGraphWindow.visibleStart(pan: panValue, visibleSpan: visibleSpan, totalSpan: totalSpan)
    }

    private var maxPanOffset: Double {
        max(0, totalSpan - visibleSpan)
    }

    /// One-utterance VoiceOver summary of the graph: each drawn dose with its
    /// modeled peak window and end, then what is active at `currentTime` — that
    /// part built from the same scrub sampling the callout uses so the two never
    /// disagree.
    private var accessibilitySummary: Text {
        var parts = Self.doseDescriptions(substances)
        let nowMinutes = currentTime.timeIntervalSince(earliestDose) / 60
        let samples = renderer.scrubSamples(atMinute: nowMinutes)
        if samples.isEmpty {
            parts.append(String(localized: "Nothing active now"))
        }
        parts += samples.prefix(4).map { sample in
            let percent = Int((sample.shareOfPeak * 100).rounded())
            if let phase = sample.phase {
                return String(localized: "\(sample.name) in \(String(localized: phase)) at \(percent) percent")
            }
            return String(localized: "\(sample.name) at \(percent) percent")
        }
        // The marked region is drawn, so it has to be spoken too.
        if renderer.heavyThresholdHeight != nil {
            parts.append(String(localized: "This curve reaches the heavy dose range"))
        }
        return Text(verbatim: parts.joined(separator: ". "))
    }

    /// The most doses the summary names one by one before counting the rest.
    private static let spokenDoseLimit = 6

    /// "Caffeine 100 mg at 8:05 AM, peak 8:50 AM to 10:30 AM, effects end
    /// around 2:10 PM" for each dose, oldest first — the curve's shape in words.
    private static func doseDescriptions(_ substances: [ActiveSubstanceState]) -> [String] {
        let doses = substances.sorted { $0.doseTimestamp < $1.doseTimestamp }
        var parts: [String] = doses.prefix(spokenDoseLimit).map { dose in
            let time = { (minutes: Double) in
                dose.doseTimestamp.addingTimeInterval(minutes * 60).formatted(date: .omitted, time: .shortened)
            }
            let taken = time(0)
            let what = dose.amount > 0 ? "\(dose.substanceName) \(dose.amount.doseFormatted) \(dose.unit)" : dose.substanceName
            var line = String(localized: "\(what) at \(taken)")
            if dose.peakEndMinutes > dose.comeupEndMinutes {
                line += ", " + String(localized: "peak \(time(dose.comeupEndMinutes)) to \(time(dose.peakEndMinutes))")
            }
            if dose.offsetEndMinutes > 0 {
                line += ", " + String(localized: "effects end around \(time(dose.offsetEndMinutes))")
            }
            return line
        }
        if doses.count > spokenDoseLimit {
            parts.append(String(localized: "and \(doses.count - spokenDoseLimit) more"))
        }
        return parts
    }

    var body: some View {
        Group {
            if derivedBox != nil {
                loadedGraph
            } else {
                // Empty, correctly-sized placeholder while the geometry is
                // derived off-main; the curves pop in when ready (instant on a
                // cache hit, since `init` seeds `derivedBox` synchronously).
                Color.clear
            }
        }
        .task(id: derivedKey) { await loadModel() }
    }

    @ViewBuilder
    private var loadedGraph: some View {
        // Thumbnails ride inside card buttons that already speak the
        // session — an unlabeled Canvas would only double-read there.
        if compact {
            graphCanvas
                .overlay {
                    if timeDrivenNow { nowLine }
                }
                .accessibilityHidden(true)
        } else {
            GeometryReader { geo in
                let geom = renderer.geometry(for: geo.size)
                ZStack(alignment: .topLeading) {
                    if viewport != nil {
                        graphCanvas
                            .contentShape(Rectangle())
                            .gesture(inspectGesture(geom: geom))
                            .simultaneousGesture(pinchGesture())
                    } else {
                        graphCanvas
                            .contentShape(Rectangle())
                            .gesture(panZoomGesture(graphWidth: geom.width))
                            .highPriorityGesture(scrubGesture(geom: geom))
                            .simultaneousGesture(touchTrackingGesture())
                            .onTapGesture(count: 2) { location in
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    toggleZoom(atX: location.x, geom: geom)
                                }
                            }
                    }
                    noteGlyphs(geom: geom)
                    milestoneGlyphs(geom: geom)
                    if viewport == nil {
                        scrubCallout(geom: geom, bounds: geo.size)
                    }
                }
                .onChange(of: PlotColumn(inset: geom.inset, width: geom.width), initial: true) { _, column in
                    plotColumn = column
                    viewport?.update(plotInset: column.inset)
                }
            }
            // Inlined equivalent of the app target's `chartSummaryAccessibility`
            // helper — this file also compiles into the widget targets, which
            // don't include Piru/Views/Components.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Timeline"))
            .accessibilityValue(accessibilitySummary)
            .onAppear {
                if focusAroundNow, presetSpanMinutes == nil {
                    frameAroundNow()
                } else if viewport == nil {
                    frameToPreset(presetSpanMinutes)
                }
            }
            .onChange(of: presetSpanMinutes) { _, newValue in
                withAnimation(.easeInOut(duration: 0.3)) { frameToPreset(newValue) }
            }
            .onChange(of: viewport == nil ? nil : viewportExtent, initial: true) { _, extent in
                if let extent { viewport?.update(extent: extent) }
            }
            .onChange(of: viewport?.inspectedMinute, initial: true) { publishReadout() }
            .onChange(of: loadedKey) { publishReadout() }
        }
    }

    /// The plot column's edges, compared to write them only when they move.
    private struct PlotColumn: Equatable {
        let inset: CGFloat
        let width: CGFloat
    }

    /// Window a live session opens framed to (minutes), and where `now` sits in it
    /// (a third from the left — a little recent past, more of the unfolding curve).
    private static let focusSpanMinutes: Double = 360
    private static let nowFraction: Double = 1.0 / 3.0

    /// Open zoomed around `currentTime` for the live session. Falls back to the
    /// full extent when the whole session already fits the focus window.
    private func frameAroundNow() {
        guard !compact, autoFitSpan > 0, totalSpan > 0 else { return }
        let focus = Self.focusSpanMinutes
        guard totalSpan > focus else { frameToPreset(nil); return }
        let newZoom = min(max(minZoom, CGFloat(autoFitSpan / focus)), TimelineGraphViewport.maxZoom)
        let nowMinutes = currentTime.timeIntervalSince(earliestDose) / 60
        setWindow(zoom: newZoom, pan: min(max(0, nowMinutes - focus * Self.nowFraction), totalSpan - focus))
    }

    /// Double-tap: zoomed in, it returns to the rest frame; at rest (or zoomed
    /// out to the whole tail), it zooms in to ``focusSpanMinutes``, or to half
    /// the visible window when that is shorter, keeping the tapped minute under
    /// the finger.
    private func toggleZoom(atX x: CGFloat, geom: TimelineGraphRenderer.GraphGeometry) {
        guard !compact, geom.width > 0, autoFitSpan > 0, totalSpan > 0 else { return }
        if effectiveZoom > 1 {
            setWindow(zoom: 1, pan: 0)
        } else {
            let fraction = Double(min(max((x - geom.inset) / geom.width, 0), 1))
            let tappedMinute = visibleStart + fraction * visibleSpan
            let target = min(Self.focusSpanMinutes, visibleSpan / 2)
            let newZoom = min(max(minZoom, CGFloat(autoFitSpan / target)), TimelineGraphViewport.maxZoom)
            let zoomedSpan = min(autoFitSpan / Double(newZoom), totalSpan)
            setWindow(zoom: newZoom, pan: min(max(0, tappedMinute - fraction * zoomedSpan), max(0, totalSpan - zoomedSpan)))
        }
    }

    /// Reframe the visible window to a preset span (or the full extent when
    /// `nil`). Translates a target minute-span into the internal `zoom` the
    /// renderer already understands, clamped to `[minZoom, 10]`, and snaps the
    /// pan back to the start so the window is deterministic. Only meaningful on
    /// the fullscreen detail view; the embedded graph never sets a preset.
    private func frameToPreset(_ span: Double?) {
        guard !compact, autoFitSpan > 0, totalSpan > 0 else { return }
        let target = min(max(span ?? totalSpan, 1), totalSpan)
        let z = CGFloat(autoFitSpan / target)
        setWindow(zoom: min(max(minZoom, z), TimelineGraphViewport.maxZoom), pan: 0)
    }

    /// One-finger drag pans the timeline; two-finger pinch zooms around its
    /// anchor. Composed simultaneously so a pinch mid-drag still tracks. The
    /// drag maps screen translation → minutes through the live `visibleSpan`,
    /// anchored on `gestureStartPan` so the mapping is absolute, not cumulative.
    private func panZoomGesture(graphWidth: CGFloat) -> some Gesture {
        SimultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    guard graphWidth > 0 else { return }
                    if !panInProgress {
                        panInProgress = true
                        gestureStartPan = visibleStart
                    }
                    let dxMinutes = -Double(value.translation.width) / Double(graphWidth) * visibleSpan
                    setWindow(pan: min(max(0, gestureStartPan + dxMinutes), maxPanOffset))
                }
                .onEnded { _ in
                    panInProgress = false
                },
            pinchGesture(),
        )
    }

    /// Two-finger pinch zooms around the point between the fingers.
    private func pinchGesture() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let fit = autoFitSpan
                let full = totalSpan
                guard fit > 0, full > 0 else { return }
                if !pinchInProgress {
                    pinchInProgress = true
                    gestureStartZoom = effectiveZoom
                    gestureStartPan = visibleStart
                }
                let newZoom = max(Double(minZoom), min(Double(TimelineGraphViewport.maxZoom), gestureStartZoom * value.magnification))
                let oldVisibleSpan = min(fit / Double(max(minZoom, gestureStartZoom)), full)
                let newVisibleSpan = min(fit / Double(newZoom), full)
                let anchorX = Double(value.startAnchor.x)
                let minuteAtAnchor = gestureStartPan + anchorX * oldVisibleSpan
                let newPan = minuteAtAnchor - anchorX * newVisibleSpan
                let maxPan = max(0, full - newVisibleSpan)
                setWindow(zoom: newZoom, pan: min(max(0, newPan), maxPan))
            }
            .onEnded { _ in
                pinchInProgress = false
            }
    }

    /// With a ``viewport``: a touch reads the graph at the finger, and the
    /// reading stays where the finger lifts.
    private func inspectGesture(geom: TimelineGraphRenderer.GraphGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard geom.width > 0, !pinchInProgress else { return }
                let x = min(max(value.location.x, geom.inset), geom.inset + geom.width)
                let minute = visibleStart + Double((x - geom.inset) / geom.width) * visibleSpan
                if viewport?.inspectedMinute != minute { viewport?.inspectedMinute = minute }
            }
    }

    /// Hold-then-drag to inspect: a long press arms the scrub so a quick drag
    /// still pans, then the finger position becomes `scrubX`. High-priority so
    /// it pre-empts the pan once armed; releasing clears the rule.
    private func scrubGesture(geom: TimelineGraphRenderer.GraphGeometry) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                // `.second(true, …)` fires the moment the long press completes;
                // the drag value is nil until the finger moves, so fall back to
                // the tracked touch position to inspect on a stationary hold.
                if case let .second(true, drag) = value {
                    let point = drag?.location ?? lastTouch
                    scrubX = min(max(point.x, geom.inset), geom.inset + geom.width)
                    scrubTouchY = point.y
                }
            }
            .onEnded { _ in
                scrubX = nil
            }
    }

    /// Records the live touch position so the scrub long-press has somewhere to
    /// place the rule even when the finger never moves. Min-distance 0 → fires on
    /// touch-down; simultaneous → never steals the pan or scrub gestures.
    private func touchTrackingGesture() -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { lastTouch = $0.location }
    }

    /// The floating readout beside the scrub rule: scrubbed clock time, the time
    /// since the first dose, each present curve's name and how far up its own
    /// peak it stands, and the heart rate. It sits beside the rule, never over
    /// it, and above the finger, so it never hides the moment being read and
    /// follows the finger up and down. SwiftUI (not Canvas text) so it
    /// localizes and respects Dynamic Type. Non-interactive.
    @ViewBuilder
    private func scrubCallout(geom: TimelineGraphRenderer.GraphGeometry, bounds: CGSize) -> some View {
        if let scrubX, geom.width > 0 {
            let minute = visibleStart + Double((scrubX - geom.inset) / geom.width) * visibleSpan
            let samples = renderer.scrubSamples(atMinute: minute)
            let heartRate = renderer.scrubHeartRate(atMinute: minute, visibleSpan: visibleSpan)
            if !samples.isEmpty || heartRate != nil {
                let shownSamples = Array(samples.prefix(4))
                let overflowCount = max(0, samples.count - shownSamples.count)
                let calloutWidth: CGFloat = shownSamples.contains(where: { $0.detail != nil }) ? 174 : 158
                let origin = ScrubCalloutPlacement.origin(
                    of: CGSize(width: calloutWidth, height: calloutHeight),
                    ruleX: scrubX, touchY: scrubTouchY, in: bounds,
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(renderer.scrubClockTime(atMinute: minute))  ·  \(TimelineGraphRenderer.scrubElapsed(atMinute: minute))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    ForEach(shownSamples) { sample in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(sample.color)
                                .frame(width: 7, height: 7)
                            if let detail = sample.detail {
                                HStack(spacing: 3) {
                                    Text(sample.name)
                                        .font(.caption2)
                                        .lineLimit(1)
                                    Text(verbatim: detail)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            } else {
                                Text(sample.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(verbatim: "\(Int((sample.shareOfPeak * 100).rounded()))%")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if let phase = sample.phase {
                                    Text(phase)
                                        .font(.system(size: 9).weight(.medium))
                                        .foregroundStyle(LegibleTertiary(strong: .Text.secondary))
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    if overflowCount > 0 {
                        Text("+\(overflowCount) more")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let heartRate {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(VitalsPalette.heart)
                                .frame(width: 7, height: 7)
                            Text("Heart rate")
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text("\(heartRate) bpm")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(VitalsPalette.heart)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(width: calloutWidth, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5),
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { calloutHeight = $0 }
                .offset(x: origin.x, y: origin.y)
                .allowsHitTesting(false)
            }
        }
    }

    /// One tappable glyph per note, placed on the time axis in the band above
    /// the curves (where the relative-hour labels live). SwiftUI overlays rather
    /// than Canvas marks so each is a real button with a real hit target; they
    /// re-place on every pan/zoom because `body` re-runs with the viewport.
    @ViewBuilder
    private func noteGlyphs(geom: TimelineGraphRenderer.GraphGeometry) -> some View {
        if !noteMarkers.isEmpty, geom.width > 0, visibleSpan > 0 {
            let size = TimelineGraphRenderer.NoteGlyphMetrics.size
            ForEach(noteMarkers) { marker in
                let minute = marker.timestamp.timeIntervalSince(earliestDose) / 60
                let x = geom.inset + CGFloat((minute - visibleStart) / visibleSpan) * geom.width
                if x >= geom.inset - size / 2, x <= geom.inset + geom.width + size / 2 {
                    Button {
                        onNoteTap?(marker.id)
                    } label: {
                        Image(systemName: Self.glyph(for: marker.kind))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: size, height: size)
                            .background(Color.accentColor, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle().inset(by: -6))
                    .accessibilityLabel(Text("Note"))
                    .position(x: x, y: TimelineGraphRenderer.NoteGlyphMetrics.centerY(geom: geom))
                }
            }
        }
    }

    /// Each dose's phase boundaries, marked on its own curve: the glyph at the
    /// height that curve has there, the clock time under it.
    ///
    /// The glyph takes its curve's color and sits at its curve's height, which is
    /// what tells two doses' marks apart — and `showsMilestones` has already
    /// ruled out the pairs where that would not be enough.
    @ViewBuilder
    private func milestoneGlyphs(geom: TimelineGraphRenderer.GraphGeometry) -> some View {
        let placements = renderer.milestonePlacements(geom: geom, visibleStart: visibleStart, visibleSpan: visibleSpan)
        ForEach(placements) { milestone in
            MilestoneStackLayout(x: milestone.x, y: milestone.y, geom: geom) {
                Image(systemName: milestone.symbol)
                    .font(.system(size: TimelineGraphRenderer.MilestoneMetrics.glyphSize, weight: .semibold))
                    .foregroundStyle(milestone.color)
                // Hidden rather than left out: the stack lays out two children,
                // and the glyph keeps its height above the curve either way.
                Text(verbatim: milestone.label)
                    .font(TimelineGraphRenderer.MilestoneMetrics.labelFont())
                    .foregroundStyle(.secondary)
                    .opacity(milestone.showsLabel ? 1 : 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The glyph for a note kind: a quote for an observation, a bell for a
    /// check-in, lines for the summary.
    static func glyph(for kind: SessionNote.Kind) -> String {
        switch kind {
        case .observation: "quote.opening"
        case .checkIn: "bell.fill"
        case .summary: "text.alignleft"
        }
    }

    /// The ``timeDrivenNow`` line: a bar ``NowLine/width`` wide across the
    /// compact plot, centered on the present, in ``NowLineStyle/color``.
    ///
    /// Between two renders only `ProgressView(timerInterval:)` moves,
    /// so the bar is cut from three of them laid on the plot's axis: the fill up
    /// to now, minus the same fill shifted left by the bar's width, minus a
    /// mirrored countdown whose fill runs from now to the axis end (it erases
    /// the two tracks past now). What is left is a band at the moving edge.
    /// Only a ``NowLine/stripe`` through the middle of the track is kept and
    /// stretched to ``NowLineStyle/reach``, because there the fills' rounded
    /// ends are straight. A fixed mask cannot round a bar that moves, so its ends
    /// are dots cut the same way (``nowLineCap(_:)``).
    private var nowLine: some View {
        let axisStart = earliestDose
        let axis = axisStart ... axisStart.addingTimeInterval(max(visibleSpan, 1) * 60)
        let band = ZStack {
            nowLineFill(axis, countsDown: false)
            nowLineFill(axis, countsDown: false)
                .offset(x: -NowLine.width)
                .blendMode(.destinationOut)
            nowLineFill(axis, countsDown: true)
                .scaleEffect(x: -1, y: 1)
                .blendMode(.destinationOut)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: NowLine.stripe)
        .clipped()
        .scaleEffect(x: 1, y: nowLineStyle.reach / NowLine.stripe)
        .compositingGroup()
        return ZStack {
            // The bar stops half its width short of each end, where a cap rounds it off.
            brightened(band)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { Color.white.padding(.vertical, NowLine.width / 2) }
            VStack(spacing: 0) {
                nowLineCap(axis)
                Spacer(minLength: 0)
                nowLineCap(axis)
            }
        }
        .offset(x: NowLine.width / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, GraphMetrics.compactInset)
        // The canvas plots time left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }

    /// A dot as wide as the bar, on the bar: the overlap of the count-up fill's
    /// rounded end and the count-down fill's rounded start, shifted left one
    /// bar width so the two half circles meet as one. SwiftUI has no
    /// `destinationIn`, so the overlap is the count-up fill minus its part
    /// outside the shifted count-down. That leaves each fill's faint track on
    /// either side, which the count-up fill shifted left and the plain
    /// count-down fill then erase, all but a glint where the dot meets the bar.
    /// Never filter the line to clean that glint (contrast, luminance to
    /// alpha): the Live Activity renderer applies such filters to the whole
    /// card, recoloring the curves and dropping labels.
    private func nowLineCap(_ axis: ClosedRange<Date>) -> some View {
        let countUp = nowLineFill(axis, countsDown: false)
        let countDown = nowLineFill(axis, countsDown: true)
            .scaleEffect(x: -1, y: 1)
        let upOutsideDown = ZStack {
            countUp
            countDown
                .offset(x: -NowLine.width)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
        let dot = ZStack {
            countUp
            upOutsideDown.blendMode(.destinationOut)
            countUp
                .offset(x: -NowLine.width)
                .blendMode(.destinationOut)
            countDown.blendMode(.destinationOut)
        }
        .fixedSize(horizontal: false, vertical: true)
        .compositingGroup()
        return brightened(dot)
            .frame(height: NowLine.width)
    }

    /// The system draws a fill over its own dim track, which dims it; a second
    /// copy added on top brings it back to full strength.
    private func brightened(_ shape: some View) -> some View {
        ZStack {
            shape
            shape.blendMode(.plusLighter)
        }
        .compositingGroup()
    }

    /// One system time-driven fill along the compact axis, inset as the canvas
    /// plots it, so its moving end sits at the present on the curves.
    private func nowLineFill(_ axis: ClosedRange<Date>, countsDown: Bool) -> some View {
        ProgressView(timerInterval: axis, countsDown: countsDown) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .tint(nowLineStyle.color)
        .padding(.horizontal, GraphMetrics.compactInset)
    }

    /// Geometry of ``nowLine``.
    private enum NowLine {
        /// The bar's width, which is also the system track's thickness: the caps
        /// are that track's rounded ends.
        static let width: CGFloat = 4
        /// Height of the band kept from the middle of the system track. Well
        /// inside its ~4 pt thickness, the fills' rounded ends bow under 0.1 pt.
        static let stripe: CGFloat = 1
    }

    private var graphCanvas: some View {
        Canvas { context, size in
            let r = renderer(ruleX: ruleX)
            r.draw(in: context, size: size, geom: r.geometry(for: size), viewport: window)
        }
        .clipped()
    }
}

/// Where the scrub callout sits: beside the rule, on whichever side has room,
/// and above the finger (below it when the finger is near the top), inside
/// the graph.
private nonisolated enum ScrubCalloutPlacement {
    /// Space between the callout and the rule.
    private static let ruleGap: CGFloat = 12
    /// How far above the fingertip the callout's bottom sits.
    private static let fingerLift: CGFloat = 30
    /// Space kept to the graph's edges.
    private static let edge: CGFloat = 4

    static func origin(of size: CGSize, ruleX: CGFloat, touchY: CGFloat, in bounds: CGSize) -> CGPoint {
        var x = ruleX + ruleGap
        if x + size.width > bounds.width - edge {
            x = ruleX - ruleGap - size.width
        }
        x = min(max(x, edge), max(edge, bounds.width - size.width - edge))
        var y = touchY - fingerLift - size.height
        if y < edge {
            y = touchY + fingerLift
        }
        y = min(max(y, edge), max(edge, bounds.height - size.height - edge))
        return CGPoint(x: x, y: y)
    }
}

/// One milestone: its glyph centered on its moment, its clock time under it.
/// The stack is centered on (`x`, `y`) in the graph's coordinates, and the
/// time slides sideways when centering it would run past either edge of the
/// plot (``TimelineGraphRenderer/milestoneLabelCenterX(_:labelWidth:geom:)``,
/// the same math the canvas uses to break the Now rule around it).
private struct MilestoneStackLayout: Layout {
    let x: CGFloat
    let y: CGFloat
    let geom: TimelineGraphRenderer.GraphGeometry

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard subviews.count == 2 else { return }
        let glyph = subviews[0].sizeThatFits(.unspecified)
        let label = subviews[1].sizeThatFits(.unspecified)
        let spacing = TimelineGraphRenderer.MilestoneMetrics.spacing
        let top = bounds.minY + y - (glyph.height + spacing + label.height) / 2
        subviews[0].place(at: CGPoint(x: bounds.minX + x, y: top), anchor: .top, proposal: .unspecified)
        let labelX = TimelineGraphRenderer.milestoneLabelCenterX(x, labelWidth: label.width, geom: geom)
        subviews[1].place(
            at: CGPoint(x: bounds.minX + labelX, y: top + glyph.height + spacing),
            anchor: .top, proposal: .unspecified,
        )
    }
}
