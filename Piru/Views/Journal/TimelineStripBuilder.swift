import SwiftData
import SwiftUI

/// Builds the global time map once, then lays out day slices on demand
/// (newest first) so the model can publish them progressively.
///
/// Each part of a slice is laid out by its own type: ``StripDays`` cuts the
/// slices and the time map, ``StripCardLayout`` places the bubbles,
/// ``StripGutter`` the hour ruler, ``StripEffectCurves`` or
/// ``StripBodyLoadCurves`` the curves on a ``StripSampleGrid``,
/// ``StripEffectWindows`` the milestones, and ``StripHeartRate`` the lane's
/// trace. The builder holds them for the build and puts each slice together.
@MainActor
struct TimelineStripBuilder {
    private let style: TimelineDayLayout.Style
    private var effectCurves: StripEffectCurves
    private var bodyLoadCurves: StripBodyLoadCurves
    private let effectWindows: StripEffectWindows

    /// Every drawable session note in the log, ascending. The summary note is
    /// left out: it describes the session rather than a moment in it.
    private let notes: [Note]

    /// One session note, flattened for layout.
    fileprivate struct Note: Equatable {
        let id: UUID
        let sessionID: UUID
        let kind: SessionNote.Kind
        let timestamp: Date
        let text: String
    }

    private let heartRate: StripHeartRate

    /// Per-day slices, newest first.
    private let slices: [StripSlice]
    private let map: TimelineTimeMap
    private let now: Date
    private let surroundings: Surroundings

    /// What a slice's layout reads besides the builder's own tables.
    private struct Surroundings: Equatable {
        /// The custom-substance overlay's revision and the substance
        /// database's signature (curve labels, which substances affect
        /// sleep), and the hour ruler's label for midnight and for noon UTC
        /// (its clock format).
        let settings: String
        /// The hour ruler is cut in this calendar and its time zone.
        let calendar: Calendar
        let locale: Locale
    }

    var sliceCount: Int {
        slices.count
    }

    // MARK: Curve tables

    /// The log's curve tables: what every slice's curves, milestones and
    /// compression read, with the doses they were made from. ``curves(entries:colors:colorMap:style:curveScale:sessions:resolved:hiddenCurveSubstances:now:)``
    /// makes them in one step of the main actor and ``init(curves:colorMap:zoom:compressGaps:heartRate:now:)``
    /// cuts the slices and the time map from them in another, so a caller
    /// building a long log can yield between the two.
    struct Curves {
        /// The doses with a finite timestamp, in the caller's order.
        fileprivate let entries: [DoseEntry]
        fileprivate var resolved: Resolved
        fileprivate let style: TimelineDayLayout.Style
        fileprivate let effectTables: StripEffectCurves.Tables
        fileprivate let effectWindows: StripEffectWindows
        /// The states whose spans may hold the axis open.
        fileprivate let protectingStates: [ActiveSubstanceState]
        /// The doses body-load mode draws: every dose but those of a substance
        /// hidden from timelines.
        fileprivate let pkEntries: [DoseEntry]
        fileprivate let bodyLoadDoses: StripBodyLoadCurves.Doses
        fileprivate let notes: [Note]
        /// The latest moment any dose reaches: its time, or the end of its
        /// consumption span.
        fileprivate let newestDose: Date

        /// These tables over `resolved`, a later resolve of the same doses, when
        /// they still stand for it: the tables read its effect states, the doses
        /// that hold the axis open, and its sessions' notes, and none of those
        /// moves with the clock. `nil` when one of them moved.
        func reused(for resolved: Resolved) -> Curves? {
            guard resolved.states == self.resolved.states, resolved.protecting == self.resolved.protecting,
                  resolved.sessionIDs == self.resolved.sessionIDs else { return nil }
            var curves = self
            curves.resolved = resolved
            return curves
        }
    }

    init?(
        entries: [DoseEntry],
        colors: [SubstanceColor],
        colorMap: [String: Color],
        zoom: Double,
        compressGaps: Bool,
        style: TimelineDayLayout.Style,
        curveScale: TimelineCurveScale = .doseStrength,
        heartRate: [HeartRateSample] = [],
        sessions: [PersistentIdentifier: Session] = [:],
        resolved: Resolved? = nil,
        hiddenCurveSubstances: Set<String> = [],
        now: Date = DebugClock.now,
    ) {
        guard let curves = Self.curves(
            entries: entries,
            colors: colors,
            colorMap: colorMap,
            style: style,
            curveScale: curveScale,
            sessions: sessions,
            resolved: resolved,
            hiddenCurveSubstances: hiddenCurveSubstances,
            now: now,
        ) else { return nil }
        self.init(curves: curves, colorMap: colorMap, zoom: zoom, compressGaps: compressGaps, heartRate: heartRate, now: now)
    }

    /// The curve tables for `entries`; `nil` when no dose has a finite
    /// timestamp. `resolved` is the doses' per-dose resolution when the
    /// caller already holds it; without one the doses are resolved at `now`.
    static func curves(
        entries: [DoseEntry],
        colors: [SubstanceColor],
        colorMap: [String: Color],
        style: TimelineDayLayout.Style,
        curveScale: TimelineCurveScale = .doseStrength,
        sessions: [PersistentIdentifier: Session] = [:],
        resolved: Resolved? = nil,
        hiddenCurveSubstances: Set<String> = [],
        now: Date = DebugClock.now,
    ) -> Curves? {
        // A dose with a non-finite timestamp has no place on any axis. The
        // same pass finds the latest moment a dose reaches, reading each
        // dose's time once.
        var finite: [DoseEntry] = []
        finite.reserveCapacity(entries.count)
        var newest: Date?
        for entry in entries {
            let timestamp = entry.timestamp
            guard timestamp.timeIntervalSinceReferenceDate.isFinite else { continue }
            finite.append(entry)
            let reach = max(timestamp, entry.endTime ?? timestamp)
            newest = newest.map { max($0, reach) } ?? reach
        }
        let entries = finite
        guard let newestDose = newest else { return nil }
        let resolved = resolved ?? {
            var resolver = Resolver(tintMap: colors.tintMap, colorMap: colorMap, sessionsByID: sessions, now: now)
            resolver.resolve(entries[...])
            return resolver.resolved
        }()

        // Memoize hidden-curve checks per distinct substance name so large logs
        // pay at most one catalog lookup per unique substance.
        var hiddenCurveCache: [String: Bool] = [:]
        func hidesCurve(_ substanceName: String) -> Bool {
            guard !hiddenCurveSubstances.isEmpty else { return false }
            let key = substanceName.lowercased()
            if let known = hiddenCurveCache[key] { return known }
            let hidden = TimelineVisibility.hides(substanceName: substanceName, hidden: hiddenCurveSubstances)
            hiddenCurveCache[key] = hidden
            return hidden
        }

        // One state per dose that resolves duration data — the curves' input
        // and, per entry, the bubble's phase progress. Substances hidden via
        // Settings ▸ Journal ▸ Timeline ▸ Hide From Timelines keep their dose
        // bubbles on the strip while omitting their curves.
        var states: [ActiveSubstanceState] = []
        let statesByEntry = resolved.states
        // The doses whose spans may hold the axis open. A background med is
        // a baseline by declaration — `TimelineWindowModel` keeps it off the
        // window graph the same way — so it draws but never protects.
        var protectingStates: [ActiveSubstanceState] = []
        for entry in entries {
            // Depot doses get no effect state (ActiveSubstanceState.from returns nil
            // for them centrally) — no acute curve or phase, just the dose bubble.
            guard let state = statesByEntry[entry.persistentModelID] else { continue }
            if !hiddenCurveSubstances.isEmpty, hidesCurve(entry.substance) { continue }
            states.append(state)
            if resolved.protecting.contains(entry.persistentModelID) {
                protectingStates.append(state)
            }
        }
        let effectTables = StripEffectCurves.Tables(states: states, curveScale: curveScale, pkMode: style.pkMode)
        // Body-load mode's input; effect mode never reads it.
        let pkEntries = hiddenCurveSubstances.isEmpty ? entries : entries.filter { !hidesCurve($0.substance) }

        return Curves(
            entries: entries,
            resolved: resolved,
            style: style,
            effectTables: effectTables,
            effectWindows: StripEffectWindows(states: states),
            protectingStates: protectingStates,
            pkEntries: pkEntries,
            bodyLoadDoses: StripBodyLoadCurves.Doses(entries: pkEntries, pkMode: style.pkMode),
            notes: notes(of: resolved.sessions.values),
            newestDose: newestDose,
        )
    }

    /// The drawable notes of `sessions`, ascending, each cut to its first line.
    private static func notes(of sessions: some Sequence<Session>) -> [Note] {
        sessions
            .flatMap { session in
                (session.notes ?? [])
                    .filter { $0.kind != .summary }
                    .map { note in
                        Note(
                            id: note.id,
                            sessionID: session.id,
                            kind: note.kind,
                            timestamp: note.timestamp,
                            text: note.text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "",
                        )
                    }
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    /// The strip for `curves` at `now`: its day slices and the time map
    /// they share. `nil` when no dose has a journal day.
    init?(
        curves: Curves,
        colorMap: [String: Color],
        zoom: Double,
        compressGaps: Bool,
        heartRate: [HeartRateSample] = [],
        now: Date = DebugClock.now,
    ) {
        let style = curves.style
        let effectCurves = StripEffectCurves(tables: curves.effectTables, colorMap: colorMap)
        // The curve mode decides how long a curve holds the live edge open:
        // an effect curve until it narrows to a sliver of the lane, or six
        // half-lives in body-load mode.
        let modeledCurves = style.pkMode
            ? TimelineActivity.pkActivityIntervals(entries: curves.pkEntries)
            : effectCurves.liveEdgeIntervals()
        // Where each curve is still above threshold and not yet a baseline —
        // the spans compression must leave at the uniform scale.
        let activeIntervals = TimelineActivity.protectingIntervals(
            style.pkMode
                ? TimelineActivity.pkActiveSpans(entries: curves.pkEntries.filter { !$0.isBackgroundMed })
                : TimelineActivity.activeSpans(states: curves.protectingStates),
        )
        let calendar = Calendar.current
        guard let days = StripDays(
            entries: curves.entries,
            resolved: curves.resolved,
            bubbleStyle: style.bubbleStyle,
            modeledCurves: modeledCurves,
            activeIntervals: activeIntervals,
            newestDose: curves.newestDose,
            zoom: zoom,
            compressGaps: compressGaps,
            calendar: calendar,
            now: now,
        ) else { return nil }

        self.now = now
        self.style = style
        self.effectCurves = effectCurves
        bodyLoadCurves = StripBodyLoadCurves(doses: curves.bodyLoadDoses, colorMap: colorMap)
        effectWindows = curves.effectWindows
        notes = curves.notes
        self.heartRate = StripHeartRate(heartRate)
        slices = days.slices
        map = days.map
        surroundings = Surroundings(
            settings: [
                "\(CustomSubstanceStore.shared.revision)",
                SubstanceStore.shared.dataSignature,
                TimelineHourMark.label(for: Date(timeIntervalSinceReferenceDate: 0)),
                TimelineHourMark.label(for: Date(timeIntervalSinceReferenceDate: 12 * 3_600)),
            ].joined(separator: "\u{1F}"),
            calendar: calendar,
            locale: .current,
        )
    }

    // MARK: Slice layout

    mutating func layout(sliceAt index: Int) -> TimelineDayLayout {
        let slice = slices[index]
        let breakAbove: CGFloat = slice.breakAbove ? TimelineTimeMap.breakHeight : 0
        // The slice owns the break above it: its rendered top is the break's
        // top, and the day tag sits below the break. Positions are measured
        // down from that top in the map's own direction, up from the oldest
        // moment, so a slice reads the map only as far as its newest moment
        // and lays out the same whatever is logged after it
        // (``layouts(keptFrom:layouts:)``).
        let sliceTop = map.forwardY(slice.topTime) + breakAbove
        let mapHeight = sliceTop - map.forwardY(slice.bottomTime)
        // Captures the map, not `self` — `curveSeries` below mutates self and
        // takes this closure at the same time.
        let map = map
        let localY: (Date) -> CGFloat = { t in
            sliceTop - map.forwardY(t)
        }
        let nowY: CGFloat? = slice.holds(now) ? localY(now) : nil
        let reservedTop = TimelineStripDayContent.reservedTop(breakAbove: breakAbove)

        let cards = StripCardLayout(
            groups: slice.groups,
            topTime: slice.topTime,
            mapHeight: mapHeight,
            reservedTop: reservedTop,
            nowY: nowY,
            showsAxis: style.showsAxis,
            localY: localY,
        )
        let groups = cards.groups

        let sliceCompressedRuns = compressedRuns(slice: slice)
        let hourTicks = StripGutter.hourTicks(
            from: slice.bottomTime,
            to: slice.topTime,
            localY: localY,
            mapHeight: mapHeight,
            reservedTop: reservedTop,
            groups: groups,
            nowY: nowY,
            compressedRuns: sliceCompressedRuns,
        )

        // With the axis off nothing draws the curves, so skip sampling them.
        let series = style.showsAxis ? curveSeries(slice: slice, localY: localY) : []
        let noteMarks = noteMarks(slice: slice, localY: localY, series: series, groups: groups, nowY: nowY)

        // Milestones and the word-state read the effect curves' own phases, so
        // they are effect-mode only; body-load curves model no phases at all.
        let effectMode = style.showsAxis && !style.pkMode
        let milestones = effectMode
            ? effectWindows.milestones(
                from: slice.bottomTime, to: slice.topTime, localY: localY, series: series, cardSpans: cards.cardSpans,
            )
            : []
        let wordState: TimelineDayLayout.WordState? = if effectMode, let nowY,
                                                         let state = effectWindows.soleRunning(at: now),
                                                         let y = StripGutter.wordStateY(
                                                             nowY: nowY, hourTicks: hourTicks, groups: groups, mapHeight: mapHeight,
                                                         ) {
            TimelineDayLayout.WordState(state: state, elapsedMinutes: now.timeIntervalSince(state.doseTimestamp) / 60, y: y)
        } else {
            nil
        }

        return TimelineDayLayout(
            date: slice.date,
            isToday: slice.isToday,
            style: style,
            showsLiveEdge: index == 0,
            breakAbove: breakAbove,
            fadesAxisBelow: slice.breakBelow,
            cardGroups: groups,
            envelopes: cards.envelopes,
            series: series,
            doseDots: cards.doseDots,
            connectors: cards.connectors,
            noteMarks: noteMarks,
            milestones: milestones,
            wordState: wordState,
            heartRate: heartRate.points(from: slice.bottomTime, to: slice.topTime, localY: localY),
            hourTicks: hourTicks,
            compressionMarks: style.showsAxis ? StripGutter.compressionMarks(
                runs: sliceCompressedRuns, localY: localY, from: reservedTop, to: mapHeight,
            ) : [],
            nowY: nowY,
            mapHeight: mapHeight,
            totalHeight: cards.totalHeight,
        )
    }

    /// Every slice's curves, sampled on a y-grid derived from the global map,
    /// widest first.
    private mutating func curveSeries(slice: StripSlice, localY: (Date) -> CGFloat) -> [TimelineDayLayout.CurveSeries] {
        guard let grid = StripSampleGrid(from: slice.bottomTime, to: slice.topTime, mapTimes: map.times, localY: localY) else {
            return []
        }
        let result = style.pkMode
            ? bodyLoadCurves.series(from: slice.bottomTime, to: slice.topTime, grid: grid)
            : effectCurves.series(from: slice.bottomTime, to: slice.topTime, grid: grid)

        // Widest fills draw first so a slim spike is never buried under a
        // broad neighbor. Curves of equal area keep the order of their
        // substances' keys, so every build of the same entries draws alike.
        let areas = result.map { $0.points.reduce(0) { $0 + $1.v } }
        return result.indices
            .sorted { areas[$0] == areas[$1] ? $0 < $1 : areas[$0] > areas[$1] }
            .map { result[$0] }
    }

    /// The slice's session notes as marks on its axis, each beside the curve
    /// it sits on and moved aside where a time capsule takes its row.
    private func noteMarks(
        slice: StripSlice,
        localY: (Date) -> CGFloat,
        series: [TimelineDayLayout.CurveSeries],
        groups: [TimelineDayLayout.CardGroup],
        nowY: CGFloat?,
    ) -> [TimelineDayLayout.NoteMark] {
        let capsuleYs = groups.filter(\.showsTimeLabel).map(\.labelY) + [nowY].compactMap(\.self)
        return sliceNotes(in: slice).map { note in
            let y = localY(note.timestamp)
            let frame = TimelineGutterLabels.Frame(center: y, height: TimelineNoteLane.glyphSize)
            return TimelineDayLayout.NoteMark(
                id: note.id,
                sessionID: note.sessionID,
                kind: note.kind,
                timestamp: note.timestamp,
                text: note.text,
                y: y,
                curveFraction: StripSampleGrid.curveFraction(at: y, series: series),
                besideCapsule: capsuleYs.contains { capsuleY in
                    frame.collides(
                        with: TimelineGutterLabels.Frame(center: capsuleY, height: TimelineGutterLabels.doseLabelHeight),
                        gap: 0,
                    )
                },
            )
        }
    }

    // MARK: Layouts kept across builds

    /// Per slice, the layout `previous` gave it where ``layout(sliceAt:)``
    /// would build an equal one here, and `nil` where the slice has to be
    /// laid out. `layouts` are `previous`'s, by ``TimelineDayLayout/date``.
    ///
    /// A layout is kept when everything it was laid out from is equal in
    /// both builders:
    /// - the display style and the ``Surroundings``, for every slice;
    /// - the slice itself: its day, its bounds and breaks, and its groups
    ///   with each bubble's color, phase and share in the body;
    /// - its place: neither builder's newest slice, with Now outside it in
    ///   both;
    /// - the time map from the oldest moment up past the slice's newest
    ///   moment and every compressed run reaching into it, and those runs;
    /// - its session notes and its heart-rate samples;
    /// - every curve that can reach it: each substance's states dosed up to
    ///   the slice's newest moment, with their weights, drawn ends and
    ///   colors, and for the milestones every state dosed up to one effect
    ///   window later;
    /// - the order its curves are drawn in: widest first, and two of equal
    ///   area in the order their substances iterate in, so a slice holding
    ///   such a pair is kept only while that order is the same in both.
    ///
    /// Body-load mode keeps nothing: its curves are scaled to each
    /// substance's peak over the whole log.
    func layouts(keptFrom previous: TimelineStripBuilder, layouts: [Date: TimelineDayLayout]) -> [TimelineDayLayout?] {
        let none = [TimelineDayLayout?](repeating: nil, count: slices.count)
        guard !style.pkMode, style == previous.style, surroundings == previous.surroundings else { return none }

        // The map's breakpoints with their heights, equal in both from the
        // oldest moment up to this count.
        let times = map.times
        let ys = map.ys
        let oldTimes = previous.map.times
        let oldYs = previous.map.ys
        guard ys.count == times.count, oldYs.count == oldTimes.count else { return none }
        var sameBreakpoints = 0
        let sharedBreakpoints = min(times.count, oldTimes.count)
        while sameBreakpoints < sharedBreakpoints,
              times[sameBreakpoints] == oldTimes[sameBreakpoints], ys[sameBreakpoints] == oldYs[sameBreakpoints] {
            sameBreakpoints += 1
        }
        let sameMap = sameBreakpoints == times.count && sameBreakpoints == oldTimes.count
        // Both maps place every moment up to `t` alike once a breakpoint
        // they share lies past it: a moment is placed between the two
        // breakpoints around it.
        func placedAlike(upTo t: Date) -> Bool {
            sameMap || (sameBreakpoints > 0 && times[sameBreakpoints - 1] > t)
        }

        let curvesChangedFrom = effectCurves.changed(since: previous.effectCurves)
        let statesChange = effectWindows.change(since: previous.effectWindows)
        let sameNotes = notes == previous.notes
        let sameHeartRate = heartRate == previous.heartRate

        let previousIndex = Dictionary(
            previous.slices.enumerated().map { ($0.element.date, $0.offset) },
            uniquingKeysWith: { first, _ in first },
        )
        return slices.indices.map { index -> TimelineDayLayout? in
            let slice = slices[index]
            guard index > 0, let oldIndex = previousIndex[slice.date], oldIndex > 0 else { return nil }
            let old = previous.slices[oldIndex]
            guard old == slice, let layout = layouts[slice.date] else { return nil }
            guard !slice.holds(now), !slice.holds(previous.now) else { return nil }

            // The newest moment the layout places: the slice's top, a dose
            // or its group's anchor, or the end of a compressed run.
            let runs = compressedRuns(slice: slice)
            guard Array(runs) == Array(previous.compressedRuns(slice: old)) else { return nil }
            var newest = slice.topTime
            for run in runs {
                newest = max(newest, run.end)
            }
            for group in slice.groups {
                newest = max(newest, group.representativeTime)
                for item in group.items {
                    newest = max(newest, item.timestamp)
                }
            }
            guard placedAlike(upTo: newest) else { return nil }

            guard curvesChangedFrom > slice.topTime,
                  statesChange.from > slice.topTime.addingTimeInterval(statesChange.window)
            else { return nil }
            guard sameNotes || sliceNotes(in: slice) == previous.sliceNotes(in: old) else { return nil }
            guard sameHeartRate || heartRate.samples(from: slice.bottomTime, to: slice.topTime)
                == previous.heartRate.samples(from: old.bottomTime, to: old.topTime)
            else { return nil }
            return layout
        }
    }

    /// The notes ``layout(sliceAt:)`` marks in `slice`.
    private func sliceNotes(in slice: StripSlice) -> [Note] {
        notes.filter { $0.timestamp >= slice.bottomTime && $0.timestamp < slice.topTime }
    }

    /// The compressed runs overlapping `slice`, found by binary search: the
    /// runs are ascending and disjoint, and a long log has thousands.
    private func compressedRuns(slice: StripSlice) -> ArraySlice<DateInterval> {
        let runs = map.compressedRuns
        let lower = runs.partitioningIndex { $0.end > slice.bottomTime }
        let upper = runs.partitioningIndex { $0.start >= slice.topTime }
        return lower < upper ? runs[lower ..< upper] : []
    }
}
